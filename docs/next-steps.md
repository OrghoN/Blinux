# Next Steps

Written on 2026-12-04, after the last commit, `5382a25`. Everything in the plan is written and pushed to `origin/main`. Nothing that needs root, KVM or GitHub settings has run yet. This is the order to do that in. It follows the open items in [build-log.md](build-log.md#open-items).

**Update, later on 2026-12-04:** steps 1 to 3 have run. Step 3 and the start of step 4 failed. [make-failures.md](make-failures.md) says why, and [make-fixes-log.md](make-fixes-log.md) records the fixes, including five more problems found by running them in CI. `make lint STRICT=1` and `make unit` now pass, locally and in CI. Step 4 needs the chroot that the failed run left behind to be removed first, as below.

Every command here is also in [next-steps.sh](next-steps.sh), one per line, in the same order, so you can copy them one at a time. Don't run that file as a whole: some steps need you to check the result before going on. Run every command from the top of the repository.

## 1. Install the tools that are missing

This machine doesn't have `gh`, `bats`, `shellcheck`, `shfmt`, `devtools` (for `makechrootpkg`) or QEMU, so most of the test layers can't run yet. Update the system first: if the package database is out of date, pacman asks the mirror for versions it no longer has and fails with a 404. Use `-Syu`, never `-Sy` on its own, which is a partial upgrade. Then install the tools and log `gh` in to GitHub. The QEMU harness's Python packages go in a virtual environment in `.venv`, which git ignores, because `vosk` isn't packaged for Arch.

```sh
sudo pacman -Syu
sudo pacman -S --needed github-cli bats shellcheck shfmt devtools qemu-full edk2-ovmf libisoburn jq python-jsonschema markdownlint-cli2 lychee
gh auth login
python -m venv .venv
.venv/bin/pip install -r tests/integration/requirements.txt
```

If `markdownlint-cli2` or `lychee` isn't in the official repositories, install it with `yay -S`. `libisoburn` provides `xorriso`.

## 2. See whether CI has run on main

Pushing `main` started `ci.yml`. Until commit `2893036`, its `lint` and `unit` jobs failed on every push, so `packages` and the later jobs never ran. Since then, the `packages` job has got further with each fix. See the CI status in [make-fixes-log.md](make-fixes-log.md#ci-status-at-the-time-of-writing). If a run failed at its first step, seeding from `repo-testing`, rerun it: that step depends on GitHub's API, which was returning errors at the time. List its runs, and if the last one failed, print only the failed steps' logs. `nightly.yml` and `testing-repo.yml` may also have run, and the testing one fails until step 6 is done.

```sh
gh run list --limit 10
gh run view --log-failed
```

## 3. Run the fast checks locally, with every tool present

`STRICT=1` makes lint fail when a tool is missing, the way CI does. Both pass as of commit `b5c70dc`: lint with every tool, and 92 of 92 unit tests. CI runs the unit tests as root, so to check that locally without sudo, run them in a user namespace: `unshare --map-root-user --map-auto bats -r tests/unit`.

```sh
make lint STRICT=1
make unit
```

If lint fails on formatting after you change a script or a doc, `make fmt` fixes what can be fixed by itself. In shell scripts, quote associative array keys that contain `-`, such as `["ml-cuda"]=`, or shfmt rewrites them as arithmetic.

## 4. Build the packages and the ISO locally

This is the part that has never run to the end. The first `make packages` stopped before it built anything, because the clean chroot was never created. `scripts/build-repo.sh` is fixed, and would now remove the half-made chroot itself. Before building a package, it also imports the PGP keys its sources are signed with (only auctex has one) into your keyring, from keyserver.ubuntu.com. Delete it by hand once anyway, along with the config file the old script wrote, so the run starts clean. Both belong to root.

Write the output with `tee`, not `tee -a`, so each run gets a fresh log. **The full build will stop at fastjet-contrib**: HepForge, which hosts its source and lhapdf's, now serves an anti-bot page instead of the file. See [what's next in the fixes log](make-fixes-log.md#whats-next) for the options. Expect more fixes after the chroot: the AUR builds, geant4 (it takes hours, so use `tmux`), the offline cache and `mkarchiso`. To try the chroot quickly, rebuild only the two small packages first. `--force` is needed because the earlier `nodeps` builds already put them in `repo/x86_64`, and the script would otherwise skip them.

```sh
sudo rm -rf --one-file-system build/chroot build/chroot-pacman.conf
sudo scripts/build-repo.sh --force --only blinux-tools blinux-config
grep -A2 '^\[blinux\]' build/chroot/root/etc/pacman.conf
make packages 2>&1 | tee docs/make.log
make iso 2>&1 | tee docs/make-iso.log
ls -lh out/
```

The `grep` should show the `[blinux]` section once, with `Server = file://` followed by the absolute path of this repository's `repo/x86_64`. devtools bind-mounts that folder into the chroot. Then check the ISO size. If it's over 2 GiB, trim `packages/base.txt` or plan to host the ISO outside GitHub Releases, which limits each file to 2 GiB.

## 5. Run the QEMU tests locally

Start with one case, on UEFI, the same one CI runs. Failures leave the serial log, recorded audio and screenshots in `tests/integration/artifacts/`. Once that passes, run every case, then the accessibility tests. Expect to adjust the serial console and audio timing.

```sh
make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
ls tests/integration/artifacts/
make test-iso PYTEST=".venv/bin/python -m pytest"
make test-a11y PYTEST=".venv/bin/python -m pytest"
```

## 6. Create the signing key and the GitHub environments

This follows [keys/README.md](../keys/README.md). Set your email first. GnuPG asks for a passphrase for the key; remember it, because GitHub needs it too. The testing subkey shares that passphrase.

The fingerprints are read into variables, so you don't type them. The `'!'` at the end of the subkey export is in single quotes on purpose: in zsh and bash, an unquoted `!` is history expansion.

```sh
BLINUX_EMAIL="you@example.org"  # change this to your email first
gpg --quick-generate-key "Blinux package signing <$BLINUX_EMAIL>" ed25519 sign 3y
FPR=$(gpg --with-colons --list-keys "Blinux package signing" | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 1y
SUB=$(gpg --with-colons --list-keys "$FPR" | awk -F: '/^fpr/{n++} /^fpr/ && n==2 {print $10; exit}')
echo "primary $FPR, subkey $SUB"
gpg --armor --export "$FPR" > keys/blinux.asc
echo "$FPR:4:" > keys/blinux-trusted
```

Back up the private key somewhere offline, such as a USB stick you keep. Without it, you can never sign a release again.

```sh
gpg --armor --export-secret-keys "$FPR" > ~/blinux-signing-key-PRIVATE.asc  # move this to offline storage, then delete it here
```

The file is written to your home folder, never into the repository. Move it off this machine, then delete it here.

Now create the two GitHub environments. The `release` environment gets you as a required reviewer, so no release is signed without your approval. Required reviewers need the repository to be public, or a paid GitHub plan. Then store the keys as secrets. Each `gh secret set` for a passphrase asks you to type it, so it never ends up in your shell history.

```sh
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/environments/release" --input - <<< "{\"reviewers\":[{\"type\":\"User\",\"id\":$(gh api user --jq .id)}]}"
gh api -X PUT "repos/$REPO/environments/testing"
gpg --armor --export-secret-keys "$FPR" | gh secret set BLINUX_GPG_KEY --env release
gh secret set BLINUX_GPG_PASSPHRASE --env release
gpg --armor --export-secret-subkeys "$SUB"'!' | gh secret set BLINUX_TESTING_GPG_KEY --env testing
gh secret set BLINUX_TESTING_GPG_PASSPHRASE --env testing
gh secret list --env release
gh secret list --env testing
```

## 7. Require signatures in installed systems

Now that the key exists, the installer should write `SigLevel = Required` for `[blinux]` instead of `Optional TrustAll`. The command below makes exactly that change in `tools/lib/install.sh` and deletes the `TODO(v0.1.0)` comment above it. The other `Optional TrustAll` lines, for the ISO's own offline cache and for local test repositories, stay as they are.

Then rerun the unit tests, check the diff, and commit the key and the change.

```sh
sed -i '/^# TODO(v0.1.0)/,/^SigLevel = Optional TrustAll$/{/^#/d;s/Optional TrustAll/Required/}' tools/lib/install.sh
git diff
make unit
git add keys/blinux.asc keys/blinux-trusted tools/lib/install.sh
git commit -m "Signing key, and require signatures from [blinux]"
git push
```

## 8. Protect main

Require the five CI jobs to pass before anything merges into `main`. Their names come from `ci.yml`. The second command reads the setting back. After this, change `main` through pull requests.

```sh
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts
```

## 9. Check what only real hardware can show

Install the ISO on a real machine, or boot it live, and check these by ear:

- **Console speech with no one logged in.** Run `sudo blinux-console-speech enable`, log out to the console, and check that espeakup still speaks, falling back to ALSA when there's no PulseAudio session.
- **speech-dispatcher settings.** Check that Orca uses the rate and voice from `clients/00-blinux.conf`. If it ignores them, those settings move into a `post_install` edit of `speechd.conf`.
- **The hand-off from the login screen.** Orca speaks at GDM, then keeps speaking after you log in, with no gap and no lost sound card.

```sh
sudo blinux-console-speech enable
blinux-console-speech status
pactl info
systemctl --user status pulseaudio speech-dispatcher
```

## 10. Build DECtalk for AsTeR, once

The recipe follows Raman's notes but has never run. Run it on your own machine, then try AsTeR in Emacs with `M-x load-library RET aster` and `M-x aster`.

```sh
sudo pacman -S blinux-aster
blinux-aster-setup
```

## 11. Optional: a bootstrap script in your dotfiles

If `OrghoN/.dotfiles` gets an executable `blinux-bootstrap` script at its top, `blinux-dotfiles` runs it instead of its own linking. Nothing to do in this repository.

## 12. Tag v0.1.0

Once steps 2 to 10 pass, tag the release. `release.yml` builds and signs everything, waits for your approval in the `release` environment, runs the full test suite on the ISO, and creates a draft release. Work through [the release checklist](../tests/manual/release-checklist.md) with the screen off, then publish the draft.

```sh
git tag -a v0.1.0 -m "Blinux 0.1.0"
git push origin v0.1.0
gh run watch
gh release list
gh release edit v0.1.0 --draft=false  # publishes: only after the checklist passes
```

The last command publishes the release. Only run it after the checklist passes.
