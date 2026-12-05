# State of the repository

As of 2026-12-04, after the first QEMU test run and the harness fixes that followed it, described in [iso-fixes-log.md](iso-fixes-log.md#follow-up-the-first-qemu-run). What to do next is in [next-steps.md](next-steps.md).

## In one paragraph

Every package builds and passes its smoke test, and the ISO builds, locally and in CI. The ISO boots in QEMU and speaks with no key pressed. The first QEMU test run still failed, on three faults in the test harness itself. Those are fixed, with self-tests that need no VM, but the QEMU tests haven't been rerun. Lint, 112 unit tests and 15 harness self-tests pass. One commit is local and unpushed. One decision is yours: the ISO is 3588 MiB, over GitHub's 2 GiB limit for one release file.

## Git

- Branch `main`. You pushed up to `01b1305`.
- Unpushed: the harness fix and these docs, one commit. Step 1 of the next steps pushes it.
- The working tree is clean after that. `logs/`, `build/`, `repo/` and `out/` are ignored.

## What works, what's verified, what isn't

| Area | State | Verified by |
| --- | --- | --- |
| Lint (`make lint STRICT=1`) | Passes | Locally, at the last commit. Covers shellcheck, shfmt, the package lists (now including the ISO's own lists), configs, the generated meta PKGBUILD, markdownlint and lychee. |
| Unit tests (`make unit`, 112 tests) | Pass | Your `02-unit.log` and `02-unit-root.log`, at `01b1305`, and CI's `unit` job. |
| Package build (`scripts/build-repo.sh`) | Works | Your `03-repo.log` at `01b1305`: `blinux-tools` 0.1.0.13, `blinux-config` 0.1.0.1 and the meta-packages 0.1.0.3 built, emacspeak and aster-math up to date. CI's `packages` job too. |
| Blinux's own package versions | Numbered from git history | Unit tests, and your `03-repo.log`. Only the `blinux-*` packages are numbered. |
| AUR packages | 7 pinned in `packages/aur.lock` | Built locally and in CI. hepmc carries one patch, `packages/aur-patches/hepmc/`, for ROOT 6.42's missing `uring::uring` CMake target. |
| Package resolution matrix | Passes, 48 of 48 | Your `03-packages-tests.log` at `01b1305`, and CI. |
| Smoke tests (`tests/packages/smoke.sh`) | Pass, 5 of 5 | Your `03-packages-tests.log` at `01b1305`, and CI's `packages` job. |
| ISO (`make iso`) | Builds: 3588 MiB | Your `04-iso.log` at `01b1305`, and CI's `iso` job, both for the first time. |
| Installer (`blinux-install`) | Unit-tested in dry-run mode | 18 install tests over the fixture configs. A Broadcom card now gets `broadcom-wl-dkms`. It has never run on a real disk or VM. |
| QEMU tests (`make test-iso`, `make test-a11y`) | **Harness fixed, not yet rerun** | The first run failed on three harness faults ([log](iso-fixes-log.md#follow-up-the-first-qemu-run)). Seen in that run: espeakup active on the live system, 41 s of sound from the default boot, and in CI the speech-to-text heard the welcome. `make test-harness` (15 tests) checks the fixed helpers against local zsh and bash. No install has completed yet. |
| Real hardware, DECtalk for AsTeR | Not started | Steps 8 and 9. |
| Signing key, signed repository | Not started | Step 6. Until then `blinux-keyring` isn't built, and `testing-repo` fails. |
| Release | Not started | Step 12, after the ISO-size decision. |

## CI

| Workflow | When | Last result | Expected next |
| --- | --- | --- | --- |
| `ci` | every push and pull request | `01b1305`: lint, unit, packages and iso passed. `integration-smoke` failed on the harness faults, as locally. | All pass. `unit` now also runs `make test-harness`. |
| `testing-repo` | push to `main` touching packages | Fails: `SIGNING_KEY is empty` | Keeps failing until step 6 |
| `nightly` | 03:00 UTC | `5382a25`, before the chroot fix: failed with `Working directory ... already exists`. Its `report` job comments on issue #1 and fails on purpose. | The chroot error is fixed; the full rebuild and the ISO are new ground |
| `upstream` | Mondays | Passed | — |
| `release` | a `v*` tag | Never run | Stops at the size check while the ISO is over 2 GiB |

The four jobs that run `build-repo.sh` fetch the full git history (`fetch-depth: 0`), which the package versions need. A unit test checks this for every workflow job.

## What Blinux ships, in brief

- **Base stack** (`packages/base.txt`, through `blinux-base`): GNOME on Wayland with Orca, console speech with espeakup, PulseAudio, speech-dispatcher with eSpeak NG, Emacs with Emacspeak, zsh, yay. It's installed offline from the ISO's cache.
- **Optional stacks**, installed from the network at install time or later:
  - `blinux-aster`: AsTeR spoken math. DECtalk is built on your own machine by `blinux-aster-setup`.
  - `blinux-docs`.
  - `blinux-hep`: ROOT, Pythia8, FastJet and HepMC3. Geant4, CLHEP, LHAPDF and fastjet-contrib are left out on purpose: HepForge sources or Geant4.
  - `blinux-ml`, and `blinux-ml-cuda`.
- **Drivers:**
  - Open drivers by default.
  - NVIDIA, and NVIDIA + CUDA, offered at install time.
  - `broadcom-wl-dkms` when a Broadcom Wi-Fi card is found and you agree.

## Known limits and loose ends

- **The ISO's size.** See the decision below.
- **The hepmc patch is a workaround.** It defines a CMake target that ROOT's config should define. It's guarded, so it does nothing once ROOT fixes this. If a hepmc pin bump makes it stop applying, the build says so and stops.
- **Versions while you work.** Building with uncommitted changes to `tools/`, `config/`, `keys/` or a PKGBUILD gives a time-stamped version, so every such build makes a new package. Commit before building anything you mean to publish. Packages built in a clone with only part of the history stop with a clear error.
- **The `-git` AUR packages aren't really pinned.** `oh-my-zsh-git` and `zsh-theme-powerlevel10k-git` build whatever their upstream branch holds, and are rebuilt on every run, because the pinned PKGBUILD names an older version than the one built. It costs about a minute. Fixing it means pinning their upstream commit too.
- **The harness on QEMU 11.** QEMU 11.1 leaves the sizes in its WAV recordings at 0. The harness now ignores them. If a later QEMU changes the format further, `make test-harness` won't notice, but the first audio test will.
- **The host's pacman cache** still holds the old `blinux-tools-0.1.0-1` and `blinux-config-0.1.0-1`. Nothing will ask for those names again, so they're harmless; `sudo paccache -r` clears old versions.
- **The live ISO has no Broadcom `wl` driver,** like the stock Arch ISO. Broadcom cards that need it get no Wi-Fi on the live system. Use Ethernet, or the offline install, which needs no network.

## Decisions waiting on you

### The ISO is over GitHub's 2 GiB limit

The ISO built in step 4 is 3588 MiB. From the package sizes, about 1.9 GiB of that is the offline cache, which is already compressed and won't shrink. `release.yml` stops on purpose when the ISO is over 2 GiB. Nothing else depends on the size: local builds, CI and the QEMU tests all work at this size.

The largest items in the cache:

| Package | Size |
| --- | --- |
| The kernel | 151 MiB |
| Intel, NVIDIA (open) and other firmware | together over 350 MiB |
| Firefox | 88 MiB |
| Emacs | 74 MiB |
| `linux-headers` | 70 MiB |
| gcc | 58 MiB |
| WebKit | 2 × 38 MiB |
| LLVM and Clang libraries | 74 MiB |
| `gnome-backgrounds` | 39 MiB |

About 920 MiB of the cache is packages the live system also installs, but the installer needs the package files, not the installed copies.

The options:

1. **Host the ISO outside GitHub Releases.** Use object storage, or a mirror. Upload only the checksums and the signature to the release, with a link. This keeps offline installs, which are central to a talking installer that needs no network. It costs some hosting setup, and a change to `release.yml`.
2. **Ship without the offline cache.** `build-iso.sh --no-offline-cache` builds an ISO of about 1 GiB. Installs then need a network from the start, so a blind user can't install without working Wi-Fi or Ethernet, and Wi-Fi setup is the hardest part to do by ear.
3. **Trim the base stack.** For example, move Firefox, `gnome-backgrounds` and the WebKit apps to an optional stack. This saves a few hundred MiB, probably not 1 GiB, so on its own it likely won't fit.
4. **Split the ISO into parts** for the release. Users then have to join them before writing the USB stick: an extra step, and an awkward one to do by ear.

My recommendation is 1. It keeps the property that matters most, a complete talking install with no network, and it's the only option without a cost to the user. Option 3 is worth doing as well, but doesn't settle this on its own. At 3588 MiB, option 3 can't get under 2 GiB on its own.
