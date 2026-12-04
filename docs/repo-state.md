# State of the repository

As of 2026-12-04, at `c83216b`, after the commits described in [iso-fixes-log.md](iso-fixes-log.md), including its follow-up. What to do next is in [next-steps.md](next-steps.md).

## In one paragraph

Every package builds, locally and in CI. The package tests and the ISO build failed for reasons that are now fixed, but they need root, so they haven't been run since the fixes. Nothing has booted yet: no ISO has been built, so no QEMU test has run against one. All checks that don't need root pass: lint, and 112 unit tests as your user and as root. Two commits are local and unpushed. One decision is yours: the ISO will probably be about 3 GiB, over GitHub's 2 GiB limit for one release file.

## Git

- Branch `main`. You pushed up to `8cb1da6`.
- Unpushed: `c83216b`, which fixes the emacspeak version, and the docs commit after it. Step 1 of the next steps pushes them.
- The working tree is clean after that. `logs/`, `build/`, `repo/` and `out/` are ignored.

## What works, what's verified, what isn't

| Area | State | Verified by |
| --- | --- | --- |
| Lint (`make lint STRICT=1`) | Passes | Locally, at the last commit. Covers shellcheck, shfmt, the package lists (now including the ISO's own lists), configs, the generated meta PKGBUILD, markdownlint and lychee. |
| Unit tests (`make unit`, 112 tests) | Pass | Locally as your user, and as root through `unshare`. CI's `unit` job passed at `8cb1da6`, with 111 tests then. |
| Package build (`scripts/build-repo.sh`) | Works | `logs/03-repo.log`: everything built locally at `675810e`. CI's `packages` job built everything at `675810e` too. |
| Blinux's own package versions | **Changed in `c36c088`, corrected in `c83216b`** | Unit tests, and staging every local package from this repository. The first local build with `c36c088` stopped at emacspeak, whose version it wrongly changed. Your `repo/x86_64` still has the old `0.1.0-1` builds, from `04a7a3e`. The next build replaces them with `blinux-tools` 0.1.0.13, `blinux-config` 0.1.0.1, and the meta-packages 0.1.0.3. |
| AUR packages | 7 pinned in `packages/aur.lock` | Built locally and in CI. hepmc carries one patch, `packages/aur-patches/hepmc/`, for ROOT 6.42's missing `uring::uring` CMake target. |
| Package resolution matrix | Passes, 48 of 48 | Locally and in CI, at `675810e`. |
| Smoke tests (`tests/packages/smoke.sh`) | **Fixed, not yet run** | The `blinux-tools` (local and CI) and `yay` (CI only) failures were faults in the test ([smoke-test-failure.md](smoke-test-failure.md)). The fixed `blinux-tools` check passes as a unit test against `tools/bin`. emacspeak, aster-math and blinux-config passed already. |
| ISO profile (`profile/`) | **Fixed, not yet built** | mkarchiso stopped on `broadcom-wl`, which Arch dropped. The package list now matches archiso 92's releng profile. Without root, the 482 live packages and the 886 offline-cache packages all resolve against the current repos and your `[blinux]` repo. |
| Installer (`blinux-install`) | Unit-tested in dry-run mode | 18 install tests over the fixture configs. A Broadcom card now gets `broadcom-wl-dkms`. It has never run on a real disk or VM. |
| QEMU tests (`make test-iso`, `make test-a11y`) | **Never run against an ISO** | They now refuse to run without an ISO, instead of skipping and reporting success. Only the audio harness's own self-tests have run (3 passed). |
| Real hardware, DECtalk for AsTeR | Not started | Steps 8 and 9. |
| Signing key, signed repository | Not started | Step 6. Until then `blinux-keyring` isn't built, and `testing-repo` fails. |
| Release | Not started | Step 12, after the ISO-size decision. |

## CI

| Workflow | When | Last result | Expected next |
| --- | --- | --- | --- |
| `ci` | every push and pull request | `675810e`: changes, lint and unit passed. `packages` built everything, then failed the smoke tests. `iso` and `integration-smoke` were skipped. | `packages` passes, then `iso` and `integration-smoke` run for the first time. |
| `testing-repo` | push to `main` touching packages | Fails: `SIGNING_KEY is empty` | Keeps failing until step 6 |
| `nightly` | 03:00 UTC | `5382a25`, before the chroot fix: failed with `Working directory ... already exists`. Its `report` job comments on issue #1 and fails on purpose. | The chroot error is fixed; the full rebuild and the ISO are new ground |
| `upstream` | Mondays | Passed | — |
| `release` | a `v*` tag | Never run | Stops at the size check while the ISO is over 2 GiB |

The four jobs that run `build-repo.sh` now fetch the full git history (`fetch-depth: 0`), which the package versions need. A unit test checks this for every workflow job. The `ci` run for `8cb1da6` will fail in `packages` on emacspeak, like the local build. The next push fixes that.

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
- **The host's pacman cache** still holds the old `blinux-tools-0.1.0-1` and `blinux-config-0.1.0-1`. Nothing will ask for those names again, so they're harmless; `sudo paccache -r` clears old versions.
- **The live ISO has no Broadcom `wl` driver,** like the stock Arch ISO. Broadcom cards that need it get no Wi-Fi on the live system. Use Ethernet, or the offline install, which needs no network.

## Decisions waiting on you

### The ISO is likely over GitHub's 2 GiB limit

From the package sizes, the offline cache is about 1.9 GiB, and the live system about 1.1 GiB of packages before squashfs. Package files are already compressed, so the cache won't shrink. Expect an ISO of about 3 GiB. Step 4 gives the real number. `release.yml` stops on purpose when the ISO is over 2 GiB. Nothing else depends on the size: local builds, CI and the QEMU tests all work at 3 GiB.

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

My recommendation is 1. It keeps the property that matters most, a complete talking install with no network, and it's the only option without a cost to the user. Option 3 is worth doing as well, but doesn't settle this on its own. Wait for the real size from step 4 before deciding.
