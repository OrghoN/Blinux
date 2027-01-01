# State of the repository

As of 2026-12-05, evening: after your run of the signing steps, and the fixes for what stopped the hardware-test ISO ([diagnosis](hardware-iso-failure.md), [fixes](hardware-iso-fixes-log.md)). Before that, the QEMU tests were run and fixed, described in [vm-tests-log.md](vm-tests-log.md). What to do next is in [next-steps.md](next-steps.md).

## In one paragraph

Every package builds and passes its smoke test, and the ISO builds, locally and in CI. Every QEMU test that has run since the fixes passes: the live system, all eight install cases on UEFI and BIOS, the console speech hand-off, and the accessibility tests. They ran against your ISO from 2026-12-04, with the fixed installer copied in at test time, and the optional stacks served from your local repository. Getting there took fixes to the installer (base install conflicts, offline keyring, offline graphics, its log), a redesign of console speech, and fixes to the tests. All of it is pushed. What's not done: the ISO itself still has the old installer, until you rebuild the packages and the ISO, which need sudo. Where to publish the 3588 MiB ISO is decided: Cloudflare R2, with checksums and signatures on GitHub. Console speech now works with nobody logged in too, tested in QEMU on a copy of the `console-speech` install.

## Git

- Branch `main`, pushed up to the ISO-hosting and docs commits of 2026-12-05. Uncommitted: the console speech work for when nobody is logged in (`blinux-espeakup-router`), still in progress.
- `logs/`, `build/`, `repo/` and `out/` are ignored.

## What works, what's verified, what isn't

