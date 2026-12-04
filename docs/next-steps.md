# Next steps

Rewritten on 2026-12-04, at commit `3382541`. This replaces the first version of this file. The history of how things got here is in [make-failures.md](make-failures.md) and [make-fixes-log.md](make-fixes-log.md).

Every command is also in [next-steps.sh](next-steps.sh), one per line, in the same order, so you can copy them one at a time. Don't run that file as a whole: some steps need you to look at a result before going on. Run everything from the top of the repository.

## Where things stand

| Area | State |
| --- | --- |
| Tools | All installed: devtools, archiso, QEMU, bats, shellcheck, shfmt, markdownlint, lychee, `gh` (logged in), and the test venv in `.venv` |
| `make lint STRICT=1`, `make unit` | Pass locally, as your user and as root (92 tests). Pass in CI. |
| CI `packages` job | Creates the chroot and builds auctex, clhep and fastjet, then stops at fastjet-contrib. HepForge serves an anti-bot page instead of its source. |
| CI `testing-repo` workflow | Fails on every push until the signing key exists (step 7): `SIGNING_KEY is empty`. |
| `make packages` on this machine | Never run to the end. The failed first run left a root-owned `build/chroot` behind. |
| ISO, QEMU tests, signing, release | Not started. |

## Decisions waiting on you

1. **Where CI gets the HepForge sources.** Two pinned AUR packages download from HepForge, which now blocks scripts: fastjet-contrib (`fjcontrib-1.052.tar.gz`) and lhapdf (`LHAPDF-6.5.5.tar.gz`). lhapdf's URL in the AUR package is also dead: it redirects to a 404. On your machine, step 3 gets around this by hand. For CI, I recommend publishing the two tarballs as assets of a `sources` release in this repository, once you've downloaded and checked them in step 3. `build-repo.sh` would then fetch them into `SRCDEST` before building, the way `repo-release.sh` already fetches packages. Uploading is a public action, so it's yours to do. Tell Claude when it's done, and the fetch can be written. The alternatives are a mirror that serves identical files (none found yet), or leaving the HEP stack out of CI.
2. **`docs/make.log` in git history.** It was pushed by mistake in commit `4b2958e` and is no longer tracked. It holds local paths and no secrets. Removing it from history needs a force push to `main`. Leaving it there is harmless.

## How the logging works

Every command whose result needs checking runs through a small helper, `logged`, from [scripts/logged.sh](../scripts/logged.sh). It shows the output as usual, and also writes all of it, errors included, to a file in `logs/`. Each log starts with the time, the commit and the command, and ends with a line `# exit status: N`, where 0 means success. Running a step again overwrites its log. `logs/` is in `.gitignore`.

So when a step fails, or you're not sure it worked, nothing needs running again: tell Claude "read `logs/04-repo.log`", or open the file yourself. Logs are named after their step, so `ls logs/` shows how far you got.

Load the helper once in every new terminal, from the top of the repository. It works in zsh and bash.

```sh
source scripts/logged.sh
```

Commands that ask for a passphrase, or print secrets, are deliberately not logged.

## 1. Record where things stand

One log for the tool versions, one for the repository state, one for the recent CI runs, and one for the failed steps of the latest failed `ci` run. `gh` needs the run's ID when its output goes to a file instead of a terminal, so the command looks it up first, and the log records which run it was.

```sh
logged 01-tools.log pacman -Q archiso devtools arch-install-scripts qemu-full edk2-ovmf libisoburn github-cli bats shellcheck shfmt markdownlint-cli2 lychee
logged 01-git.log git status -sb
logged 01-ci-runs.log gh run list --limit 10
logged 01-ci-failed.log gh run view "$(gh run list --workflow ci.yml --status failure --limit 1 --json databaseId --jq '.[0].databaseId')" --log-failed
```

**Check:** `01-git.log` says `## main...origin/main` with nothing after it. `01-ci-runs.log` shows the newest `ci` run. Its `packages` job is expected to fail at fastjet-contrib until decision 1 is settled.

## 2. Run the fast checks

`STRICT=1` makes lint fail when a tool is missing, the way CI does. The third command runs the unit tests as root in a user namespace, which is how CI runs them, without needing sudo.

