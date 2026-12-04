# Fixing the first make run: what was done

Written on 2026-12-04. This logs the work that followed [make-failures.md](make-failures.md), which explains why `make lint STRICT=1` and `make packages` failed the first time they ran on a real Arch machine. Each fix was tested, then committed on its own. Each push came after lint and the unit tests passed locally. After each push, CI's result decided the next fix.

## Summary

The three problems in make-failures.md are fixed. Fixing them let CI get further than it ever had, and each step further turned up another bug that had never been reached. Those are fixed too:

| # | Problem | Fix | Commit |
| --- | --- | --- | --- |
| 1 | shfmt rejected 14 shell files | Quoted 6 hyphenated array keys, ran `shfmt -w`, added `make fmt`, plus a test for split keys | `d01a147`, `950c763` |
| 2 | markdownlint failed with 468 issues | `.markdownlint-cli2.yaml` sets the house style, and `--fix` plus one manual edit fixed the rest | `035c242` |
| 3 | The clean chroot was never created | `ensure_chroot` rewritten: `.arch-chroot` marks a finished chroot, and a half-made one is removed | `50c0037` |
| 4 | CI's unit job had failed 3 tests since 2026-11-25, because it runs as root | Root checks go through `id -u`, which tests can stub. Under root, the `.SRCINFO` test runs makepkg as `nobody` | `2893036` |
| 5 | In CI: `systemd-nspawn` found no machine ID | `scripts/ci/arch-run.sh` creates one | `d0edaff` |
| 6 | In CI: `systemd-nspawn` needs systemd over D-Bus | A wrapper in the CI container adds `--keep-unit` | `217d6f7` |
| 7 | `file:///srv/blinux-repo` was the wrong design: devtools reads a `file://` server as a host path | `[blinux]` points at `repo/x86_64` on the host, and the copy into the chroot is gone | `6ff4e10` |
| 8 | `resolve-matrix.sh` got duplicate `[core]` sections from the host's config | It writes its own pacman config | `4c9d80a` |
| 9 | `build-repo.sh` called every package "up to date" when makepkg failed, and built nothing | The directory is chowned before makepkg runs, and a failed or empty package list stops the build | `0f9bce5` |
| 10 | auctex's source signature failed: unknown public key | Each `validpgpkeys` entry is imported into the build user's keyring before the build | `1febf1f` |
| 11 | fastjet-contrib and lhapdf: HepForge serves an anti-bot page instead of the tarball | Left out of Blinux at your request, along with geant4 (hours to build) and clhep (only geant4 needs it) | `db35497` |
| 12 | hepmc: ROOT 6.42's CMake config needs a `uring::uring` target it never defines | `build-repo.sh` applies patches from `packages/aur-patches/`; hepmc's defines the target | `6498f12` |
| 13 | `make iso`: `scripts/build-iso.sh: command not found` | The script was never executable in git; now it is, with a test for every script | `70774c1` |

Problems 7, 9 and 10 would also have stopped `make packages` on your machine. Problems 5 and 6 only affect CI's Docker container.

At the end, `make lint STRICT=1` passes with every tool present: shellcheck, shfmt, the package-list, config and meta checks, markdownlint and lychee. `make unit` passes 92 of 92 tests, both as a normal user and as root, the way CI runs them. There were 71 before. In CI, `lint` and `unit` pass for the first time since the repository was pushed.

**Not done:**

