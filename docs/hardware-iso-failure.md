# Why the ISO for the hardware test wasn't built

From the logs of your run on 2026-12-05, and the CI runs after your push of `deae647`. Those logs, `01-*` to `07-*`, are now in `logs/2026-12-05/`, so the renumbered runbook doesn't overwrite them. Log names below are relative to that folder, except `logs/51-*`, which is still in `logs/`.

**Status:** all fixed except the mirror outage itself, which was outside Blinux. What was changed is in [hardware-iso-fixes-log.md](hardware-iso-fixes-log.md). What to run next is in [next-steps.md](next-steps.md).

## Summary

The build that stopped was step 7's `make iso` (`07-iso.log`). Pacman couldn't download five packages for the offline cache: two mirrors dropped their connections partway through. That was a network problem, not a Blinux one. The same command had worked an hour earlier (`04-iso.log`).

Reading every log from that session turned up six more problems. Two were in the tests, two in CI, and one in how the runbook ordered things. The most serious one never showed up in a log at all: with step 7's `SigLevel = Required`, every install would have failed as soon as it installed anything from `[blinux]`, because nothing gave the new system the Blinux key.

| # | Problem | Where it showed | Cause | Kind |
| --- | --- | --- | --- | --- |
| 1 | ISO build stopped | `07-iso.log` | Mirrors reset connections | Network, transient |
| 2 | `all-stacks` error, live boot timeout | `07-test-iso-stacks.log` | Two QEMU runs at the same time | Runbook and harness |
| 3 | `nvidia-cuda` 404 on `blinux.db` | `07-test-iso-stacks.log` | The `repo` release doesn't exist yet | Runbook |
| 4 | `console-speech` timed out | `05-test-iso.log` | The test switched to the wrong VT | Test bug |
| 5 | Installs would fail at drivers and stacks | Nowhere yet | No `blinux-keyring` on installed systems | Real bug |
| 6 | `testing-repo` failed after the key was added | CI | The signing keyring went into the build container | Real bug |
| 7 | Nightly fails at `blinux-hep` | CI | ROOT 6.42 changed `root -e`'s exit status | Test bug |

