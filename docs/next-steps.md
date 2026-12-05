# Next steps

A runbook: do the steps in order, top to bottom. Each one says what to run, how to tell it worked, and what to do if it didn't. The same commands, without the explanations, are in [next-steps.sh](next-steps.sh), to copy one line at a time. Don't run that file as a whole.

Why things are the way they are is in [repo-state.md](repo-state.md), and what changed most recently is in [vm-tests-log.md](vm-tests-log.md). You don't need either to follow this.

Updated 2026-12-05. Claude ran the QEMU tests without sudo, found and fixed what failed, and pushed the fixes: steps 1 and 2 are done. Every QEMU test passed, against your ISO with the fixed installer copied in at test time. What's left for you starts at step 3: rebuild the packages and the ISO, which need sudo, so the fixes are on the ISO itself, then run the QEMU tests once more on it. After that comes the signing key (step 6).

## Before you start

**Where:** a terminal at the top of the repository, on your Arch machine.

**Once in every new terminal**, load the `logged` helper:

```sh
source scripts/logged.sh
```

`logged NAME command` runs the command as usual and also saves everything it prints, errors included, to `logs/NAME`. The log's first line has the time and the commit. Its last line is `# exit status: N`, where 0 means success. No last line means the command was interrupted. Rerunning a step overwrites its log.

**Log numbers:** logs `01-` to `19-` are yours. Claude's runs are `20-` onwards; don't reuse those numbers.

**When a step fails:** stop there, and tell Claude "step N failed, read `logs/<the log>`". Don't run later steps first, because most depend on the ones before.

**Long steps:** steps 3, 4 and 5 can take a long time. If you might close the terminal, work inside `tmux` (`sudo pacman -S tmux`, then `tmux`, then `source scripts/logged.sh` again).

**Commands that handle secrets** (steps 6 and 10) are deliberately not logged.

## Progress

Tick these off as you go.

- [x] 1. Push, and follow CI (Claude pushed up to `1cd36e4`; check the last run below)
- [x] 2. Fast checks (Claude ran them at `1cd36e4`: `logs/36-*.log`, `logs/42-lint.log`)
- [ ] 3. Rebuild the packages and test them
- [ ] 4. Build the ISO
- [ ] 5. QEMU tests, on the new ISO
- [ ] 6. Signing key and GitHub environments
- [ ] 7. Require signatures
- [ ] 8. Real hardware
- [ ] 9. DECtalk for AsTeR
- [ ] 10. Set up ISO hosting on Cloudflare R2
- [ ] 11. Protect `main`
- [ ] 12. Tag and release v0.1.0

---

## 1. Push, and follow CI

**Done by Claude.** All fixes are pushed. One thing to check: whether the last `ci` run passed.

```sh
logged 01-git.log git status -sb
logged 01-ci-runs.log gh run list --limit 10
```

**Pass if:**

- `01-git.log` shows `## main...origin/main` and nothing after it.
- In `01-ci-runs.log`, the newest `ci` run says `completed success`. If it's still `in_progress`, watch it (Ctrl+C stops the watching, not the run):

  ```sh
  logged 01-ci-watch.log gh run watch "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
  ```

- The `testing-repo` run failing is expected until step 6. Ignore it.

**If `ci` failed:** save the error, then tell Claude to read it:

```sh
logged 01-ci-failed.log gh run view "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --log-failed
```

The one failure you can handle yourself is a download that couldn't connect: `curl: (28) Failed to connect`, then `Could not download sources`. That's a network problem between GitHub and that server: `fastjet.fr` did this once. Rerun the failed jobs:

```sh
logged 01-ci-rerun.log gh run rerun "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --failed
```

---

## 2. Fast checks

**Done by Claude**, at `1cd36e4`. To repeat them yourself:

```sh
logged 02-lint.log make lint STRICT=1
logged 02-unit.log make unit
logged 02-unit-root.log unshare --map-root-user --map-auto bats -r tests/unit
logged 02-harness.log make test-harness PYTEST=".venv/bin/python -m pytest"
```

**Pass if:** all four end with `# exit status: 0`, both unit logs end their list with `ok 124`, and `02-harness.log` ends with `23 passed`.

---

## 3. Rebuild the packages and test them

**Goal:** build `blinux-tools` with the installer fixes, under a new version number, and check that the base system now resolves without conflicts.

It asks for your sudo password. The AUR packages are already built and get skipped, so this takes a few minutes.

```sh
logged 03-repo.log sudo scripts/build-repo.sh
logged 03-repo-files.log ls repo/x86_64
logged 03-packages-tests.log make packages-tests
```

**Pass if:**

- `03-repo.log` shows `Building blinux-tools` and ends with `Repository ready` and `# exit status: 0`. `Skipping blinux-keyring` is expected until step 6.
- `03-repo-files.log` lists a `blinux-tools-0.1.0.N-1-any.pkg.tar.zst` with N above 13, and `blinux-config` and the meta-packages with new numbers too.
- `03-packages-tests.log` shows `resolution matrix: 48/48 combinations resolve`, then `ok:` for each smoke test and `smoke tests passed`.

