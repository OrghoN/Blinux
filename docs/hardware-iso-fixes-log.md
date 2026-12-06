# Log: fixing what stopped the hardware-test ISO

What I changed after [hardware-iso-failure.md](hardware-iso-failure.md), which explains each problem. The numbers below match its table. Everything here ran as your user, without sudo. My logs are `logs/60-*` onwards.

## Commits

| Commit | Fixes | What |
| --- | --- | --- |
| `fd194c5` | 7 | The `blinux-hep` smoke check ends ROOT's expression on `0` |
| `ba9b2f6` | 6 | New `scripts/sign-repo.sh`; CI signs on the runner, after the build |
| `1b18b30` | 5 | `blinux-base` depends on `blinux-keyring`; the installer trusts the Blinux key right after pacstrap |
| `d9ddc79` | 1 | `build-iso.sh` tries the offline cache download three times; tests for `sign-repo.sh` |
| `2d90181` | 2 | One QEMU test run at a time; the dotfiles server on any free port |
| `8115194` | 4 | The `console-speech` case goes back to the desktop's own VT |
| `9e539b9` | — | CI rebuilds the packages when `keys/` changes, so a renewed key reaches `blinux-keyring` |

## 1. Mirror failures: retry the download

`scripts/build-iso.sh` now runs the offline cache's `pacman -Syw` up to three times, 30 seconds apart. Pacman keeps what it already downloaded, so each try fetches only what's missing, and often from a different mirror. If all three fail, the build stops with `downloading the offline cache failed 3 times: check the network and mirrors`.

This can't fix a long outage. If it happens again, wait, or move a different mirror to the top of `/etc/pacman.d/mirrorlist`.

## 2. Two QEMU runs at once: refuse the second

- **A lock on the artifacts folder.** The `artifacts` fixture in `tests/conftest.py` holds a lock on `tests/integration/artifacts/.lock` for the whole run. A second run stops at once with `another QEMU test run is using tests/integration/artifacts: wait for it to finish, then run this again`, and exit status 3. Checked by holding the lock with `flock` and starting a run beside it.
- **The dotfiles server takes any free port**, as the local repository server already did, instead of 8000.

The runbook now also says to let each QEMU step finish before the next.

## 3. The `repo` release: test against your own signed repository

Nothing to change in the code: the stable `repo` release appears at the first release, in step 12. Until then, every QEMU run that installs from `[blinux]` has to serve your local repository with `BLINUX_TEST_REPO=repo/x86_64`. The runbook now sets it on every full run, and no longer asks for a run against the published repository.

Since installed systems now require signatures, that local repository has to be signed too. That's the new [`sign-repo.sh`](#6-signing-scriptssign-reposh), run with your own key. So these runs check the signing end to end: your key signs, `blinux-keyring` carries it, the installer trusts it, and pacman checks it.

## 4. `console-speech`: back to the desktop's VT

`tests/integration/test_install.py` now asks `loginctl` for the desktop session's VT (`VTNr`), presses that function key, and checks that the VT is the one in front before it speaks. `spd-say -w` now runs under `timeout 30`, so if speech is lost, the test fails on its own assertion, "speech-dispatcher went silent after the TTY switch", instead of hanging in the harness.

The diagnosis was done on a copy-on-write overlay of the failed run's own disk, so the result applies to exactly what failed. The script is short: boot, log in, then for each key, read the active VT, the sessions and the router's last lines, and time `spd-say`.