| Area | State | Verified by |
| --- | --- | --- |
| Lint (`make lint STRICT=1`) | Passes | `logs/42-lint.log` at `1cd36e4`, and CI. |
| Unit tests (`make unit`, 124 tests) | Pass | `logs/36-unit.log` and `logs/36-unit-root.log`, and CI; plus 5 new for `publish-iso.sh`. |
| Harness self-tests (`make test-harness`, 23 tests) | Pass | `logs/45-harness.log`, and CI's `unit` job. |
| Package build (`scripts/build-repo.sh`) | Works | Your `03-repo.log` at `01b1305`, and CI. Not rebuilt since: `repo/x86_64` holds `blinux-tools` 0.1.0.13, without this round's fixes. |
| Package resolution matrix | Passes, 48 of 48, now checking conflicts too | `logs/20-resolve-matrix.log`. With the old package order it fails all 48 (`logs/20-resolve-matrix-old-order.log`). |
| Smoke tests (`tests/packages/smoke.sh`) | Pass, 5 of 5 | Your `03-packages-tests.log` at `01b1305`, and CI. |
| ISO (`make iso`) | Builds: 3586 MiB | Your `04-iso.log` at `223aca9`, and CI. The rebuild after `deae647` stopped on mirror errors; the download is now retried. **Your ISO predates `SigLevel = Required` and `blinux-keyring`:** step 2 rebuilds it. |
| Installer (`blinux-install`) | **Installs**, online and offline, UEFI and BIOS, encrypted, with all stacks, and with NVIDIA + CUDA | The QEMU runs below, with the installer from this checkout copied into the live system. |
| QEMU tests, live and install (`make test-iso`) | **Pass** | `logs/34-overlay-all-offline-cases.log` (`minimal`, `encrypted`, `bios`, `console-speech` and `offline`, on UEFI and BIOS: 30 passed), and `logs/50-overlay-localrepo-stacks.log` (`all-stacks` and `nvidia-cuda`, from your local repository: 2 passed). |
| Accessibility tests (`make test-a11y`) | **Pass**, 4 of 4 | `logs/41-overlay-a11y.log`. |
| Console speech | Works on a TTY logged in or not, and on the desktop afterwards, in QEMU | A copy of the `console-speech` install, in every state ([log](vm-tests-log.md#12-console-speech-with-nobody-logged-in)), and the `console-speech` case itself, once its test went back to the right VT (`logs/62-test-console-speech.log`, [why](hardware-iso-failure.md#4-console-speech-the-test-went-back-to-the-wrong-vt)). |
| Real hardware | Works | The maintainer tried v0.1.0 on a real computer by 1 January 2027: everything tried worked, speech included. |
| DECtalk for AsTeR | Not started | Step 5. |
| Signing key, signed repository | Key made and published; installed systems require signatures and get `blinux-keyring` | `keys/blinux.asc`, `deae647`, `1b18b30`. `scripts/sign-repo.sh` signs, locally (step 1) and in CI. The `[blinux]` QEMU cases need `BLINUX_TEST_REPO` until the first release creates the `repo` release. |
| Release | Ready to start | Steps 6 to 10 of [your steps to the first release](next-steps.md#your-steps-to-the-first-release). The ISO is hosted on Cloudflare R2 (steps 6 to 8 set it up); `scripts/publish-iso.sh` has 5 unit tests, but no real upload has run yet. |

## CI

| Workflow | When | Last result | Expected next |
| --- | --- | --- | --- |
| `ci` | every push and pull request | `99822df`: **all passed**, `integration-smoke` included. | All pass |
| `testing-repo` | push to `main` touching packages or `keys/` | `2d90181`: **passed**, signed with the testing subkey, `repo-testing` published | Pass |
| `nightly` | 03:00 UTC | 2026-12-05: got further than ever, then failed the `blinux-hep` smoke test on ROOT's exit status. Its `report` job comments on issue #1 and fails on purpose. | Fixed in `fd194c5`; the ISO and QEMU jobs after it are new ground |
| `upstream` | Mondays | Passed | — |
| `release` | a `v*` tag | Never run | Uploads the ISO to R2 once step 6 is done; stops above 4.5 GiB |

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
- **`BLINUX_TEST_OVERLAY` and `BLINUX_TEST_REPO`** are test-only settings. The first copies this checkout's installer into the live system before installing, so installer changes can be tested on an existing ISO; the installed system still gets the `blinux-tools` from the ISO. The second serves a local repository as `[blinux]`. Neither is a substitute for testing the rebuilt ISO itself: step 3. The published `repo` only exists after the first release, so `BLINUX_TEST_REPO` stays needed until then.
- **The GNOME overview opens at login.** That's GNOME's default with no apps open. The accessibility test presses Escape first. For a blind user it means the first key typed after login goes to the overview's search, which Orca reads; probably fine, but worth listening to in step 4.
- **The live ISO has no Broadcom `wl` driver,** like the stock Arch ISO. Broadcom cards that need it get no Wi-Fi on the live system. Use Ethernet, or the offline install, which needs no network.

## Decisions waiting on you

### Decided: the ISO is hosted on Cloudflare R2

The ISO is 3588 MiB, over GitHub's 2 GiB limit for one release file, and about 1.9 GiB of it is the offline cache, which is what makes a talking install with no network possible. You chose to host it on Cloudflare R2, with the checksums and signatures on the GitHub release:

- **Cost:** none within R2's free tier, 10 GB of storage, and downloads are free. `scripts/publish-iso.sh` keeps the two newest releases, about 7 GiB, and `release.yml` stops above 4.5 GiB, where two no longer fit.
- **Trust:** the signatures and checksums are on GitHub, so the ISO host can't change the ISO unnoticed.
- **What's left:** creating the bucket, the token and the GitHub settings: steps 6 to 8 of [your steps to the first release](next-steps.md#your-steps-to-the-first-release). `cf` wasn't signed in here, so Claude couldn't create the bucket.
- **The alternatives** that were compared, SourceForge, Internet Archive, Backblaze B2 and others, are in [iso-hosting.md](iso-hosting.md).
- **Limits:** older releases' ISOs are deleted from the bucket; their checksums stay on GitHub. The free `r2.dev` address is rate-limited; a custom domain on Cloudflare removes that, and only changes `R2_PUBLIC_URL`.

### Decided: console speech with nobody logged in

You asked for console speech with nobody logged in, and it's done: `blinux-espeakup-router.service` moves espeakup between the PulseAudio of the session in front and the sound card itself ([how](build-plan.md#5-audio-and-speech), [tests](vm-tests-log.md#12-console-speech-with-nobody-logged-in)). What's left is to listen to it on real hardware, in step 4, especially on a machine whose first sound card is HDMI.