- **Plan step 5 on this machine.** Removing the root-owned `build/chroot` and running `make packages` both need sudo, and this session had no password. The commands are at the top of step 4 in [next-steps.md](next-steps.md#4-build-the-packages-and-the-iso-locally).
- **A full `packages` job in CI.** It used to stop at fastjet-contrib's HepForge download. That package is gone since `db35497`, and the next push shows how far the job gets now.
- **Nothing left about `docs/make.log`.** I committed it by mistake and pushed it, then stopped tracking it. Afterwards it was removed from history; see [Removing docs/make.log from history](#removing-docsmakelog-from-history).

## The conceptual take

Every failure came from the same gap: code that was written but had never run against the real tools. The unit tests stand in stubs for every outside tool, so they checked the scripts' own logic and nothing else. Wherever a stub's behaviour was assumed rather than taken from the real tool, the real tool disagreed:

- **shfmt** rewrites hyphenated array keys as arithmetic.
- **markdownlint** applies defaults nobody chose.
- **mkarchroot** refuses a directory that exists.
- **arch-nspawn** treats a `file://` server as a host path to bind-mount.
- **makepkg** refuses root, and needs to write in a directory even just to list packages.
- **makechrootpkg** checks source signatures against the build user's keyring.

The fixes follow one pattern. Change the code to match the real tool. Then encode that behaviour in a stub that acts like the real thing, or in a config file, so it gets checked from then on. Every new test here was checked to fail on the old code.

The second lesson is about how far each layer had run. CI's `packages` job had never got past setup, because `lint` and `unit` had always failed first. So each fix revealed the next layer, and each layer had a bug no earlier run could have reached. The CI logs were the only way to find them without root, and every one was then reproduced or tested locally where possible. Running the unit tests as root in a user namespace, with `unshare --map-root-user --map-auto`, turned out to be the closest local copy of CI's setup.

## Technical details, commit by commit

### `7653223` Docs: next steps, and what failed in the first make run

This commits `docs/next-steps.md`, `docs/next-steps.sh` and `docs/make-failures.md`, which had been untracked.

### `d01a147` Format the shell scripts with shfmt, and add make fmt

1. Quoted the hyphenated keys in associative array literals: `["ml-cuda"]=` in `scripts/gen-meta.sh`, and `["blinux-tools"]=`, `["blinux-config"]=`, `["aster-math"]=`, `["blinux-hep"]=` and `["blinux-ml"]=` in `tests/packages/smoke.sh`.
2. Ran `shfmt -w -i 4 -ci` on the Makefile's `SHELL_FILES`. 14 files changed, all whitespace and line breaks.
3. Added `make fmt`. It runs shfmt, then `markdownlint-cli2 --fix` if that's installed. The key-quoting rule is explained in the Makefile and in the README's "Running the tests" section.

Checked with `shfmt -d`, `shellcheck -x`, `gen-meta.sh --check`, the static checks, `bash -n tests/packages/smoke.sh` and all 71 unit tests. One slip on the way: the first `make fmt` ran markdownlint's `--fix` before its config existed. I reverted the changes it made in `docs/` before committing.

### `950c763` Test that no array key has been split by shfmt

There's a new test in `tests/unit/build-scripts.bats`. It greps every tracked script for `[a - b]=`. With `[ml - cuda]=` put back into `gen-meta.sh`, it fails.

### `035c242` markdownlint: house style config, and the fixes it asks for

1. Added `.markdownlint-cli2.yaml`. It turns off MD013 (line length) and MD060 (table pipe spacing), and lets MD010 accept tabs in `make` code blocks.
2. `markdownlint-cli2 --fix` made 21 fixes in `docs/build-log.md` and `docs/build-plan.md`. By hand, I gave one code block the language `text`.

### `50c0037` build-repo.sh: create the clean chroot the way devtools expects

`ensure_chroot` treats `build/chroot/root/.arch-chroot` as the sign of a finished chroot. A `root/` without it is left over from a failed run, and gets removed with `rm -rf --one-file-system`. `mkarchroot` gets the plain Arch config, and `[blinux]` is added to the chroot's own `pacman.conf` afterwards. Root checks go through `is_root()`, which asks `id -u`, so tests can stub it.

The new `tests/unit/build-repo.bats` stubs `mkarchroot` to behave like devtools': it refuses a directory that exists, and copies its `-C` config into the chroot. Against the old code, 5 of its first 6 tests fail.

### `a12269c` and `a966dae` Docs

The first version of this log, a status note in next-steps.md and make-failures.md, and a link from build-log.md. The original `4b2958e` also committed `docs/make.log` by mistake, because `git add docs` picked it up. It has since been removed from history, so `a966dae` is that commit without it.

### `2893036` Unit tests pass as root, the way CI runs them

CI's `unit` job runs as root in an `archlinux:base-devel` container. Three tests had failed there since the first push, but never locally:

- `blinux-aster-setup` refuses root, so its two tests stopped at that check. The check now asks `id -u`. A new `stub_uid` helper in `tests/unit/helpers.bash` makes `id -u` report any UID. A new test checks that root is refused.
- `makepkg` refuses root, even for `--printsrcinfo`. As root, the `.SRCINFO` test now copies each package to a `mktemp -d` folder owned by `nobody`, and runs `makepkg` there as `nobody`.

I reproduced the 3 failures, and checked the fixes, with `unshare --map-root-user --map-auto bats -r tests/unit`.

### `0525d2a` Stop tracking docs/make.log, and ignore local make logs

`.gitignore` now has `/docs/*.log`, because next-steps.md writes its logs there.

### `d0edaff` CI: give the Arch container a machine ID for systemd-nspawn

With the chroot fix, CI's `packages` job reached `mkarchroot` for the first time. `pacstrap` succeeded. `mkarchroot`'s final step, `arch-nspawn ... locale-gen`, failed with "Failed to retrieve machine ID": the archlinux Docker image has no `/etc/machine-id`. `scripts/ci/arch-run.sh` now runs `systemd-machine-id-setup` if it's missing.

### `217d6f7` CI: run systemd-nspawn with --keep-unit in the Arch container

The next error was "Failed to open system bus". `systemd-nspawn` asks PID 1 over D-Bus for a scope to run in, and the container has no systemd. `arch-run.sh` now installs a wrapper as `/usr/local/bin/systemd-nspawn`. The wrapper adds `--keep-unit` and drops the `--slice=` that `arch-nspawn` passes, because that option needs the scope. This affects only CI, never a workstation.

### `6ff4e10` build-repo.sh: point [blinux] at the repository on the host

With nspawn working, `arch-nspawn` itself failed: "Failed to clone /srv/blinux-repo". devtools' `arch-nspawn` reads every `file://` server in the chroot's `pacman.conf` as a **host** path, and bind-mounts it into the chroot at the same path. So `file:///srv/blinux-repo` was wrong from the start. Bug B in make-failures.md had the right symptom but the wrong fix. Now:

- `[blinux]` in the chroot is `Server = file://$REPO_DIR`. `REPO_DIR` is made absolute, because it becomes a URL.
- The section is rewritten on every run: removed with `awk`, then appended again. A changed `REPO_DIR` takes effect, and the file doesn't grow.
- `sync_chroot_repo` no longer copies the repository anywhere. It only runs `pacman -Syu` in the chroot, which sees the host directory through the bind mount.

New tests: the server is the host path, the file is identical after a second and a third run, a new `REPO_DIR` replaces the old server without touching the other repositories, and a relative `REPO_DIR` becomes an absolute URL. In CI, the chroot was then created, and `pacman -Syu` ran inside it.

### `4c9d80a` resolve-matrix.sh: a pacman config of its own

`make packages-tests` ran in CI for the first time and failed: "could not register 'core' database (database already registered)". The script copied the host's `[options]` with a `sed` range and added `[core]` and `[extra]` itself, so a differently laid out host config produced duplicates. Run locally as root in a namespace, it failed another way: the host's `DownloadUser = alpm` couldn't write into the private `mktemp` folder. The script now writes the whole config itself.

Run locally after the fix, the script works, but all 48 combinations fail. That's expected: the `repo/x86_64` folder on this machine holds only the earlier `nodeps` builds, so `yay`, `emacspeak`, `tclx` and `oh-my-zsh-git` are missing.

### `0f9bce5` build-repo.sh: never take a failed package list for "up to date"

In the CI run for `4c9d80a`, the build step "passed" without building anything. Every package was reported "up to date", even though the repository was empty: the `repo-testing` release doesn't exist yet. The cause was `package_list`. It runs `makepkg --packagelist` as the build user in a folder that root had just created. makepkg failed because it couldn't write there, and its error went to `/dev/null`. An empty list then counted as "every package is already built". The same would happen on a workstation with sudo: `make packages` would build nothing and report success.

- `build_dir` chowns the folder to the build user before makepkg runs at all.
- `package_list` dies if makepkg fails or lists nothing. Its callers pass that on with `|| exit 1`, because `set -e` is off inside a function called from an `if` condition.

New tests stub `makepkg`, `runuser`, `chown` and `makechrootpkg`, and build `--only blinux-tools`. A failing makepkg and an empty list each stop the build. The chown comes before the first makepkg. A package already in the repository is skipped, and a missing one is built and added with `repo-add`. Against the old code, the first three fail.

### `1febf1f` build-repo.sh: import source signing keys before each build

CI then built for real, and stopped at the first package: auctex, "unknown public key E2FD58BF20485F50". makechrootpkg checks source signatures with `sudo -u <build user> --preserve-env=GNUPGHOME makepkg --verifysource`, so it uses the build user's keyring. Before each build, `import_pgp_keys` now reads `validpgpkeys` from the package's `.SRCINFO`. For each key the build user doesn't already have, it imports the copy the package ships in `keys/pgp/`, or else fetches it from `PGP_KEYSERVER` (`hkps://keyserver.ubuntu.com` by default). gpg runs the same way makechrootpkg runs makepkg.

Of the pinned AUR packages, only auctex lists a key, `70CDE487C45540307F86972BE2FD58BF20485F50`. I fetched it from keyserver.ubuntu.com into a throwaway keyring to check that it's there. The new tests use a copy of `build-repo.sh` in a small tree with one fake package. They cover fetching, importing from `keys/pgp/`, skipping keys the user already has, a package with no keys, and a failed fetch, which stops the build.

## CI status at the time of writing

For `1febf1f`, `lint`, `unit` and `changes` passed, and the `packages` job built real packages for the first time. It created the chroot, fetched auctex's signing key and built auctex, clhep and fastjet, in about 11 minutes. Then it stopped at **fastjet-contrib**: "One or more files did not pass the validity check".

That one isn't a bug in this repository. HepForge, which hosts the source, now answers every download with an anti-bot page, "Making sure you're not a bot!" (7 KB of HTML), instead of the tarball. It does this over both http and https, from CI and from this machine. Two pinned AUR packages download from HepForge:

| Package | Source |
| --- | --- |
| fastjet-contrib 1.052 | `fastjet.hepforge.org/contrib/downloads/fjcontrib-1.052.tar.gz` |
| lhapdf 6.5.5 | `www.hepforge.org/archive/lhapdf/LHAPDF-6.5.5.tar.gz` |

Gentoo's distfiles mirror doesn't have either file. How to get these sources is a decision for you; the options are in [What's next](#whats-next). Until then, every CI run stops at fastjet-contrib, and so will `make packages` on your machine. The packages after it in `aur.lock` (geant4, hepmc, lhapdf and the rest) and the `packages-tests` step haven't run in CI yet.

## Removing docs/make.log from history

At your request, `docs/make.log` was removed from git history, and `main` was force-pushed. Only commits from the one that added it onward were rewritten, with `git filter-branch --index-filter 'git rm --cached --ignore-unmatch docs/make.log'`. The file tree at the tip of `main` didn't change. A message filter also dropped the reference to the old hash from `0525d2a`'s message.

All 12 rewritten commits got new hashes. This file, next-steps.md and make-failures.md quote the new ones. The old hashes are:

| Old | New | Commit |
| --- | --- | --- |
| `4b2958e` | `a966dae` | Docs: the CI root fix in the fixes log and next steps |
| `d52a826` | `0525d2a` | Stop tracking docs/make.log, and ignore local make logs |
| `952499a` | `d0edaff` | CI: give the Arch container a machine ID for systemd-nspawn |
| `613db39` | `217d6f7` | CI: run systemd-nspawn with --keep-unit in the Arch container |
| `1d75aaa` | `6ff4e10` | build-repo.sh: point [blinux] at the repository on the host |
| `e9e916a` | `4c9d80a` | resolve-matrix.sh: a pacman config of its own |
| `06acbb4` | `0f9bce5` | build-repo.sh: never take a failed package list for "up to date" |
| `b5c70dc` | `1febf1f` | build-repo.sh: import source signing keys before each build |
| `042462e` | `f7bbe43` | Docs: the fixes CI turned up, in the fixes log and next steps |
| `e2013b0` | `ca54015` | Docs: CI now builds packages, and stops at HepForge's bot check |
| `3382541` | `3309bf1` | make packages-tests: run resolve-matrix.sh as root too |
| `f344c54` | `4afbd6e` | Next steps, rewritten for where things stand, with every result logged |

Before the rewrite, the old history was saved to a git bundle in the session's scratchpad. GitHub can keep unreferenced commits reachable by hash for a while. Purging them from GitHub completely needs a request to GitHub Support. The file held build output with local paths and no secrets, so that isn't necessary.

## Leaving out geant4, lhapdf and fastjet-contrib

### `db35497` Leave geant4, lhapdf and fastjet-contrib out of blinux-hep

You chose not to fetch the HepForge tarballs by hand, and to drop geant4 as well. Nothing else in Blinux depends on these three. `pythia8` and `root` come from the official repositories and need neither. So:

- `packages/hep.txt` no longer lists them, and has a comment saying why.
- `packages/aur.lock` lost four lines: the three packages, plus `clhep`, which only geant4 needed. I removed the lines rather than rerun `scripts/aur-lock.sh`, because that script re-pins every package to the newest AUR commit, which would also have bumped the other seven. Running the resolver in a scratch copy confirmed the set it needs without them: auctex, fastjet, hepmc, oh-my-zsh-git, tclx, yay and zsh-theme-powerlevel10k-git.
- `blinux-meta` was regenerated with `scripts/gen-meta.sh`. `blinux-hep` lost the three dependencies, its description no longer names Geant4, and `pkgrel` went to 2. The installer's description of the stack in `tools/lib/packages.sh` and the README changed to match. The README tells anyone who wants the three to run `yay -S geant4 lhapdf fastjet-contrib`.
- A new unit test fails if any of the four names shows up again in `packages/*.txt`, `aur.lock` or a PKGBUILD. With the old files restored, it fails.

`make lint STRICT=1` passes, and 93 of 93 unit tests pass as a user and as root.

## The first local build: hepmc and the ISO script

Your first runs of the steps wrote their logs to `logs/`. Three of them failed.

- **`03-repo.log`, exit 255.** auctex and fastjet built. hepmc failed at CMake: `The link interface of target "ROOT::RIO" contains: uring::uring but the target was not found`. ROOT 6.42 is built with io_uring support, and its exported targets link `ROOT::RIO` to `uring::uring`, but `ROOTConfig.cmake` never creates that target. So every project that runs `find_package(ROOT)` fails. It's a ROOT packaging bug, not a hepmc one. Arch's `root` 6.42.00-2 is the newest package, and the pinned hepmc commit is the newest on the AUR, so there was nothing to upgrade to.
- **`03-packages-tests.log`, exit 2.** `target not found: blinux-base` in all 48 combinations. That followed from the build stopping before `blinux-meta`, so it needed no fix.
- **`04-iso.log`, exit 2.** `sudo: scripts/build-iso.sh: command not found`. The script had been committed with mode 644 from the start. CI's `iso` job calls it the same way, but never got that far.

At the same time, CI's run for `04a7a3e` stopped at fastjet: `curl: (28) Failed to connect to fastjet.fr:80`. The run before built fastjet fine, and fastjet.fr answers from this machine, so this was the network between GitHub and that server. The next steps now say how to rerun the failed jobs.

### `70774c1` build-iso.sh: make it executable, so make iso can run it

`git update-index --chmod=+x scripts/build-iso.sh`. A new unit test lists every file with a `#!` line under `scripts/`, `tools/bin/`, `tests/static/` and `tests/packages/` and fails if any isn't executable in git. It fails with the old mode. Files that are sourced or run by an interpreter, such as `profile/profiledef.sh`, the bats files and `tests/guest/a11y_check.py`, are outside those folders.

I also read `build-iso.sh` for anything else that would stop its first run. `profile/pacman.conf` sets no `DownloadUser`, so the offline-cache download runs as root and can read `repo/x86_64` in your home folder, which is private. Every package in `packages/iso.txt`, `microcode.txt` and `drivers-open.txt` is in the official repositories or built in step 3.

### `6498f12` build-repo.sh: patch AUR packages from packages/aur-patches; fix hepmc

- **A place for Blinux's own patches to AUR packages.** `stage_aur` checks out the pinned commit with `-f`, which drops an earlier run's changes, then applies `packages/aur-patches/<pkgbase>/*.patch` with `git apply`, in name order, and logs `Patching <pkgbase> with <file>`. If a patch no longer applies, after a pin bump for example, the build stops and says so.
- **hepmc's patch** writes a small CMake file in `prepare()` that defines `uring::uring` as an imported target linking to `liburing`. It passes the file to CMake with `-D CMAKE_PROJECT_INCLUDE=...`, which runs after `project()` on line 3 of HepMC3's `CMakeLists.txt` and before `find_package(ROOT)` on line 135. I checked it here: HepMC3 3.3.1 failed to configure against this machine's ROOT 6.42 without the file, configured with it, and built and linked `libHepMC3rootIO.so`. The patch also applies to a fresh clone of the AUR repository at the pinned commit. When ROOT fixes its config, the patch can go: the target it defines is guarded with `if(NOT TARGET ...)`.
- **A failed staging step now stops the build.** `main` used to call `build_dir "$(stage_aur ...)"`. `set -e` doesn't react to a failure inside a command substitution used as an argument, so a failed clone or patch would have gone on to build. Both calls now assign first and `exit 1` on failure.
- **`AUR_URL`** sets where package bases are cloned from. The default is the AUR.

New tests use a local git repository as a stand-in AUR. They check that a patch is applied before the build, applied once again on a second run, that a patch that doesn't apply stops the build, and that a package without patches is built as pinned. Another test checks that every folder in `packages/aur-patches/` names a package pinned in `aur.lock`.

`make lint STRICT=1` passes, and 99 of 99 unit tests pass as your user and as root.

## What's next

The steps are in [next-steps.md](next-steps.md), rewritten after this change. The first step pushes these commits and follows the CI run that starts.