QEMU result: see [the QEMU run](#qemu-run-of-the-fixed-console-speech-case) below.

The runbook's hardware step said "Ctrl+Alt+F2 (or F1)". It now says Ctrl+Alt+F2 for the desktop, and explains that Ctrl+Alt+F1 is a new login screen.

## 5. The installed system trusts `[blinux]`

- **`packages/base.txt`** lists `blinux-keyring`, so `blinux-base` depends on it (`make meta` regenerated `pkgbuilds/blinux-meta`, now pkgrel 3). Every install gets it, from the ISO's offline cache or the network, and so does the offline cache itself.
- **The installer** runs `pacman-key --populate blinux` inside the new system right after pacstrap, before it adds `[blinux]` to `pacman.conf`. `blinux-keyring`'s own install script does the same, but only if `pacman` happens to be installed before it in the transaction. The installer's call doesn't depend on that order.
- **Two unit tests**: the populate comes after pacstrap and before `[blinux]` is added, for both an online and an offline install; and `base.txt` names the keyring while the installer says `SigLevel = Required`. The existing test of the live system's keyring needed one change: it now tells the two `--populate` lines apart.

## 6. Signing: `scripts/sign-repo.sh`

The signing keyring and the keyring for checking source signatures are separate again.

- **`scripts/build-repo.sh` no longer signs.** It ran as root, so signing there needed root's gpg to reach the key, and the `GNUPGHOME` it took along was handed to the build user too.
- **`scripts/sign-repo.sh`** signs a built repository, as the key's owner. It refuses root. It signs every package that has no signature, or one that doesn't verify (a rebuilt package keeps its file name). It keeps the rest, removes signatures of packages that are gone, then signs both databases and checks every signature the way pacman will. With a terminal, gpg asks for the passphrase once. Without one, as in CI, it uses `--batch`, and the passphrase must already be in `gpg-agent`.
- **`scripts/ci/arch-run.sh`** no longer passes `GNUPGHOME` or `GPGKEY` into the build container, and no longer mounts the keyring.
- **`testing-repo.yml` and `release.yml`** build and smoke-test first, then import the key, `chown` the repository back to the runner's user (the container wrote it as root), and run `sign-repo.sh` on the runner, where `import-key.sh`'s agent holds the passphrase. The key is now imported only just before it's used.
- **pacman reads the signatures** from a `.sig` file next to each package. `repo-add` hasn't put them in the database since pacman 6.1, unless asked to with `--include-sigs`, so signing after `repo-add` loses nothing.
- **Three unit tests** in `tests/unit/sign-repo.bats` use a throwaway key: everything gets signed and verifies; a second run keeps good signatures, signs changed and new packages, and drops strays; and it refuses root, a missing key and an unbuilt repository.

## 7. ROOT's exit status

The `blinux-hep` check is now `root -b -q -e "gROOT->GetVersion(); 0"`, which exits 0 (checked on this machine, ROOT 6.42.00). `python -c "import ROOT"` still follows it.

## Checks

| Check | Result | Log |
| --- | --- | --- |
| `make lint STRICT=1` | Passed | `logs/61-lint.log` |
| `make unit` | 133 passed, 0 failed | `logs/61-unit.log` |
| QEMU harness self-tests | 23 passed | (run directly) |
| QEMU `console-speech`, on your ISO with the fixed test | 1 passed | `logs/62-test-console-speech.log` |

## QEMU run of the fixed `console-speech` case

A fresh `console-speech` install from your 2026-12-04 ISO, then the whole first-boot test with the fix: **1 passed**, in 3 minutes. The recordings:

| Moment | Speech |
| --- | --- |
| `spd-say` on the desktop | 1.90 s |
| tty3, logged in | 1.40 s |
| Back on the desktop (tty2), `spd-say` | 1.15 s |
| tty3, after logging out | 1.40 s |

That ISO doesn't have this round's installer changes. They're checked by the unit tests, and by step 3 of the runbook on the rebuilt ISO.

## CI after the push

Pushed at `2d90181`.

- **`testing-repo`: passed**, in 33 minutes, for the first time. It built every package, smoke-tested them, then on the runner `sign-repo.sh` reported `Packages: signed 19, kept 0 already signed` and `Signed .../repo/x86_64 with C5B752656457DCABB5645E14FF32AE999CDAA004`, and it published the `repo-testing` release (46 files, `blinux-keyring-1.2-1` among them). This proves your `testing` secrets: the subkey and its passphrase work.
- **Checked from outside:** I downloaded `blinux.db`, `blinux-keyring` and `blinux-tools` with their `.sig` files from the release, and verified them in an empty keyring holding only `keys/blinux.asc`. All three say `Good signature`, made by the subkey `451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0`. The keyring package holds `usr/share/pacman/keyrings/blinux.gpg` and `blinux-trusted`.
- **`ci`:** `lint`, `unit` (with the new `sign-repo` tests, as root) and `packages` passed. The ISO and QEMU jobs were still running when this was written.
- **`nightly`:** runs tonight with the ROOT fix. The `release` secrets are only used at a release, step 8.

## What still needs you, and sudo

Rebuilding the packages, signing them with your key, building the ISO, and the full QEMU run. They're the new steps 1 to 4 of [next-steps.md](next-steps.md). Signing needs your passphrase, so I can't do it for you, and the builds need root.