```sh
logged 02-lint.log make lint STRICT=1
logged 02-unit.log make unit
logged 02-unit-root.log unshare --map-root-user --map-auto bats -r tests/unit
```

**Check:** each log ends with `# exit status: 0`. The two unit logs end their test list with `ok 92`. If lint fails on formatting after you change something, `make fmt` fixes what it can by itself.

## 3. Download the two HepForge sources by hand

HepForge shows scripts a "Making sure you're not a bot!" page, but a browser gets through. The LHAPDF link isn't the one in the AUR package: that one, under `www.hepforge.org/archive/`, now redirects to a 404, so lhapdf would fail even without the bot check. Open these two links in your browser and save the files to `~/Downloads`:

- <https://fastjet.hepforge.org/contrib/downloads/fjcontrib-1.052.tar.gz>
- <https://lhapdf.hepforge.org/downloads/?f=LHAPDF-6.5.5.tar.gz>

Then move them to `build/sources/`, the source folder for the build in step 4. Check them against the checksums in the pinned AUR PKGBUILDs: an MD5 for fjcontrib and a BLAKE2 for LHAPDF.

```sh
mkdir -p build/sources
mv ~/Downloads/fjcontrib-1.052.tar.gz ~/Downloads/LHAPDF-6.5.5.tar.gz build/sources/
logged 03-sources.log bash -c 'cd build/sources || exit 1; file *; echo "9427a0b20151db828306547c8bfb1653  fjcontrib-1.052.tar.gz" | md5sum -c; m=$?; echo "14677cfb0e40e61006eb2cd69373a14d8c4049a6c19d2a504b736c733be35c25a11362e5aa0d0fe233d7c477fe5f9ef60084ca71330566b2728908017ccf90e7  LHAPDF-6.5.5.tar.gz" | b2sum -c && exit $m'
```

**Check:** `03-sources.log` describes both files as `gzip compressed data`, not HTML, shows `OK` twice, and ends with `# exit status: 0`. Keep these two files: they're also what you'd upload for decision 1.

## 4. Build the packages

### Start clean

The failed first run left a half-made chroot owned by root. `repo/x86_64` holds old test builds from 2026-11-25, made before this week's fixes. `build/pkgs` and `build/aur` are staging folders. All of them are generated, so delete them and start fresh. `build/sources` from step 3 stays.

```sh
logged 04-clean.log sudo rm -rf --one-file-system build/chroot build/chroot-pacman.conf build/pkgs build/aur repo/x86_64
```

### Check the chroot with the two small packages

This creates the clean chroot and builds only `blinux-tools` and `blinux-config`, which takes a few minutes. The second command logs the chroot's `[blinux]` section.

```sh
logged 04-chroot.log sudo scripts/build-repo.sh --only blinux-tools blinux-config
logged 04-chroot-pacman-conf.log grep -A2 '^\[blinux\]' build/chroot/root/etc/pacman.conf
```

**Check:** `04-chroot.log` shows `Creating clean chroot`, then `Building blinux-tools` and `Building blinux-config`, ends with `Repository ready`, and has `# exit status: 0`. `04-chroot-pacman-conf.log` shows `[blinux]` once, with `Server = file://` followed by the absolute path of this repository's `repo/x86_64`.

### Build everything

This builds every AUR package in `packages/aur.lock` and every Blinux package, and takes hours: geant4 alone does. A closed terminal stops it, so run it inside `tmux` (`sudo pacman -S tmux`, then `tmux`, then `source scripts/logged.sh` again inside it). If it stops partway, run the same command again: packages already in `repo/x86_64` are skipped.

`SRCDEST` points makepkg at `build/sources`, where it finds the two HepForge files instead of downloading them. It has to go through `sudo env`, because sudo drops variables otherwise.

```sh
logged 04-repo.log sudo env SRCDEST="$PWD/build/sources" scripts/build-repo.sh
```

**Check:** the log ends with `Repository ready` and `# exit status: 0`. If it failed, the cause is just above the end: look for `==> ERROR`. `blinux-keyring` is skipped until step 7. That's expected.

