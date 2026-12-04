# Next steps

Rewritten from scratch on 2026-12-04, after the first `make iso` run. That run, and a closer look at the repository, turned up four problems, now fixed in commits that aren't pushed yet. [iso-fixes-log.md](iso-fixes-log.md) says what was wrong and what changed. [repo-state.md](repo-state.md) describes where everything stands, and the one decision waiting on you.

Every command is also in [next-steps.sh](next-steps.sh), one per line, in the same order, so you can copy them one at a time. Don't run that file as a whole: some steps need you to look at a result before going on. Run everything from the top of the repository.

## In short

1. Push. CI should get through `packages` for the first time, then run the `iso` and `integration-smoke` jobs, which have never run.
2. Run the fast checks.
3. Rebuild Blinux's own packages, which now get real version numbers, then rerun the package tests.
4. Build the ISO, and note its size.
5. Run the QEMU tests against it.
6. Then the signing key, signatures, real hardware, DECtalk, branch protection and the release, as before.

## How the logging works

Every command whose result needs checking runs through a small helper, `logged`, from [scripts/logged.sh](../scripts/logged.sh). It shows the output as usual, and also writes all of it, errors included, to a file in `logs/`. Each log starts with the time, the commit and the command, and ends with a line `# exit status: N`, where 0 means success. Running a step again overwrites its log. `logs/` is in `.gitignore`.

If a log has no `# exit status` line at the end, the command was stopped before it finished, for example with Ctrl+C.

So when a step fails, or you're not sure it worked, nothing needs running again: tell Claude "read `logs/04-iso.log`", or open the file yourself. Logs are named after their step, so `ls logs/` shows how far you got. Logs from before this rewrite are still there, until a step overwrites them. The commit in a log's first line tells you which run it is from.

Load the helper once in every new terminal, from the top of the repository. It works in zsh and bash.

```sh
source scripts/logged.sh
```

Commands that ask for a passphrase, or print secrets, are deliberately not logged.

## 1. Push, and follow CI

There are five unpushed commits: the smoke test fix, the three fixes from this round and the docs. Push them, then log the state of the repository.

```sh
logged 01-push.log git push
logged 01-git.log git status -sb
```

**Check:** `01-push.log` ends with `# exit status: 0`. `01-git.log` says `## main...origin/main` with nothing after it.

Then follow the new `ci` run. Wait about 15 seconds after the push first, so the run exists; otherwise the lookup finds the previous run. Each command looks up the newest `ci` run, and the log records which run it was. The `packages` job builds every package from scratch and can take an hour or more. You don't have to watch it: steps 2 to 4 can run at the same time. If you stop watching with Ctrl+C, the run carries on.

```sh
logged 01-ci-watch.log gh run watch "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 01-ci-runs.log gh run list --limit 10
```

When the newest `ci` run in `01-ci-runs.log` shows `completed failure`, log its failed steps:

```sh
logged 01-ci-failed.log gh run view "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --log-failed
```

**Check:** the newest `ci` run says `success`. This would be the first time `packages` passes, and the first time `iso` and `integration-smoke` run at all, so a failure in those two is new ground: `01-ci-failed.log` holds the error, usually just above `##[error]Process completed`. `testing-repo` keeps failing with `SIGNING_KEY is empty` until step 6. That's expected.

If the error is a download that couldn't connect, such as `curl: (28) Failed to connect` followed by `Could not download sources`, that's the network between GitHub and the source's server, not the code. Rerun just the failed jobs:

```sh
logged 01-ci-rerun.log gh run rerun "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --failed
```

## 2. Run the fast checks

`STRICT=1` makes lint fail when a tool is missing, the way CI does. The third command runs the unit tests as root in a user namespace, which is how CI runs them, without needing sudo.

```sh
logged 02-lint.log make lint STRICT=1
logged 02-unit.log make unit
logged 02-unit-root.log unshare --map-root-user --map-auto bats -r tests/unit
```

**Check:** each log ends with `# exit status: 0`. The two unit logs end their test list with `ok 111`. If lint fails on formatting after you change something, `make fmt` fixes what it can by itself.

## 3. Rebuild Blinux's own packages, and test them

Blinux's own packages now take their version from the git history of their sources, so the copies in `repo/x86_64` are out of date and will be rebuilt: `blinux-tools` 0.1.0.13, `blinux-config` 0.1.0.1, and `blinux-base` and the other meta-packages 0.1.0.3. The AUR packages haven't changed, so they're skipped. This takes a few minutes.

```sh
logged 03-repo.log sudo scripts/build-repo.sh
logged 03-repo-files.log ls repo/x86_64
```

