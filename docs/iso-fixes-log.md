# Log: the first ISO build, and what it turned up

2026-12-04. What I found when checking the state of the repository, the tests and the ISO after your runs of [next-steps.md](next-steps.md), and what I changed. Earlier rounds are in [make-fixes-log.md](make-fixes-log.md) and [smoke-test-failure.md](smoke-test-failure.md). The state of things afterwards is in [repo-state.md](repo-state.md).

## What the logs said

| Log | Commit | Result |
| --- | --- | --- |
| `03-repo.log` | `675810e` | Exit 0. Every package built, hepmc with its patch. Only `blinux-keyring` was skipped, as expected without a signing key. |
| `03-packages-tests.log` | `675810e` | Exit 2: the `blinux-tools` smoke check. Fixed in `faf03fa` before this round, but not yet run again. |
| `04-iso.log` | `faf03fa` | **Exit 2.** The offline cache downloaded, then mkarchiso stopped: `error: target not found: broadcom-wl`. |
| `04-iso-size.log` | `faf03fa` | `out/` is empty. |
| `05-test-iso-minimal.log` | `faf03fa` | **Exit 0, but tested nothing:** `3 passed, 3 skipped`. The 3 passes are the audio harness's self-tests. Every boot and install test was skipped with `no ISO`. |

CI's last runs were for `675810e`. `ci` built every package, then failed the smoke tests that `faf03fa` fixes. `testing-repo` fails because there is no signing key yet. `nightly` last ran on `5382a25`, before the chroot fix, and failed on `Working directory ... already exists`, which that fix covers. Its `report` job fails on purpose after commenting on issue #1.

So there were two problems in the logs: the ISO build, and a test that passes without testing. Looking into the first turned up two more that no log showed yet.

## 1. Arch dropped `broadcom-wl` (`946ade0`)

`profile/` was copied from archiso's `releng` profile when the project started. Since then, Arch replaced the prebuilt `broadcom-wl` driver with `broadcom-wl-dkms`, and releng took Broadcom off the live medium. `profile/packages.x86_64` still listed it, so mkarchiso couldn't find it.

I compared `profile/` with the releng profile shipped by archiso 92, which is installed here. Apart from Blinux's deliberate changes (speech boot entries, names, the `kms` hook, `.zshrc`), the differences were all releng's changes since then:

- **The package list:** `broadcom-wl` and `linux-atm` gone, `ntfsprogs` in place of `ntfs-3g`, and `ghostty-terminfo` and `kmscon-terminfo` added. `profile/packages.x86_64` holds no Blinux additions (those come from `packages/iso.txt` at build time), so I replaced it with releng's current list.
- **`airootfs/etc/modprobe.d/broadcom-wl.conf`:** releng removed it, and I did too. It turned off the open Broadcom drivers so that `wl` could load. Without `wl`, it would only have left those cards with no driver at all.

Two more places used the old package:

- **The installer.** `tools/lib/install.sh` installed `broadcom-wl` when it found a Broadcom card and you said yes. That would have failed the install on exactly those machines. It now installs `broadcom-wl-dkms`, which builds the module against `linux-headers`, already in the base stack. A new unit test checks this.
- **The lint check.** `tests/static/check-package-lists.sh` checked that every package in `packages/*.txt` exists, but never checked the ISO's own lists. It now checks `profile/packages.x86_64` and `profile/bootstrap_packages` too, and fails on the old list. Its rule that allowed `broadcom-wl` on the ISO now refuses any `broadcom-wl*` in any list, because only the installer adds it.

**Checked without root:** in a user namespace, with the profile's pacman.conf plus your `[blinux]` repo, `pacman -Sp` resolves the whole live package set (482 packages) and the offline cache (`blinux-base`, microcode and open drivers: 886 packages). Every file `profiledef.sh` sets permissions for exists, and the `kms` hook the profile uses is still in mkinitcpio 42. mkarchiso itself needs root, so the ISO hasn't been built yet.

## 2. `make test-iso` passed without an ISO (`2a65244`)

`tests/conftest.py` skips the QEMU tests when it finds no ISO, and pytest exits 0 when everything is skipped. So `make test-iso` with no ISO looks like a pass. The nightly and release workflows call the same target, so a missing ISO there would have looked like a pass too.

- `make test-iso` and `make test-a11y` now depend on a new `has-iso` target. It stops with `error: no ISO to test: run make iso, or pass ISO=path`.
- `ISO` used to default to the first `out/blinux-*.iso` by name, while `conftest.py` takes the newest. It now takes the newest too.

Two unit tests cover both.

## 3. Blinux's own packages were never rebuilt (`c36c088`)

I found this while checking whether the installer fix would reach the ISO. It wouldn't have.

`build-repo.sh` treats a package as up to date when a file with its name and version is already in `repo/x86_64`. `blinux-tools`, `blinux-config`, `blinux-keyring` and `blinux-meta` were always version `0.1.0`, whatever `tools/` or `config/` held. Your `blinux-tools-0.1.0-1` was built from `04a7a3e` and would never have been rebuilt. Every ISO would have shipped that installer, and the smoke tests would have tested it. CI started from scratch each time, so it hid this, but it would have shown up there as soon as CI started seeding from `repo-testing`.