### Test the packages

The resolution matrix checks that every combination of graphics driver and optional stacks installs without conflicts: 48 combinations. The smoke tests then install each package into a fresh root and run a quick check on it.

```sh
logged 04-packages-tests.log make packages-tests
```

**Check:** `resolution matrix: 48/48 combinations resolve`, no `FAIL:` lines, and `# exit status: 0`.

## 5. Build the ISO

```sh
logged 05-iso.log make iso
logged 05-iso-size.log ls -lh out/
```

**Check:** `05-iso.log` ends with `# exit status: 0`, and `05-iso-size.log` lists one `blinux-*.iso`. GitHub Releases allows at most 2 GiB per file. If the ISO is bigger, trim `packages/base.txt`, or plan to host the ISO elsewhere.

## 6. Run the QEMU tests

Start with one case on UEFI, the one CI runs. Each failure also leaves a serial log, recorded audio and screenshots in `tests/integration/artifacts/`. The second command lists them into a log. Once that case passes, run every case, then the accessibility tests. Expect to adjust the serial console and audio timing.

```sh
logged 06-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
logged 06-artifacts.log ls -lR tests/integration/artifacts/
logged 06-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 06-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"
```

**Check:** each pytest log ends with a summary such as `N passed` and `# exit status: 0`. For a failure, the artifacts listed in `06-artifacts.log` are the place to look next.

## 7. Create the signing key and the GitHub environments

This follows [keys/README.md](../keys/README.md). The key and the secrets are made here, so these commands aren't logged, except the last ones, which only list public information.

Set your email first. GnuPG asks for a passphrase. Remember it, because GitHub needs it too, and the testing subkey shares it. The fingerprints are read into variables, so you don't type them. The `'!'` at the end of the subkey export is in single quotes on purpose: in zsh and bash, an unquoted `!` is history expansion.

```sh
BLINUX_EMAIL="you@example.org"  # change this to your email first
gpg --quick-generate-key "Blinux package signing <$BLINUX_EMAIL>" ed25519 sign 3y
FPR=$(gpg --with-colons --list-keys "Blinux package signing" | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 1y
SUB=$(gpg --with-colons --list-keys "$FPR" | awk -F: '/^fpr/{n++} /^fpr/ && n==2 {print $10; exit}')
gpg --armor --export "$FPR" > keys/blinux.asc
echo "$FPR:4:" > keys/blinux-trusted
logged 07-key.log gpg --list-keys "$FPR"
```

**Check:** `07-key.log` shows one key with a `[S]` primary and a `[S]` subkey.

Back up the private key somewhere offline, such as a USB stick you keep. Without it, you can never sign a release again. The file is written to your home folder, never into the repository. Move it off this machine, then delete it here.

```sh
gpg --armor --export-secret-keys "$FPR" > ~/blinux-signing-key-PRIVATE.asc  # move this to offline storage, then delete it here
```

Now create the two GitHub environments. The `release` environment gets you as a required reviewer, so no release is signed without your approval. Required reviewers need the repository to be public, or a paid GitHub plan. Each `gh secret set` for a passphrase asks you to type it, so it never ends up in your shell history.

```sh
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/environments/release" --input - <<< "{\"reviewers\":[{\"type\":\"User\",\"id\":$(gh api user --jq .id)}]}"
gh api -X PUT "repos/$REPO/environments/testing"
gpg --armor --export-secret-keys "$FPR" | gh secret set BLINUX_GPG_KEY --env release
gh secret set BLINUX_GPG_PASSPHRASE --env release
gpg --armor --export-secret-subkeys "$SUB"'!' | gh secret set BLINUX_TESTING_GPG_KEY --env testing
gh secret set BLINUX_TESTING_GPG_PASSPHRASE --env testing
logged 07-secrets-release.log gh secret list --env release
logged 07-secrets-testing.log gh secret list --env testing
```

**Check:** the release log lists `BLINUX_GPG_KEY` and `BLINUX_GPG_PASSPHRASE`. The testing log lists `BLINUX_TESTING_GPG_KEY` and `BLINUX_TESTING_GPG_PASSPHRASE`. From now on, the `testing-repo` workflow can sign and publish `repo-testing`. Once it has, CI's `packages` job starts from those packages and only rebuilds what changed.