Your key and GitHub setup were right. See [The signing key](#the-signing-key).

## Timeline

The start of each log is its first line, the end its modification time.

| Log | Start | End | Result |
| --- | --- | --- | --- |
| `04-iso.log` | 00:03 | 00:19 | ISO built at `223aca9` |
| `05-test-iso-minimal.log` | 00:41 | 00:47 | 26 passed |
| `05-test-iso.log` | 00:48 | **01:54** | 1 failed (`console-speech`), 33 passed |
| `06-*`, `07-diff`, `07-unit`, `07-push` | 00:57 | 01:10 | All fine |
| `07-iso.log` | 01:12 | 01:18 | Failed: downloads |
| `07-test-iso-stacks.log` | **01:45** | 01:50 | 1 failed, 2 errors |
| `05-test-a11y.log` | 01:55 | 01:56 | 4 passed |

Step 5's full run was still going when steps 6 and 7 started. That's fine for steps 6 and 7's key and git work, which don't touch the tests. It isn't fine for `07-test-iso-stacks.log`, which started a second QEMU run beside the first.

## 1. The ISO build: mirrors dropped the downloads

The end of `07-iso.log`:

```text
error: failed retrieving file 'gpgmepp-2.2.0-1-x86_64.pkg.tar.zst' from arch.jsc.mx : Recv failure: Connection reset by peer
error: failed retrieving file 'libxmlb-0.3.30-1-x86_64.pkg.tar.zst' from arch.jsc.mx : OpenSSL SSL_read: SSL_ERROR_SSL, errno 104
...
warning: too many errors from arch.jsc.mx, skipping for the remainder of this transaction
error: failed retrieving file 'gnome-weather-50.0-2-any.pkg.tar.zst.sig' from arch.mirror.constant.com : OpenSSL SSL_read: SSL_ERROR_SSL, errno 104
error: failed to commit transaction (unexpected error)
```

`errno 104` is `ECONNRESET`: the server closed the connection mid-transfer. Two different mirrors did it within seconds, which points at the network between you and them, or at the mirrors being busy. Nothing in Blinux changed between the build that worked (`04-iso.log`, `223aca9`) and this one (`deae647`), apart from the `SigLevel` line in the installer.

`scripts/build-iso.sh` downloads the whole base stack, about 2.5 GB, into the ISO's offline cache with one `pacman -Syw`. Pacman tries the next mirror when one fails, but if a file fails on every mirror it tries, it abandons the whole transaction. A rerun would most likely have worked: it downloads only what's missing.

**Because it failed, step 7's QEMU run tested the old ISO.** `make test-iso` picks the newest ISO in `out/`, which was still `blinux-2026.12.04-x86_64.iso`, built before the `SigLevel` change.

## 2. Two QEMU test runs at the same time

`07-test-iso-stacks.log` started at 01:45, while `05-test-iso.log` was running its last install cases. Both use `tests/integration/artifacts/` for every VM's disk, serial log, firmware variables and recording, under names that only depend on the case. Two things broke:

- **`all-stacks`: `OSError: [Errno 98] Address already in use`.** The dotfiles fixture served its git repository on a fixed port, 8000, and step 5's run already had it.
- **`test_default_boot_speaks[uefi]`: timeout in `stop()`.** The test's own checks passed: `live-default-uefi.txt`, written after the speech check, has a 01:50 time. Then the VM didn't power off within 30 seconds. The same test passed in step 5's run. The most likely reason is load: two 4-CPU, 4 GiB VMs at once. This wasn't reproduced, but it doesn't happen alone.

The runbook didn't say to wait for step 5 before step 7's tests, and nothing stopped a second run.

## 3. `nvidia-cuda`: the `repo` release doesn't exist yet

```text
error: failed retrieving file 'blinux.db' from github.com : The requested URL returned error: 404
```

Without `BLINUX_TEST_REPO`, the installer downloads `[blinux]` from `https://github.com/OrghoN/Blinux/releases/download/repo`. `gh release view repo` says `release not found`. Only `release.yml` creates that release, in step 12. `testing-repo.yml` publishes to a different release, `repo-testing`.

So step 7's instruction to test "against the published, signed repository" could never work before the first release. That was a mistake in the runbook.

## 4. `console-speech`: the test went back to the wrong VT

From `05-test-iso.log`: the switch to tty3 spoke, then the test pressed Ctrl+Alt+F1 and ran `spd-say -w 'Back on the desktop'`, which never returned. The serial log ends inside that command.

I booted a copy-on-write overlay of that run's own installed disk (`console-speech.qcow2`) and tried both keys:

```text
### desktop after autologin
tty2
1 1000 tester seat0 430 user    tty2  no -
spd-say 'desktop': rc=0  voiced 0.65s

### after ctrl+alt+f1 (what the test does)
tty1
4 60578 gdm-greeter seat0 1671 greeter       tty1  no -
console speech: off
spd-say 'after-f1': rc=124  voiced 0.00s

### after ctrl+alt+f2
tty2
console speech: pulse (uid 1000)
spd-say 'after-f2': rc=0  voiced 0.90s
```

GDM puts the user's desktop on tty2. Ctrl+Alt+F1 starts a new login screen on tty1, which sends the desktop to the background. The user's PulseAudio then lets go of the sound card, as designed, and `spd-say -w` waits for speech that can't be played. Ctrl+Alt+F2 brings the desktop back, and speech with it.

**Blinux behaves correctly. The test was wrong.** My earlier state-by-state run (`logs/51-console-speech-states.log`) did use tty2. The pytest case was written with F1, and this was its first run. The runbook's hardware step said "Ctrl+Alt+F2 (or F1)", which was wrong in the same way.

## 5. Installed systems couldn't trust `[blinux]`

Step 7 changed the installed system's `[blinux]` to `SigLevel = Required`. That makes pacman refuse any package, and the database itself, unless a key in its keyring signed it. The key is in `blinux-keyring`, but nothing installed `blinux-keyring`: it wasn't in `blinux-base`, and the installer didn't name it.

So on any ISO built after `deae647`, step 7 of 11 of the install would fail with a key or trust error whenever it downloaded anything. That step runs `pacman -Syu`, which refreshes every repository's database, `[blinux]`'s included, so NVIDIA drivers from Arch's own repositories would fail too, not only the optional stacks. Every later `pacman -Syu` on the installed system would fail the same way. No log shows it, because the only ISO that would have had it is the one that wasn't built.

## 6. `testing-repo` still failed once the secrets existed

Before step 6, `testing-repo` failed because the secrets didn't exist. After your push it got further, then stopped on the first package whose sources are signed:

```text
==> Building auctex
==> Fetching PGP key 70CDE487C45540307F86972BE2FD58BF20485F50 from hkps://keyserver.ubuntu.com
gpg: WARNING: unsafe ownership on homedir '/tmp/tmp.ylAUJAsuC3'
gpg: keyblock resource '/tmp/tmp.ylAUJAsuC3/pubring.kbx': Permission denied
gpg: keyserver receive failed: No dirmngr
```

`scripts/ci/import-key.sh` imports the signing key into a new keyring, `/tmp/tmp.ylAUJAsuC3`, and sets `GNUPGHOME` to it. `scripts/ci/arch-run.sh` passed `GNUPGHOME` into the build container. There, `build-repo.sh` checks source signatures as the unprivileged build user, with `GNUPGHOME` kept, the same way `makechrootpkg` does it. So the build user tried to use the signing keyring, which it can't read.

Two keyrings with different jobs had become one. Even with that fixed, signing inside the container was fragile: the passphrase is cached in a `gpg-agent` that runs on the runner, outside the container. This path had never run, since the secrets didn't exist before.

## 7. Nightly: ROOT's check exits 255

The nightly run fails in `packages`, at the `blinux-hep` smoke test:

```text
FAIL: blinux-hep installed but its check failed (exit 255)
+ root -b -q -e 'gROOT->GetVersion()'
(const char *) "6.42.00"
```

ROOT works: it printed its version. But ROOT 6.42 makes `root -q -e EXPR` exit with the value of `EXPR`, and a string pointer comes out as 255. Reproduced on this machine:

```text
$ root -b -q -e 'gROOT->GetVersion()'; echo $?
(const char *) "6.42.00"
255
$ root -b -q -e 'gROOT->GetVersion(); 0'; echo $?
(int) 0
0
```

Every nightly before this one stopped earlier, so the heavy smoke tests had never run in CI.

## The signing key

Your part of steps 6 and 7 worked. I checked:

- **The key** (`06-key.log`, and `keys/blinux.asc` read into an empty keyring): an ed25519 primary key, `C5B7 5265 6457 DCAB B564 5E14 FF32 AE99 9CDA A004`, for signing until 2029-12-04, and an ed25519 signing subkey, `451C 3EB4 8C2E 8B77 AE7A B34F 290F 3AA0 314C B3F0`, until 2027-12-05. The runbook said to expect `[S]` on the primary key. `[SC]` is right: GnuPG always gives the primary key certify as well.
- **`keys/blinux-trusted`** names the primary key's fingerprint with full trust, `:4:`. Signatures by the subkey count, since it belongs to that key.
- **The backup file** `~/blinux-signing-key-PRIVATE.asc` is gone from your home folder, as the runbook said. The private key is still in your own keyring (`sec`, not `sec#`). That's needed to sign locally.
- **GitHub:** the `release` environment has a required reviewer, and `testing` has none, as intended. Each has its two secrets (`06-secrets-*.log`). Their values can't be read back. The `testing-repo` run after these fixes proved the `testing` pair: it signed and published `repo-testing`, and the signatures verify with `keys/blinux.asc` ([details](hardware-iso-fixes-log.md#ci-after-the-push)). The `release` pair is first used in step 8.
- **`07-diff.log`** shows exactly the intended change, and `07-unit.log` passed.

One thing to plan for: the subkey expires on 2027-12-05. Before then, extend it (`gpg --quick-set-expire <primary> 1y <subkey>`), export `keys/blinux.asc` again, and release a new `blinux-keyring`.