Rebuilding under the same name isn't enough. Your pacman cache, `/var/cache/pacman/pkg`, already holds `blinux-tools-0.1.0-1-any.pkg.tar.zst`. Both `pacstrap -c` in the smoke tests and mkarchiso use that cache. A different file under the same name gives `invalid or corrupted package`. I first wrote a fix that rebuilt on a content hash, found this problem, and threw it away before committing.

The fix is a version that changes whenever the sources do:

- **Numbered versions.** `stage_local` sets the staged PKGBUILD's `pkgver` to its own `pkgver` plus the number of commits that touched the package's sources:
  - `blinux-tools` counts `pkgbuilds/blinux-tools`, `tools/` and `packages/`.
  - `blinux-config` counts its PKGBUILD folder and `config/`.
  - `blinux-keyring` counts its PKGBUILD folder and `keys/`.
  - `blinux-meta` counts only its PKGBUILD folder.

  At `c36c088`, `blinux-tools` becomes `0.1.0.13`, `blinux-config` `0.1.0.1`, `blinux-meta` `0.1.0.3` and `blinux-keyring` `0.1.0.1`. The files in `pkgbuilds/` are unchanged.
- **Uncommitted changes add the time**, for example `0.1.0.13.1764860000`. `vercmp` sorts that after `0.1.0.13` and before `0.1.0.14`.
- **A shallow clone stops the build**, because it would count wrongly. `actions/checkout` fetches one commit by default, so the four workflow jobs that build packages (`ci` packages, `nightly` packages, `release` repo, `testing-repo`) now fetch the full history. A unit test checks every workflow job that runs `build-repo.sh`.
- **Git doesn't write as root.** `git` runs with `--no-optional-locks`, so `git status` under sudo doesn't rewrite `.git/index` as root, and with `safe.directory` set so root may read your checkout.
- **It can be turned off.** `SOURCE_VERSIONS=0` keeps the PKGBUILD's `pkgver`. It's also off outside a git checkout.

Five unit tests use a small git repository of their own. They check the commit count, that an unrelated commit leaves the version alone, the timestamp's ordering, the shallow-clone stop, and the off switch. The tests that stage this repository's own packages set `SOURCE_VERSIONS=0`, because CI's unit job has a shallow clone.

## Also

- `docs/build-plan.md` and `docs/build-log.md` now say `broadcom-wl-dkms`, with a note on the decision that changed.
- `make lint STRICT=1` passes. 111 of 111 unit tests pass as your user, and as root in a user namespace (`unshare --map-root-user --map-auto`).

## Not done, and why

- **Building the ISO, the smoke tests and the QEMU tests.** They need root, and sudo here asks for a password. They are steps 3 to 5 of the [next steps](next-steps.md).
- **Pushing.** The four commits are local. Step 1 pushes them.
- **The ISO's size.** From the package sizes in the sync databases, the offline cache is about 1.9 GiB, and it's already compressed, so it won't shrink further. The live system adds about 1.1 GiB of packages before squashfs. So the ISO will probably be around 3 GiB. That's over GitHub's 2 GiB limit per release file, and `release.yml` stops on purpose when the ISO is bigger. Which way to go is your decision: the options are in [repo-state.md](repo-state.md#decisions-waiting-on-you).

## Follow-up: emacspeak became 60.0.2

Your first run of the new step 3 (`logs/03-repo.log`, commit `8cb1da6`) stopped at emacspeak:

```text
==> Making package: emacspeak 60.0.2-1
curl: (22) The requested URL returned error: 404
==> ERROR: Failure while downloading https://github.com/tvraman/emacspeak/releases/download/60.0.2/emacspeak-60.0.2.tar.bz2
```

That was my mistake in `c36c088`. It numbered the version of every package in `pkgbuilds/`, but emacspeak and aster-math carry their upstream versions, and emacspeak's source URL is built from `pkgver`. So `60.0` became `60.0.2`, a release that doesn't exist. CI's run for `8cb1da6` builds from scratch, so it fails the same way.

**`c83216b`** numbers only the `blinux-*` packages, whose `pkgver` is the project's own. The versioning tests now use a package named `blinux-fake`, and a new test checks that a package with an upstream version keeps it; it fails on `c36c088`. I also staged all six local packages from this repository and read their versions:

| Package | Version |
| --- | --- |
| emacspeak | 60.0 |
| aster-math | 20230817 |
| blinux-keyring | 1.1 |
| blinux-tools | 0.1.0.13 |
| blinux-config | 0.1.0.1 |
| blinux-meta | 0.1.0.3 |

emacspeak and aster-math match what's already in `repo/x86_64`, so they count as up to date. `make lint STRICT=1` passes, and 112 of 112 unit tests pass as your user and as root.