**Check:** `03-repo.log` shows `Building blinux-tools`, `Building blinux-config` and `Building blinux-meta`, `is up to date` for every AUR package, and ends with `Repository ready` and `# exit status: 0`. `03-repo-files.log` lists `blinux-tools-0.1.0.13-1-any.pkg.tar.zst`, and no `blinux-tools-0.1.0-1` any more. `blinux-keyring` is skipped until step 6.

If you commit something under `tools/` or `config/` later, the next build gives it a new number by itself. If you build with uncommitted changes, the version gets the time added, such as `0.1.0.13.1764860000`, so each build of work in progress is new too.

Then the package tests. First the smoke test that failed last time, then all of them. The resolution matrix checks that every combination of graphics driver and optional stacks installs without conflicts: 48 combinations. The smoke tests install each package into a fresh root and run a quick check in it.

```sh
logged 03-smoke-tools.log sudo tests/packages/smoke.sh blinux-tools
logged 03-packages-tests.log make packages-tests
```

**Check:** `03-smoke-tools.log` ends with `smoke tests passed: blinux-tools` and `# exit status: 0`. `03-packages-tests.log` shows `resolution matrix: 48/48 combinations resolve`, `ok:` for yay, blinux-tools, blinux-config, emacspeak and aster-math, then `smoke tests passed`. A FAIL line now gives the exit status, and the lines below it end with the command that failed.

## 4. Build the ISO

`scripts/build-iso.sh` copies `profile/` to `build/iso-profile`, downloads `blinux-base` and everything it needs into the ISO's offline cache, then runs `mkarchiso`, which works in `build/iso-work`. The last run got through the offline cache and stopped when mkarchiso couldn't find `broadcom-wl`. The package list now matches the current Arch ISO, and every package on it resolves.

The work directory and the ISO together need roughly 15 GiB free, so log the free space first.

```sh
logged 04-disk.log df -h . /var/cache/pacman/pkg
logged 04-iso.log make iso
logged 04-iso-size.log ls -l --block-size=M out/
```

**Check:** `04-iso.log` shows `Offline cache:` with a size, then `Running mkarchiso`, and near the end `Built .../out/blinux-....iso (N MiB)` and `# exit status: 0`. If it failed, the cause is just above the end, often in mkarchiso's `ERROR` lines or a pacman `error:`.

Expect `warning: ISO is over 2 GiB, which is GitHub's release asset limit`. The estimate is about 3 GiB. It doesn't stop the build or the tests, only the release in step 12. Note the size from `04-iso-size.log`: [repo-state.md](repo-state.md#decisions-waiting-on-you) has the options.

## 5. Run the QEMU tests

These now stop with `no ISO to test` if step 4 didn't produce one, instead of skipping every test and reporting success.

Start with one case on UEFI, the one CI runs. Each failure also leaves a serial log, recorded audio and screenshots in `tests/integration/artifacts/`, and the second command lists them into a log. Once that case passes, run every case, then the accessibility tests. This is their first run against a real ISO, so expect to adjust the serial console and audio timing.

```sh
logged 05-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
logged 05-artifacts.log ls -lR tests/integration/artifacts/
logged 05-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 05-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"
```

**Check:** each pytest log ends with a summary such as `N passed` and `# exit status: 0`. Look out for `skipped` in the summary: only the harness's own self-tests should pass without a VM. For a failure, the artifacts listed in `05-artifacts.log` are the place to look next.

## 6. Create the signing key and the GitHub environments

This follows [keys/README.md](../keys/README.md). The key and the secrets are made here, so these commands aren't logged, except the ones that only list public information.

Set your email first. GnuPG asks for a passphrase. Remember it, because GitHub needs it too, and the testing subkey shares it. The fingerprints are read into variables, so you don't type them. The `'!'` at the end of the subkey export is in single quotes on purpose: in zsh and bash, an unquoted `!` is history expansion.

```sh
BLINUX_EMAIL="you@example.org"  # change this to your email first
gpg --quick-generate-key "Blinux package signing <$BLINUX_EMAIL>" ed25519 sign 3y
FPR=$(gpg --with-colons --list-keys "Blinux package signing" | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 1y
SUB=$(gpg --with-colons --list-keys "$FPR" | awk -F: '/^fpr/{n++} /^fpr/ && n==2 {print $10; exit}')
gpg --armor --export "$FPR" > keys/blinux.asc
echo "$FPR:4:" > keys/blinux-trusted
logged 06-key.log gpg --list-keys "$FPR"
```