The resolution matrix is stricter now: it also checks for conflicting packages, which is what stopped the first install. If it fails, its `FAIL:` lines name the two packages. Tell Claude to read the log.

---

## 4. Build the ISO

**Goal:** a new `out/blinux-<date>-x86_64.iso` with the fixed `blinux-tools` on it.

It needs about 15 GiB free. If `df` shows less on the repository's disk, free some space first. A build on the same day as the last one replaces it.

```sh
logged 04-disk.log df -h . /var/cache/pacman/pkg
logged 04-iso.log make iso
logged 04-iso-size.log ls -l --block-size=M out/
```

**Pass if:**

- `04-iso.log` shows `Offline cache:` with a size, then `Running mkarchiso`.
- Near its end, it shows `Built .../out/blinux-....iso (N MiB)`, then `# exit status: 0`.
- `04-iso-size.log` lists the ISO, with `sha256sums` and `b2sums` next to it.

There's no size warning at 3588 MiB any more: releases host the ISO on Cloudflare R2 (step 10). The build warns only above 4.5 GiB, where two releases no longer fit in R2's free 10 GB.

**If it failed:** the cause is just above the end of `04-iso.log`, usually an `ERROR` line from mkarchiso or an `error:` line from pacman. Tell Claude to read it.

---

## 5. QEMU tests, on the new ISO

**Goal:** run every QEMU test against the ISO from step 4, as shipped. Claude's runs copied the fixed installer into your old ISO at test time (`BLINUX_TEST_OVERLAY=1`); these don't, so they test the ISO itself.

Two settings matter:

- **`BLINUX_TEST_REPO=repo/x86_64`** serves your local package repository to the virtual machines, so the `all-stacks` and `nvidia-cuda` cases can install the optional stacks. Without it they'd download them from the GitHub release `repo`, which only exists after step 6. The other cases don't use it.
- Don't set `BLINUX_TEST_OVERLAY`: the point now is to test what's on the ISO.

First the single case CI runs, 30 to 60 minutes:

```sh
logged 05-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
```

**Pass if:** it ends with `N passed`, no `failed` or `error`, then `# exit status: 0`.

Only once that passes, all the cases, on both UEFI and BIOS, then the accessibility tests. The first takes several hours: `nvidia-cuda` downloads CUDA.

```sh
BLINUX_TEST_REPO=repo/x86_64 logged 05-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 05-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"
logged 05-artifacts.log ls -lR tests/integration/artifacts/
```

**Pass if:** each ends with `N passed`, no `failed` or `error`, and `# exit status: 0`. `make test-a11y` reuses the disk from the `minimal` install, so run it after `make test-iso`.

**What a failure means:**

- `test_default_boot_speaks`: the live medium was silent, or the speech-to-text didn't hear `install`, `welcome` or `linux`. `tests/integration/artifacts/live-default-uefi.txt` holds what it heard.
- `test_first_boot[CASE]` with `ERROR at setup`: the install failed. The error shows the installer's output and the last 60 lines of its log. `CASE-install-serial.log` holds the whole install session.
- `test_first_boot[CASE]` with `FAILED`: the install finished, but the installed system failed a check. Its serial log is `CASE-boot-serial.log`, and the recording `CASE-boot.wav`.

**If a test fails:** tell Claude which, and to read the log. Each run overwrites the artifacts, so do this before running anything else.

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

Then run the two cases that install from `[blinux]` against the published, signed repository, without `BLINUX_TEST_REPO`. Installed systems now require signatures, so this also checks that the signing works end to end. It needs a new ISO (step 4) first, since the `SigLevel` line is in the installer.

```sh
logged 07-iso.log make iso
logged 07-test-iso-stacks.log make test-iso CASES="all-stacks nvidia-cuda" FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
```