The same log showed something unrelated. `oh-my-zsh-git` and `zsh-theme-powerlevel10k-git` are rebuilt on every run, from whatever their upstream branch holds at that moment. Their AUR pin fixes the PKGBUILD, whose `pkgver` is old (`r7424`), but not the upstream commit, and `pkgver()` then renames the package. So the file the build looks for never exists. It's harmless and costs about a minute, but their contents aren't pinned. It's listed in [repo-state.md](repo-state.md#known-limits-and-loose-ends) and not fixed yet.

## Follow-up: the first QEMU run

Steps 1 to 4 then passed: the packages rebuilt, all five smoke tests passed, and the ISO built, at 3588 MiB. CI's run for `01b1305` built the packages and the ISO too, for the first time. Step 5's first run (`logs/05-test-iso-minimal.log`) failed: `2 failed, 3 passed, 1 error`. CI's `integration-smoke` failed the same way. The 3 passes were the audio harness's self-tests.

All three problems were in the test harness, `tests/harness/`, not in Blinux. This was its first run against a real ISO. The live system itself looks right: espeakup was `active`, the default boot made 41 seconds of sound with no key pressed, and in CI the speech-to-text check heard the welcome message.

### 1. The recordings couldn't be read

`test_default_boot_speaks` stopped with `wave.Error: not a WAVE file`. QEMU records the guest's sound card to a WAV file. A WAV header holds two sizes, and QEMU fills them in only when it shuts down. Your QEMU 11.1 left both at 0 in all three recordings, even after a clean `quit`. Python's `wave` module trusts those sizes, so it read a file of zero length and gave up. CI's Ubuntu QEMU writes the sizes, which is why the test passed there.

The install tests had the same problem waiting for them on any QEMU: they measure recordings while QEMU is still writing them, before any sizes exist.

**Fix:** `audio.read_pcm` reads the WAV file itself. It takes the format from the header, and the sound data to run to the end of the file unless a size is set and fits. `analyse`, `tail`, `duration` and the speech-to-text all use it. Two new self-tests use a header with zeroed sizes, as QEMU leaves it, and a file that's still being written. Run through the fixed reader and the speech-to-text, your own recording from that run is heard as "... started ... speak up ... reached target graphical interface ... automatic login, welcome ...". It contains `welcome`, so the test would have passed.

### 2. The first command's output began with the prompt

`test_live_environment` got `#   ...  BLINUX-TEST# systemctl is-active ... active` where it expected `active`. The live system's root shell is zsh. Its line editor echoes each typed line itself, so `stty -echo` doesn't stop the echo. `login()` sets the prompt to `BLINUX-TEST#` (and a space) with a line that contains that text, and then waited for the text. It matched the echo of its own command, not the prompt, and the real prompt was left over at the front of the next command's output.

**Fix:** the prompt is typed in two quoted halves, `PS1='BLI''NUX-TEST# '`, so the echo never matches. `sh()` now prints a start marker as well as the end marker, also typed with `''` inside, and returns only what came between them.

### 3. Writing a file never finished

The install test stopped at its first step, writing `/root/case.json`, and timed out. `write_file` used a heredoc, and `sh()` adds `; echo <marker>$?` to the end of every command. For a heredoc, that end is the closing `BLINUX_EOF` line. With text after it, that line no longer ends the heredoc, and the shell waited for more input until the timeout. `test_live_environment`'s dry-run check used a heredoc too, and would have hung the same way.

**Fix:** `write_file` sends the content base64-encoded on one line. `sh()` sends any command of more than one line base64-encoded, and runs it with `eval`, so heredocs work. After `systemctl poweroff` it also accepts QEMU exiting instead of a prompt.

### Tests, and CI

- **`tests/integration/test_harness_vm.py`, new:** five tests run `set_prompt`, `sh` and `write_file` against a local zsh and bash, which echo typed lines the way the live system does. All 12 new self-tests fail against the old harness, and pass now.
- **`make test-harness`, new:** runs the harness self-tests with no ISO and no VM. `make test-iso` still runs them as well.
- **CI:** the `unit` job now runs `make test-harness`, so a broken harness shows up in minutes, not after a 50-minute ISO build. The `iso` path filter now includes `tests/harness/` and `tests/conftest.py`, so changes there rebuild and test the ISO.

All 15 harness self-tests pass (5 audio, and 5 serial-console tests in each of zsh and bash). The QEMU tests themselves need the ISO and KVM, so they haven't been rerun: that is step 5 again.

## Commits

| Commit | What |
| --- | --- |
| `946ade0` | ISO and installer: Arch dropped broadcom-wl |
| `2a65244` | make test-iso, test-a11y: stop when there is no ISO |
| `c36c088` | build-repo.sh: version Blinux's own packages from git history |
| `8cb1da6` | this log, [repo-state.md](repo-state.md), the next steps rewritten, and the broadcom notes |
| `c83216b` | build-repo.sh: number only blinux-* package versions |
| `01b1305` | the next steps as a runbook, and the emacspeak fix in this log |
| (this commit) | QEMU test harness: read QEMU's WAV files, match the prompt, send heredocs safely |