## 8. Require signatures in installed systems

Now that the key exists, the installer should write `SigLevel = Required` for `[blinux]` instead of `Optional TrustAll`. The `sed` makes exactly that change in `tools/lib/install.sh` and deletes the `TODO(v0.1.0)` comment above it. The other `Optional TrustAll` lines, for the ISO's offline cache and for local test repositories, stay as they are.

```sh
sed -i '/^# TODO(v0.1.0)/,/^SigLevel = Optional TrustAll$/{/^#/d;s/Optional TrustAll/Required/}' tools/lib/install.sh
logged 08-diff.log git diff
logged 08-unit.log make unit
```

**Check:** `08-diff.log` shows only the comment removed and one `SigLevel` changed to `Required`. `08-unit.log` ends with `# exit status: 0`. Then commit the key and the change, and push:

```sh
git add keys/blinux.asc keys/blinux-trusted tools/lib/install.sh
git commit -m "Signing key, and require signatures from [blinux]"
git push
logged 08-ci-runs.log gh run list --limit 5
```

## 9. Check the real hardware

Install the ISO on a real machine, or boot it live, and check these by ear:

- **Console speech with no one logged in.** Run `sudo blinux-console-speech enable`, log out to the console, and check that espeakup still speaks, falling back to ALSA when there's no PulseAudio session.
- **speech-dispatcher settings.** Check that Orca uses the rate and voice from `clients/00-blinux.conf`. If it ignores them, those settings move into a `post_install` edit of `speechd.conf`.
- **The hand-off from the login screen.** Orca speaks at GDM, then keeps speaking after you log in, with no gap and no lost sound card.

What you hear can't go in a log, but the state of the services can. On that machine, clone this repository, or copy `scripts/logged.sh` into an empty folder. Then run these from that folder and copy its `logs/` back here afterwards. Note what you heard in a file next to the logs, such as `logs/09-notes.txt`.

```sh
source scripts/logged.sh
logged 09-console-speech-enable.log sudo blinux-console-speech enable
logged 09-console-speech-status.log blinux-console-speech status
logged 09-pactl.log pactl info
logged 09-services.log systemctl --user status pulseaudio speech-dispatcher --no-pager
```

## 10. Build DECtalk for AsTeR, once

The recipe follows Raman's notes but has never run. Run it on your own machine. It explains DECtalk's licence and asks before doing anything. Then try AsTeR in Emacs with `M-x load-library RET aster` and `M-x aster`, and write down what happens in `logs/10-notes.txt`.

```sh
logged 10-install-aster.log sudo pacman -S blinux-aster
logged 10-aster-setup.log blinux-aster-setup
```

## 11. Protect main

Do this only once CI's `packages`, `iso` and `integration-smoke` jobs have passed at least once, which needs decision 1 first. A required check that always fails blocks every merge. The command requires the five CI jobs to pass before anything merges into `main`; their names come from `ci.yml`. After this, change `main` through pull requests.

```sh
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 11-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts
```

**Check:** `11-protection.log` lists the five job names.

## 12. Optional: a bootstrap script in your dotfiles

If `OrghoN/.dotfiles` gets an executable `blinux-bootstrap` script at its top, `blinux-dotfiles` runs it instead of its own linking. Nothing to do in this repository.

## 13. Tag v0.1.0

Once steps 1 to 10 pass, tag the release. `release.yml` builds and signs everything, waits for your approval in the `release` environment, runs the full test suite on the ISO, and creates a draft release. `gh run watch --exit-status` follows the newest `release.yml` run and fails if the run fails. Give the run a few seconds to start after the push, or the lookup finds the previous one. Work through [the release checklist](../tests/manual/release-checklist.md) with the screen off, then publish the draft.

```sh
git tag -a v0.1.0 -m "Blinux 0.1.0"
git push origin v0.1.0
logged 13-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 13-releases.log gh release list
gh release edit v0.1.0 --draft=false  # publishes: only after the checklist passes
```

The last command publishes the release. Only run it after the checklist passes.