**Pass if:** both logs end with `# exit status: 0`, the second after `N passed`.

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
- [ ] After installing, run `sudo blinux-console-speech enable`, then log out and back in once. Press Ctrl+Alt+F3: espeakup should speak the console. Press Ctrl+Alt+F1 or F2 to go back: Orca should speak again. (With nobody logged in, console speech is silent: it speaks through your session's sound. See [vm-tests-log.md](vm-tests-log.md#6-console-speech-didnt-work-in-three-ways).)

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

## 10. Set up ISO hosting on Cloudflare R2

**Goal:** a place for release ISOs, and GitHub able to upload to it.

**Decided:** the ISO goes to Cloudflare R2, and the GitHub release keeps the checksums, the signatures and a link. Your ISO is 3588 MiB, over GitHub's 2048 MiB limit for one file. R2's free tier has 10 GB of storage, and downloads are free, however many there are. `release.yml` uploads with `scripts/publish-iso.sh`, which keeps the two newest releases, about 7 GiB, inside the free 10 GB. Because the checksums and signatures stay on GitHub, a tampered ISO on R2 fails verification.

**You'll need:** a Cloudflare account (free). To turn R2 on, Cloudflare asks for a payment method; within the free tier nothing is charged.

**10a. Create the bucket,** in the Cloudflare dashboard:

1. **R2 Object Storage**, then **Create bucket**. Name it `blinux-iso`. Leave the location on automatic.
2. In the bucket's **Settings**, under **Public access**, turn on the **R2.dev subdomain**. Copy the address it shows, `https://pub-<id>.r2.dev`. Cloudflare rate-limits r2.dev addresses and suggests a custom domain for heavy use. If you own a domain on Cloudflare, you can connect one later (**Custom Domains**, in the same place) and change `R2_PUBLIC_URL` below; nothing else changes.
3. On the R2 overview page, copy your **Account ID**.

**10b. Create an API token** for GitHub: **R2 Object Storage**, **Manage API tokens**, **Create API token**. Give it **Object Read & Write**, and restrict it to the `blinux-iso` bucket. Copy the **Access Key ID** and **Secret Access Key**: the secret is only shown once.

**10c. Give them to the `release` environment** (made in step 6). Each `gh secret set` line asks you to paste the value, so it never lands in your shell history. These aren't logged.

```sh
REPO=OrghoN/Blinux
gh secret set R2_ACCOUNT_ID --env release --repo "$REPO"
gh secret set R2_ACCESS_KEY_ID --env release --repo "$REPO"
gh secret set R2_SECRET_ACCESS_KEY --env release --repo "$REPO"
gh variable set R2_BUCKET --env release --repo "$REPO" --body blinux-iso
gh variable set R2_PUBLIC_URL --env release --repo "$REPO" --body "https://pub-<id>.r2.dev"
logged 10-secrets.log gh secret list --env release --repo "$REPO"
logged 10-variables.log gh variable list --env release --repo "$REPO"
```

Replace `https://pub-<id>.r2.dev` with the address from 10a, without a `/` at the end.

**Pass if:** `10-secrets.log` lists the three `R2_` secrets, next to step 6's two, and `10-variables.log` lists `R2_BUCKET` and `R2_PUBLIC_URL`.

**10d. Try an upload** with a tiny stand-in ISO, so a mistake shows up now and not at the end of a release run. It needs the AWS command-line tool, which speaks R2's protocol. `read -rs` asks for each value without showing or saving it.

```sh
sudo pacman -S --needed aws-cli-v2
read -rs R2_ACCOUNT_ID; read -rs R2_ACCESS_KEY_ID; read -rs R2_SECRET_ACCESS_KEY
export R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET=blinux-iso R2_PUBLIC_URL="https://pub-<id>.r2.dev"
mkdir -p /tmp/r2-test && echo test > /tmp/r2-test/blinux-test.iso && touch /tmp/r2-test/blinux-test.iso.sig
KEEP=100 logged 10-upload-test.log scripts/publish-iso.sh upload-test /tmp/r2-test
AWS_ACCESS_KEY_ID=$R2_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$R2_SECRET_ACCESS_KEY AWS_DEFAULT_REGION=auto \
  aws s3 rm --recursive "s3://blinux-iso/releases/upload-test/" --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"
```

**Pass if:** `10-upload-test.log` ends with your `https://pub-....r2.dev/releases/upload-test/blinux-test.iso` address, then `# exit status: 0`. The last command deletes the test files.

**If it fails:** `is the bucket's public access on?` means the upload worked but the public address didn't serve it: check 10a step 2, and the address you gave. An `AccessDenied` or `InvalidAccessKeyId` means the token: check 10b. Tell Claude to read the log if it's anything else.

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

Tagging starts `release.yml`. It builds and signs everything, then waits for your approval in the `release` environment: approve it in the Actions tab on GitHub. Then it runs the full test suite against the ISO, uploads the ISO to R2, and creates a **draft** release with the checksums, the signatures and the ISO's link. Wait about 15 seconds after pushing the tag before watching.

```sh
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 12-push-tag.log git push origin v0.1.0
logged 12-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 12-releases.log gh release list
```

**Pass if:**

- `12-release-run.log` ends with `# exit status: 0`.
- `12-releases.log` shows `v0.1.0` as a draft.

Then download the ISO from the link in the draft release's notes, verify it as the notes say, and work through [the release checklist](../tests/manual/release-checklist.md) with the screen off. Only when every item passes, publish:

```sh
gh release edit v0.1.0 --draft=false
```

That makes the release public. It's the last step.

---

## Optional, any time: a bootstrap script in your dotfiles

If `OrghoN/.dotfiles` gets an executable `blinux-bootstrap` script at its top level, `blinux-dotfiles` runs it during install, instead of its own linking. Nothing changes in this repository.
