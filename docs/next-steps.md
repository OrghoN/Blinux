# Next steps

A runbook: do the steps in order, top to bottom. Each one says what to run, how to tell it worked, and what to do if it didn't. The same commands, without the explanations, are in [next-steps.sh](next-steps.sh), to copy one line at a time. Don't run that file as a whole.

Why things are the way they are is in [repo-state.md](repo-state.md), and what changed most recently is in [iso-fixes-log.md](iso-fixes-log.md). You don't need either to follow this.

Updated 2026-12-04, after step 5's first run. Steps 2 to 4 passed at `01b1305`. Step 5 failed on three faults in the QEMU test harness, not in Blinux. They're now fixed: see [iso-fixes-log.md](iso-fixes-log.md#follow-up-the-first-qemu-run). So: push the fix (step 1), run the new harness self-tests (step 2), then step 5 again. You don't need to redo steps 3 and 4: the ISO you built is still the one to test.

## Before you start

**Where:** a terminal at the top of the repository, on your Arch machine.

**Once in every new terminal**, load the `logged` helper:

```sh
source scripts/logged.sh
```

`logged NAME command` runs the command as usual and also saves everything it prints, errors included, to `logs/NAME`. The log's first line has the time and the commit. Its last line is `# exit status: N`, where 0 means success. No last line means the command was interrupted. Rerunning a step overwrites its log.

**When a step fails:** stop there, and tell Claude "step N failed, read `logs/<the log>`". Don't run later steps first, because most depend on the ones before.

**Long steps:** steps 1, 3 and 4 can take a long time. If you might close the terminal, work inside `tmux` (`sudo pacman -S tmux`, then `tmux`, then `source scripts/logged.sh` again).

**Commands that handle secrets** (step 6) are deliberately not logged.

## Progress

Tick these off as you go.

- [ ] 1. Push, and follow CI
- [ ] 2. Fast checks (only the new `make test-harness` line is new)
- [x] 3. Rebuild the packages and test them (passed at `01b1305`)
- [x] 4. Build the ISO (passed at `01b1305`: 3588 MiB)
- [ ] 5. QEMU tests
- [ ] 6. Signing key and GitHub environments
- [ ] 7. Require signatures
- [ ] 8. Real hardware
- [ ] 9. DECtalk for AsTeR
- [ ] 10. Decide where the ISO is published
- [ ] 11. Protect `main`
- [ ] 12. Tag and release v0.1.0

---

## 1. Push, and follow CI

**Goal:** get the local commits onto GitHub, and see CI build and test them.

You already pushed up to `01b1305`. Its `ci` run passed everything up to `integration-smoke`, which failed on the same harness faults as your step 5. The commit pushed now fixes them.

```sh
logged 01-push.log git push
logged 01-git.log git status -sb
```

**Pass if:**

- `01-push.log` ends with `# exit status: 0`.
- `01-git.log` shows `## main...origin/main` and nothing after it.

Wait about 15 seconds so the new CI run exists, then watch it. The run can take over an hour. You can go on to steps 2 to 4 meanwhile, in another terminal. Ctrl+C stops the watching, not the run.

```sh
logged 01-ci-watch.log gh run watch "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 01-ci-runs.log gh run list --limit 10
```

**Pass if:**

- In `01-ci-runs.log`, the newest `ci` run, for the newest commit, says `completed success`. That includes `integration-smoke`, the QEMU tests, which run at the end, about 50 minutes in. If only `integration-smoke` fails, finish step 5 locally first: its log says more.
- The `testing-repo` run failing is expected until step 6. Ignore it.

**If `ci` failed:** save the error, then tell Claude to read it:

```sh
logged 01-ci-failed.log gh run view "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --log-failed
```

The one failure you can handle yourself is a download that couldn't connect: `curl: (28) Failed to connect`, then `Could not download sources`. That's a network problem between GitHub and that server. Rerun the failed jobs:

```sh
logged 01-ci-rerun.log gh run rerun "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --failed
```

---

## 2. Fast checks

**Goal:** confirm lint and the unit tests pass on your machine, as your user and as root.

```sh
logged 02-lint.log make lint STRICT=1
logged 02-unit.log make unit
logged 02-unit-root.log unshare --map-root-user --map-auto bats -r tests/unit
logged 02-harness.log make test-harness PYTEST=".venv/bin/python -m pytest"
```

The last line is new: the QEMU test harness's self-tests, which need no ISO or VM. It takes a few seconds.

**Pass if:**

- All four end with `# exit status: 0`.
- Both unit logs end their list with `ok 112`.
- `02-harness.log` ends its summary with `15 passed`.

**If lint fails on formatting** after you've edited something, run `make fmt`, then rerun lint.

---

## 3. Rebuild the packages and test them

**Goal:** rebuild Blinux's own packages under their new version numbers, then run the package tests that failed last time.

The AUR packages are already built and get skipped, so this takes a few minutes. It asks for your sudo password.

```sh
logged 03-repo.log sudo scripts/build-repo.sh
logged 03-repo-files.log ls repo/x86_64
```

**Pass if:**

- `03-repo.log` shows `Building blinux-tools`, `Building blinux-config` and `Building blinux-meta`.
- `emacspeak is up to date` and `aster-math is up to date`. If it says `Building emacspeak` with `60.0.` and another number, the fix isn't in: check that `git log --oneline -1` shows `c83216b` or later.
- auctex, fastjet, hepmc, tclx and yay show `is up to date`. `oh-my-zsh-git` and `zsh-theme-powerlevel10k-git` are rebuilt on every run. That's a known issue, harmless, and costs about a minute.
- `03-repo.log` ends with `Repository ready` and `# exit status: 0`. `Skipping blinux-keyring` is expected until step 6.
- `03-repo-files.log` lists `blinux-tools-0.1.0.13-1-any.pkg.tar.zst`, and no `blinux-tools-0.1.0-1-...` any more.

Then the package tests. The first command reruns only the test that failed last time, which takes a minute or two. The second runs them all.

```sh
logged 03-smoke-tools.log sudo tests/packages/smoke.sh blinux-tools
logged 03-packages-tests.log make packages-tests
```

**Pass if:**

- `03-smoke-tools.log` ends with `smoke tests passed: blinux-tools` and `# exit status: 0`.
- `03-packages-tests.log` shows `resolution matrix: 48/48 combinations resolve`.
- It shows `ok:` for yay, blinux-tools, blinux-config, emacspeak and aster-math, then `smoke tests passed`.

**If a smoke test fails:** its `FAIL:` line gives the exit status, and the lines under it end with the command that failed. Tell Claude to read the log.

---

## 4. Build the ISO

**Goal:** build `out/blinux-<date>-x86_64.iso`, and find out how big it is.

It needs about 15 GiB free, so the first command logs the free space. If `df` shows less than that on the repository's disk, free some space first.

```sh
logged 04-disk.log df -h . /var/cache/pacman/pkg
logged 04-iso.log make iso
logged 04-iso-size.log ls -l --block-size=M out/
```

**Pass if:**

- `04-iso.log` shows `Offline cache:` with a size, then `Running mkarchiso`.
- Near its end, it shows `Built .../out/blinux-....iso (N MiB)`, then `# exit status: 0`.
- `04-iso-size.log` lists the ISO, with `sha256sums` and `b2sums` next to it.

**Expected warning:** `warning: ISO is over 2 GiB, which is GitHub's release asset limit`. It doesn't stop anything until the release. Note the size in MiB for step 10.

**If it failed:** the cause is just above the end of `04-iso.log`, usually an `ERROR` line from mkarchiso or an `error:` line from pacman. Tell Claude to read it.

---

## 5. QEMU tests

**Goal:** boot the ISO in virtual machines, check that it speaks, and install it.

These use the ISO from step 4; there's no need to build it again. The first try failed on faults in the test harness, now fixed ([what happened](iso-fixes-log.md#follow-up-the-first-qemu-run)). Run step 2's `make test-harness` first: if that fails, this will too.

Start with the single case CI runs. It boots the live system twice, then installs onto a virtual disk from the network, and boots the result. Allow 30 to 60 minutes. The first run also downloads the speech-to-text model, about 40 MB.

```sh
logged 05-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
logged 05-artifacts.log ls -lR tests/integration/artifacts/
```

**Pass if:** `05-test-iso-minimal.log` ends with `18 passed`, no `failed` or `error`, then `# exit status: 0`. The 18 are 15 harness self-tests, 2 live-boot tests and 1 install test.

**What each failure means**, if one comes back:

- `test_default_boot_speaks`: the live medium was silent, or the speech-to-text didn't hear `install`, `welcome` or `linux`. `tests/integration/artifacts/live-default-uefi.txt` holds what it heard. Listen to `live-default-uefi.wav` yourself.
- `test_live_environment`: a check on the live system failed. The assertion says which.
- `test_first_boot[minimal]` with `ERROR at setup`: the install failed, or the installed system didn't get to a login. `minimal-install-serial.log` holds the install session, the installer's output included. `minimal-boot-serial.log` holds the first boot, if it got that far.
- `test_first_boot[minimal]` with `FAILED`: the install finished, but the installed system failed a check. Its serial log is `minimal-boot-serial.log`.

Only once that passes, run all the cases, then the accessibility tests. These take several hours:

```sh
logged 05-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 05-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"
```

**Pass if:** each ends with `N passed`, no `failed` or `error`, and `# exit status: 0`.

**If a test fails:** `tests/integration/artifacts/` holds that run's serial logs, recorded audio and screenshots. `05-artifacts.log` lists them. Tell Claude which test failed, and to read both logs. Each run overwrites the artifacts, so do this before running anything else.

---

## 6. Signing key and GitHub environments

**Goal:**

- Create the key that signs Blinux packages and releases.
- Back the key up.
- Give GitHub what it needs to sign in CI.

Background is in [keys/README.md](../keys/README.md).

**You'll need:** your email address, and a passphrase you choose and will remember. The testing subkey uses the same passphrase.

**6a. Make the key.** Change the email on the first line before running it. GnuPG asks for the passphrase twice.

```sh
BLINUX_EMAIL="you@example.org"
gpg --quick-generate-key "Blinux package signing <$BLINUX_EMAIL>" ed25519 sign 3y
FPR=$(gpg --with-colons --list-keys "Blinux package signing" | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 1y
SUB=$(gpg --with-colons --list-keys "$FPR" | awk -F: '/^fpr/{n++} /^fpr/ && n==2 {print $10; exit}')
gpg --armor --export "$FPR" > keys/blinux.asc
echo "$FPR:4:" > keys/blinux-trusted
logged 06-key.log gpg --list-keys "$FPR"
```

**Pass if:** `06-key.log` shows one key, with `[S]` on the primary key and `[S]` on one subkey.

`FPR` and `SUB` live only in this terminal. If you open a new one before 6c, set them again with the `FPR=` and `SUB=` lines.

**6b. Back up the private key.** Without this backup, no release can ever be signed again if this machine dies. The file goes in your home folder, never in the repository.

```sh
gpg --armor --export-secret-keys "$FPR" > ~/blinux-signing-key-PRIVATE.asc
```

Copy `~/blinux-signing-key-PRIVATE.asc` to offline storage, such as a USB stick you keep somewhere safe. Then delete it from this machine:

```sh
rm ~/blinux-signing-key-PRIVATE.asc
```

**6c. Create the GitHub environments and secrets.** The `release` environment makes you a required reviewer, so nothing is signed for release without your approval. Each `gh secret set ... PASSPHRASE` line asks you to type the passphrase, so it never lands in your shell history. The `'!'` must stay in single quotes.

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

**Pass if:**

- `06-secrets-release.log` lists `BLINUX_GPG_KEY` and `BLINUX_GPG_PASSPHRASE`.
- `06-secrets-testing.log` lists `BLINUX_TESTING_GPG_KEY` and `BLINUX_TESTING_GPG_PASSPHRASE`.

**If the first `gh api` line fails** with a message about reviewers: required reviewers need a public repository, or a paid plan. Run `gh api -X PUT "repos/$REPO/environments/release"` instead. That creates the environment without the approval gate.

---

## 7. Require signatures

**Goal:** make installed systems refuse unsigned `[blinux]` packages, now that the key exists.

The `sed` changes one `SigLevel` line in `tools/lib/install.sh` to `Required`, and deletes the `TODO(v0.1.0)` comment above it.

```sh
sed -i '/^# TODO(v0.1.0)/,/^SigLevel = Optional TrustAll$/{/^#/d;s/Optional TrustAll/Required/}' tools/lib/install.sh
logged 07-diff.log git diff
logged 07-unit.log make unit
```

**Pass if:**

- `07-diff.log` shows two comment lines removed, and one line changed from `SigLevel = Optional TrustAll` to `SigLevel = Required`. Nothing else should change.
- `07-unit.log` ends with `# exit status: 0`.

Then commit the key and this change, and push:

```sh
git add keys/blinux.asc keys/blinux-trusted tools/lib/install.sh
git commit -m "Signing key, and require signatures from [blinux]"
logged 07-push.log git push
logged 07-ci-runs.log gh run list --limit 5
```

**Pass if:** a few minutes after the push, `testing-repo` shows `completed success` in a fresh `gh run list`. Its packages are now signed, and `blinux-keyring` gets built.

---

## 8. Real hardware

**Goal:** check by ear what no automated test can.

**8a. Write the ISO to a USB stick.** First find the stick's device name:

```sh
logged 08-lsblk.log lsblk -o NAME,SIZE,MODEL,TRAN
```

Find the stick in `08-lsblk.log` by its size and model, with `usb` under TRAN. Replace `sdX` below with its name, such as `sdb`. Everything on that device is erased: be sure it's the stick.

```sh
sudo dd if="$(ls -t out/blinux-*.iso | head -n 1)" of=/dev/sdX bs=4M status=progress oflag=sync
```

**8b. Boot it, and listen for these:**

- [ ] The live system speaks from boot.
- [ ] Orca speaks at the GDM login screen, then keeps speaking after you log in. There should be no gap, and the sound card shouldn't go missing.
- [ ] Orca uses the rate and voice from `clients/00-blinux.conf`.
- [ ] After installing, run `sudo blinux-console-speech enable` and log out to the console. espeakup should keep speaking with nobody logged in.

**8c. Log the services.** Do this on that machine. Clone this repository there, or copy `scripts/logged.sh` into an empty folder, and run from that folder:

```sh
source scripts/logged.sh
logged 08-console-speech-enable.log sudo blinux-console-speech enable
logged 08-console-speech-status.log blinux-console-speech status
logged 08-pactl.log pactl info
logged 08-services.log systemctl --user status pulseaudio speech-dispatcher --no-pager
```

Write what you heard, item by item from the list above, in `logs/08-notes.txt` on that machine. Then copy its `logs/` folder back into this repository's `logs/`.

**Pass if:** every item in 8b worked, and `08-services.log` shows both services `active (running)`.

---

## 9. DECtalk for AsTeR

**Goal:** build the DECtalk voice once, on your own installed Blinux system, and try AsTeR.

`blinux-aster-setup` explains DECtalk's licence and asks before it does anything. This recipe has never been run, so expect to report problems.

```sh
logged 09-install-aster.log sudo pacman -S blinux-aster
logged 09-aster-setup.log blinux-aster-setup
```

Then open Emacs and run `M-x load-library RET aster RET`, then `M-x aster`. Write what happened in `logs/09-notes.txt`.

**Pass if:** both logs end with `# exit status: 0`, and AsTeR reads math aloud in the DECtalk voice.

---

## 10. Decide where the ISO is published

**Goal:** settle how v0.1.0 is distributed, before tagging.

Compare the size you noted in step 4 with GitHub's limit of 2048 MiB per release file.

- **2048 MiB or less:** nothing to do. Go to step 11.
- **Over 2048 MiB** (your ISO is 3588 MiB): pick one of these, and tell Claude which. Claude then changes `release.yml`, and adds the steps here.

| Option | What it costs you |
| --- | --- |
| **A. Host the ISO elsewhere** (recommended): object storage or a mirror, with only checksums, signature and a link on the GitHub release | An account with a storage provider, and its upload credentials as a GitHub secret |
| **B. Release without the offline cache** (about 1 GiB) | Installing then needs a network from the start |
| **C. Trim the base stack**, for example Firefox and `gnome-backgrounds` to an optional stack | Saves a few hundred MiB: not enough by itself at 3588 MiB |
| **D. Split the ISO into parts** | Users join the parts before writing the stick |

The details behind each are in [repo-state.md](repo-state.md#decisions-waiting-on-you).

**Done when:** you've made the choice, and if it changes anything, Claude has committed the change and you've pushed it.

---

## 11. Protect `main`

**Goal:** from now on, nothing merges into `main` unless CI passes.

**Only do this** once CI's `packages`, `iso` and `integration-smoke` jobs have each passed at least once. Check in a fresh `gh run list`. A required check that can't pass blocks every merge, yours included. After this, change `main` through pull requests.

```sh
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 11-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts
```

**Pass if:** `11-protection.log` lists `lint`, `unit`, `packages`, `iso` and `integration-smoke`.

---

## 12. Tag and release v0.1.0

**Goal:** build, sign, test and publish the first release.

**Only do this when** steps 1 to 11 are done.

Tagging starts `release.yml`. It builds and signs everything, then waits for your approval in the `release` environment: approve it in the Actions tab on GitHub. Then it runs the full test suite against the ISO and creates a **draft** release. Wait about 15 seconds after pushing the tag before watching.

```sh
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 12-push-tag.log git push origin v0.1.0
logged 12-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 12-releases.log gh release list
```

**Pass if:**

- `12-release-run.log` ends with `# exit status: 0`.
- `12-releases.log` shows `v0.1.0` as a draft.

Then download the ISO from the draft release, and work through [the release checklist](../tests/manual/release-checklist.md) with the screen off. Only when every item passes, publish:

```sh
gh release edit v0.1.0 --draft=false
```

That makes the release public. It's the last step.

---

## Optional, any time: a bootstrap script in your dotfiles

If `OrghoN/.dotfiles` gets an executable `blinux-bootstrap` script at its top level, `blinux-dotfiles` runs it during install, instead of its own linking. Nothing changes in this repository.