**Check:** `06-key.log` shows one key with a `[S]` primary and a `[S]` subkey.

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
logged 06-secrets-release.log gh secret list --env release
logged 06-secrets-testing.log gh secret list --env testing
```

**Check:** the release log lists `BLINUX_GPG_KEY` and `BLINUX_GPG_PASSPHRASE`. The testing log lists `BLINUX_TESTING_GPG_KEY` and `BLINUX_TESTING_GPG_PASSPHRASE`. From now on, the `testing-repo` workflow can sign and publish `repo-testing`. Once it has, CI's `packages` job starts from those packages and only rebuilds what changed.

## 7. Require signatures in installed systems

Now that the key exists, the installer should write `SigLevel = Required` for `[blinux]` instead of `Optional TrustAll`. The `sed` makes exactly that change in `tools/lib/install.sh` and deletes the `TODO(v0.1.0)` comment above it. The other `Optional TrustAll` lines, for the ISO's offline cache and for local test repositories, stay as they are.

```sh
sed -i '/^# TODO(v0.1.0)/,/^SigLevel = Optional TrustAll$/{/^#/d;s/Optional TrustAll/Required/}' tools/lib/install.sh
logged 07-diff.log git diff
logged 07-unit.log make unit
```

**Check:** `07-diff.log` shows only the comment removed and one `SigLevel` changed to `Required`. `07-unit.log` ends with `# exit status: 0`. Then commit the key and the change, and push:

```sh
git add keys/blinux.asc keys/blinux-trusted tools/lib/install.sh
git commit -m "Signing key, and require signatures from [blinux]"
logged 07-push.log git push
logged 07-ci-runs.log gh run list --limit 5
```

## 8. Check the real hardware

Install the ISO on a real machine, or boot it live, and check these by ear:

- **Console speech with no one logged in.** Run `sudo blinux-console-speech enable`, log out to the console, and check that espeakup still speaks, falling back to ALSA when there's no PulseAudio session.
- **speech-dispatcher settings.** Check that Orca uses the rate and voice from `clients/00-blinux.conf`. If it ignores them, those settings move into a `post_install` edit of `speechd.conf`.
- **The hand-off from the login screen.** Orca speaks at GDM, then keeps speaking after you log in, with no gap and no lost sound card.

What you hear can't go in a log, but the state of the services can. On that machine, clone this repository, or copy `scripts/logged.sh` into an empty folder. Then run these from that folder and copy its `logs/` back here afterwards. Note what you heard in a file next to the logs, such as `logs/08-notes.txt`.

```sh
source scripts/logged.sh
logged 08-console-speech-enable.log sudo blinux-console-speech enable
logged 08-console-speech-status.log blinux-console-speech status
logged 08-pactl.log pactl info
logged 08-services.log systemctl --user status pulseaudio speech-dispatcher --no-pager
```

## 9. Build DECtalk for AsTeR, once

The recipe follows Raman's notes but has never run. Run it on your own machine. It explains DECtalk's licence and asks before doing anything. Then try AsTeR in Emacs with `M-x load-library RET aster` and `M-x aster`, and write down what happens in `logs/09-notes.txt`.

```sh
logged 09-install-aster.log sudo pacman -S blinux-aster
logged 09-aster-setup.log blinux-aster-setup
```

## 10. Protect main

Do this only once CI's `packages`, `iso` and `integration-smoke` jobs have each passed at least once. A required check that always fails blocks every merge. The command requires the five CI jobs to pass before anything merges into `main`; their names come from `ci.yml`. After this, change `main` through pull requests.

```sh
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 10-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts
```

**Check:** `10-protection.log` lists the five job names.

## 11. Optional: a bootstrap script in your dotfiles

If `OrghoN/.dotfiles` gets an executable `blinux-bootstrap` script at its top, `blinux-dotfiles` runs it instead of its own linking. Nothing to do in this repository.

## 12. Tag v0.1.0

Once steps 1 to 9 pass, and the ISO-size decision in [repo-state.md](repo-state.md#decisions-waiting-on-you) is made, tag the release. Until then, `release.yml` stops at `Check the size limit for release assets` whenever the ISO is over 2 GiB. `release.yml` builds and signs everything, waits for your approval in the `release` environment, runs the full test suite on the ISO, and creates a draft release. `gh run watch --exit-status` follows the newest `release.yml` run and fails if the run fails. Give the run about 15 seconds to start after the push, or the lookup finds the previous one. Work through [the release checklist](../tests/manual/release-checklist.md) with the screen off, then publish the draft.

```sh
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 12-push-tag.log git push origin v0.1.0
logged 12-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 12-releases.log gh release list
gh release edit v0.1.0 --draft=false  # publishes: only after the checklist passes
```

The last command publishes the release. Only run it after the checklist passes.
