# Next steps

A runbook: do the steps in order, top to bottom. Each one says what to run, how to tell it worked, and what to do if it didn't. The same commands, without the explanations, are in [next-steps.sh](next-steps.sh), to copy one line at a time. Don't run that file as a whole.

Updated 2026-12-08. Steps 1 to 3 passed on 6 December, and you installed that ISO on a test machine: the install worked and Orca spoke. Since then, Blinux has changed in three ways that need a new build, and so a new pass through steps 1 to 4:

- **GNOME Tour no longer opens at the first login.** It can't be used with Orca. Why it opened, and the fix: [gnome-tour-failure.md](gnome-tour-failure.md) and [gnome-tour-fixes-log.md](gnome-tour-fixes-log.md).
- **The installer can dual boot, and give home a partition of its own.** It installs next to another system in free space, or in place of one partition, and home can go on a new partition or on one that already exists, keeping its files. The README's "Dual boot and a separate home" explains it.
- **Orca is in sleep mode in Emacs,** including `emacsclient` windows, so it doesn't talk over Emacspeak. Ctrl+Alt+Shift+Q turns it on there for a while.

All of it is pushed. Unit tests and lint pass, and the installer's QEMU cases, the two new ones included, passed against the 6 December ISO with the new installer copied over its old one. What no test has done yet is build the packages and the ISO with these changes, which needs sudo: that's steps 1 and 2. Step 3 then runs every QEMU test on the result, including the accessibility test, which now also checks for the tour and Orca's sleep mode.

Your logs from 6 December are in `logs/2026-12-06-hardware/`, and older ones in `logs/2026-12-05/` and `logs/2026-12-05-keyring/`, so the new ones don't overwrite them.

## Before you start

**Where:** a terminal at the top of the repository, on your Arch machine.

**Once in every new terminal**, load the `logged` helper:

```sh
source scripts/logged.sh
```

`logged NAME command` runs the command as usual and also saves everything it prints, errors included, to `logs/NAME`. The log's first line has the time and the commit. Its last line is `# exit status: N`, where 0 means success. No last line means the command was interrupted. Rerunning a step overwrites its log.

**Log numbers:** logs `01-` to `19-` are yours. Claude's runs are `20-` onwards, up to `83-` so far; don't reuse those numbers.

**One step at a time.** Wait for each step to end, with its `# exit status:` line, before starting the next, even when the next one looks unrelated. The QEMU tests refuse a second run at once, but the rule holds for everything.

**When a step fails:** stop there, and tell Claude "step N failed, read `logs/<the log>`". Don't run later steps first, because most depend on the ones before.

**Long steps:** steps 2 and 3 can take a long time. If you might close the terminal, work inside `tmux` (`sudo pacman -S tmux`, then `tmux`, then `source scripts/logged.sh` again).

**Commands that handle secrets** (step 6) are deliberately not logged.

## Progress

Tick these off as you go.

- [x] Done: CI, fast checks, the signing key, GitHub's environments and secrets, `SigLevel = Required` (your run, and [what was checked](hardware-iso-failure.md#the-signing-key))
- [x] Done, 6 December: steps 1 to 3 on commit `0f71a9d`: packages signed with the main key and tested, the ISO built, all 34 QEMU tests and 4 accessibility tests passed
- [x] Done, 8 December: step 4's first install on a test machine. It installed and Orca spoke, but GNOME Tour opened and couldn't be used (now fixed)
- [ ] 1. Rebuild the packages, sign them, and test them
- [ ] 2. Build the ISO
- [ ] 3. QEMU tests, on the new ISO
- [ ] 4. Real hardware, again
- [ ] 5. DECtalk for AsTeR
- [ ] 6. Set up ISO hosting on Cloudflare R2
- [ ] 7. Protect `main`
- [ ] 8. Tag and release v0.1.0

---

## 1. Rebuild the packages, sign them, and test them

**Goal:** rebuild the packages that changed, sign them with your main key, `C5B7…`, and check that the repository resolves, installs, and that pacman accepts its signatures.

Two packages changed: `blinux-tools` (the installer) and `blinux-config` (the tour, Orca's sleep mode). The rest are up to date and get skipped, so the build takes a few minutes. It needs your sudo password for the build and the tests, and your key's passphrase for the signing. The smoke tests take longer: each one installs a small Arch system.

```sh
logged 01-repo.log sudo scripts/build-repo.sh
sudo chown -R "$USER" repo/x86_64
export GPG_TTY=$(tty)
GPGKEY=$(cut -d: -f1 keys/blinux-trusted) logged 01-sign.log scripts/sign-repo.sh
logged 01-repo-files.log ls repo/x86_64
logged 01-packages-tests.log make packages-tests
```

The `chown` gives the repository back to you, since the build wrote it as root and the signing runs as you. `GPG_TTY` lets gpg ask for the passphrase in this terminal.

**Pass if:**

- `01-repo.log` shows `Building blinux-tools` and `Building blinux-config`, says `is up to date` for the others, and ends with `Repository ready` and `# exit status: 0`. The `libfakeroot internal error: payload not recognized!` lines are harmless.
- `01-sign.log` shows `Packages: signed 2, kept 17 already signed` (the two new packages), then `Signed .../repo/x86_64 with C5B752656457DCABB5645E14FF32AE999CDAA004`, then `# exit status: 0`.
- `01-repo-files.log` lists a `.sig` next to every package, and `blinux.db.sig`. There is one `blinux-tools` and one `blinux-config` package, the new ones.
- `01-packages-tests.log` shows `resolution matrix: 48/48 combinations resolve`, then `ok:` for each smoke test and `smoke tests passed`, then `# exit status: 0`. `blinux-config`'s smoke test now also checks that Orca's first-login script is installed.

**If `01-sign.log` says:**

- `isn't writable`: run the `chown` line again.
- `no secret key`, or `without its secret part`: run `gpg --list-secret-keys --with-subkey-fingerprints` and tell Claude what it shows.
- `warning: ... expires on`: the key has under 30 days left. See [the last section](#later-extend-the-keys-before-they-expire).

**If `01-packages-tests.log` says** `key ... is unknown` or `invalid or corrupted database (PGP signature)`: something in the repository is signed by a key that `keys/blinux.asc` doesn't hold, or a signature doesn't match its file. Tell Claude to read the log.

**Each time you rebuild the packages later,** run the `chown` and sign lines again. Packages already signed by the main key are kept; the rest, and the databases, get signed.

---

## 2. Build the ISO

**Goal:** a new `out/blinux-<date>-x86_64.iso` with the new installer and `blinux-config` on it.

It needs about 15 GiB free. A build on the same day as the last one replaces it.

```sh
logged 02-disk.log df -h . /var/cache/pacman/pkg
logged 02-iso.log make iso
logged 02-iso-size.log ls -l --block-size=M out/
```

**Pass if:**

- `02-iso.log` shows `Offline cache:` with a size, then `Running mkarchiso`, and near its end `Built .../out/blinux-....iso (N MiB)`, then `# exit status: 0`.
- `02-iso-size.log` lists the new ISO, dated today, with `sha256sums` and `b2sums`.

**If the download fails:** the build tries the offline cache download three times. `Downloading failed (try 1 of 3)` means a mirror dropped out and it's trying again; that's fine if it then goes on. If all three fail, it says `failed 3 times`. That's the network: wait a while and run `make iso` again. For anything else, the cause is just above the end of `02-iso.log`. Tell Claude to read it.

---

## 3. QEMU tests, on the new ISO

**Goal:** run every QEMU test against the ISO from step 2.

**`BLINUX_TEST_REPO=repo/x86_64`** serves your signed local repository to the virtual machines as `[blinux]`. Every run below sets it. The stable `repo` release on GitHub, which installed systems normally use, only exists after the first release (step 8), so without it, any case that installs from `[blinux]` fails with a 404.

First the single case CI runs, about 10 minutes:

```sh
BLINUX_TEST_REPO=repo/x86_64 logged 03-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
```

**Pass if:** it ends with `26 passed`, no `failed` or `error`, then `# exit status: 0`.

Only once that passes, all the cases, on both UEFI and BIOS, then the accessibility tests. The first took 69 minutes last time, and the two new cases add about 15. It's several hours if `nvidia-cuda` has to download CUDA again.

```sh
BLINUX_TEST_REPO=repo/x86_64 logged 03-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 03-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"
logged 03-artifacts.log ls -lR tests/integration/artifacts/
```

**Pass if:** `03-test-iso.log` ends with `36 passed`, and `03-test-a11y.log` with `4 passed`. Neither has `failed` or `error`, and both end with `# exit status: 0`. `make test-a11y` reuses the disk from the `minimal` install, so it has to come after `make test-iso`.

What's new in these runs:

- `test_first_boot[dualboot]` starts from a disk laid out like a Windows computer, with 60 GiB free, and installs next to it with encryption and a separate home. It checks that Windows' partitions and files are untouched, that Blinux shares its EFI partition, and that home is unlocked once, by the root's passphrase.
- `test_first_boot[home-existing]` replaces an old Linux partition and keeps an encrypted home partition from it, files and all. It types the home's passphrase at boot, as you would.
- `test_screen_reader_setting`, in the accessibility tests, now also checks that GNOME Tour didn't open, and that the user's Orca has Emacs in sleep mode.

**What a failure means:**

- `test_default_boot_speaks`: the live medium was silent, or the speech-to-text didn't hear `install`, `welcome` or `linux`. `tests/integration/artifacts/live-default-uefi.txt` holds what it heard.
- `test_first_boot[CASE]` with `ERROR at setup`: the install failed, or the installed system never reached its login prompt. The error shows the installer's output and the last 60 lines of its log. `CASE-install-serial.log` holds the whole install session, and `CASE-boot-serial.log` the first boot: a boot that stops at an unexpected passphrase prompt shows it there.
- `test_first_boot[CASE]` with `FAILED`: the install finished, but the installed system failed a check. Its serial log is `CASE-boot-serial.log`, and the recording `CASE-boot.wav`.
- `test_screen_reader_setting` with `'emacs'` in the message: Orca's first-login script didn't run, or ran before the session's settings were ready.
- `another QEMU test run is using tests/integration/artifacts`: a test run is still going. Let it finish.

**If a test fails:** tell Claude which, and to read the log. Each run overwrites the artifacts, so do this before running anything else.

---

## 4. Real hardware, again

**Goal:** check by ear what no automated test can, on the new ISO. Last time's install worked; this time also listen for the three changes, and try the new install choices.

**Which `[blinux]` to install from.** Installed systems use the stable `repo` release, which only exists after step 8. Until then, install from `repo-testing`, which CI builds on every push and signs with your testing subkey, which `blinux-keyring` trusts. 4b shows how. The installed system keeps `repo-testing` in `/etc/pacman.d/blinux.conf`. That's fine for a test machine. Change it to `repo` after the first release.

**4a. Write the new ISO to the USB stick.** First find the stick's device name:

```sh
logged 04-lsblk.log lsblk -o NAME,SIZE,MODEL,TRAN
```

Find the stick in `04-lsblk.log` by its size and model, with `usb` under TRAN. Everything on that device is erased: be sure it's the stick.

The only part of the command to change is `of=/dev/sdX`: replace `sdX` with the stick's whole-disk name from `04-lsblk.log`, such as `sdb`. Use the disk (`sdb`), not one of its partitions (`sdb1`). The `if=` part picks the newest ISO in `out/` by itself. The first line below is the generic form; the second is the same command for this PC, whose `04-lsblk.log` on 8 December showed the stick as `sda` (SanDisk 3.2Gen1, 57.3G, `usb`). Check `04-lsblk.log` again before copying it: device names can change when sticks are plugged in or removed.

```sh
sudo dd if="$(ls -t out/blinux-*.iso | head -n 1)" of=/dev/sdX bs=4M status=progress oflag=sync
sudo dd if="$(ls -t out/blinux-*.iso | head -n 1)" of=/dev/sda bs=4M status=progress oflag=sync
```

**4b. Reinstall the test machine from the stick.** When the live system has started, type this at its root prompt, on the test machine, instead of plain `blinux-install`. `blinux-install` exists only on the live system, not on the machine that builds the ISO.

```sh
BLINUX_SERVER=https://github.com/OrghoN/Blinux/releases/download/repo-testing blinux-install
```

This time, answer the new questions like this, to try them: for where to install, choose the whole disk, as before; for home folders, choose **a new partition of their own**, and accept the suggested size. The machine's disk is erased again, as last time.

Listen for these:

- [ ] The live system speaks from boot.
- [ ] The installer reads out the new questions, where to install and where to keep home folders, clearly, and the summary says "Give home folders a new partition of their own".
- [ ] The install finishes and says so.
- [ ] Orca speaks at the GDM login screen, then keeps speaking after you log in. There should be no gap, and the sound card shouldn't go missing.
- [ ] **GNOME Tour doesn't open** after the first login: the desktop gets the focus, and Orca reads it.
- [ ] Orca uses the rate and voice from `clients/00-blinux.conf`.
- [ ] **Orca is quiet in Emacs.** Open Emacs in its own window (from the app search, or `emacsclient -c` with a server running): only Emacspeak speaks, and Orca doesn't read over it. Press Ctrl+Alt+Shift+Q in Emacs: Orca says sleep mode is off and reads Emacs too. Press it again to go back. Switch to another window with Alt+Tab: Orca speaks there as usual.
- [ ] After installing, run `sudo blinux-console-speech enable`, then press Ctrl+Alt+F3: espeakup should read the login prompt. Press Ctrl+Alt+F2 to go back to the desktop: Orca should speak again. (Ctrl+Alt+F1 is not the desktop. It opens a new login screen, and the desktop stays silent in the background until you come back to it.) Then log out of the desktop and press Ctrl+Alt+F3 again: espeakup should still speak, with nobody logged in. Reboot, and before logging in, try Ctrl+Alt+F3 once more.
- [ ] `sudo pacman -Syu` works, which shows the installed system trusts `[blinux]`'s signatures.

**4c. Log the services.** Do this on that machine. Clone this repository there, or copy `scripts/logged.sh` into an empty folder, and run from that folder:

```sh
source scripts/logged.sh
logged 04-console-speech-enable.log sudo blinux-console-speech enable
logged 04-console-speech-status.log blinux-console-speech status
logged 04-pactl.log pactl info
logged 04-services.log systemctl --user status pulseaudio speech-dispatcher --no-pager
logged 04-keyring.log pacman-key --list-keys C5B752656457DCABB5645E14FF32AE999CDAA004
logged 04-pacman-sync.log sudo pacman -Sy
logged 04-disks.log lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,MOUNTPOINTS
logged 04-orca-sleep.log dconf read /org/gnome/orca/default/sleep-mode/apps
```

Write what you heard, item by item from the list above, in `logs/04-notes.txt` on that machine. Then copy its `logs/` folder back into this repository's `logs/`.

**Pass if:** every item in 4b worked, `04-services.log` shows both services `active (running)`, `04-keyring.log` shows the Blinux key, with `full` on its `uid` line, `04-pacman-sync.log` ends with `# exit status: 0`, `04-disks.log` shows a `blinux-home` partition mounted at `/home`, and `04-orca-sleep.log` shows `['emacs']`.

**4d. Optional: dual boot next to Windows.** Only on a computer with Windows that you're prepared to lose, or have backed up: the installer never erases Windows, but this is the first time it runs on real hardware next to it. In Windows, first turn off Fast Startup, write down the BitLocker recovery key if BitLocker is on, and shrink the C: drive in Disk Management to leave at least 40 GB free. Then boot the stick in UEFI mode, start the installer as in 4b, and choose **next to another system, in free space**.

- [ ] The installer reads out the free space and the Windows partitions that stay.
- [ ] Blinux starts by default after the boot menu, and speaks.
- [ ] In Blinux, `systemctl reboot --boot-loader-entry=auto-windows` restarts into Windows, and Windows starts normally, with its files.
- [ ] Turning the computer on again starts Blinux.

Write what happened in `logs/04-dualboot-notes.txt`, with the output of `logged 04-dualboot-disks.log lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,MOUNTPOINTS` from Blinux.

---

## 5. DECtalk for AsTeR

**Goal:** build the DECtalk voice once, on your own installed Blinux system, and try AsTeR.

`blinux-aster-setup` explains DECtalk's licence and asks before it does anything. This recipe has never been run, so expect to report problems. It installs from `[blinux]`, so do it on the machine from step 4, which uses `repo-testing`.

```sh
logged 05-install-aster.log sudo pacman -S blinux-aster
logged 05-aster-setup.log blinux-aster-setup
```

Then open Emacs and run `M-x load-library RET aster RET`, then `M-x aster`. Write what happened in `logs/05-notes.txt`.

**Pass if:** both logs end with `# exit status: 0`, and AsTeR reads math aloud in the DECtalk voice.

---

## 6. Set up ISO hosting on Cloudflare R2

**Goal:** a place for release ISOs, and GitHub able to upload to it.

**Decided:** the ISO goes to Cloudflare R2, and the GitHub release keeps the checksums, the signatures and a link. Your ISO is 3588 MiB, over GitHub's 2048 MiB limit for one file. R2's free tier has 10 GB of storage, and downloads are free, however many there are. `release.yml` uploads with `scripts/publish-iso.sh`, which keeps the two newest releases, about 7 GiB, inside the free 10 GB. Because the checksums and signatures stay on GitHub, a tampered ISO on R2 fails verification.

**You'll need:** a Cloudflare account (free). To turn R2 on, Cloudflare asks for a payment method; within the free tier nothing is charged.

**6a. Create the bucket,** in the Cloudflare dashboard:

1. **R2 Object Storage**, then **Create bucket**. Name it `blinux-iso`. Leave the location on automatic.
2. In the bucket's **Settings**, under **Public access**, turn on the **R2.dev subdomain**. Copy the address it shows, `https://pub-<id>.r2.dev`. Cloudflare rate-limits r2.dev addresses and suggests a custom domain for heavy use. If you own a domain on Cloudflare, you can connect one later (**Custom Domains**, in the same place) and change `R2_PUBLIC_URL` below; nothing else changes.
3. On the R2 overview page, copy your **Account ID**.

**6b. Create an API token** for GitHub: **R2 Object Storage**, **Manage API tokens**, **Create API token**. Give it **Object Read & Write**, and restrict it to the `blinux-iso` bucket. Copy the **Access Key ID** and **Secret Access Key**: the secret is only shown once.

**6c. Give them to the `release` environment.** Each `gh secret set` line asks you to paste the value, so it never lands in your shell history. These aren't logged.

```sh
REPO=OrghoN/Blinux
gh secret set R2_ACCOUNT_ID --env release --repo "$REPO"
gh secret set R2_ACCESS_KEY_ID --env release --repo "$REPO"
gh secret set R2_SECRET_ACCESS_KEY --env release --repo "$REPO"
gh variable set R2_BUCKET --env release --repo "$REPO" --body blinux-iso
gh variable set R2_PUBLIC_URL --env release --repo "$REPO" --body "https://pub-<id>.r2.dev"
logged 06-secrets.log gh secret list --env release --repo "$REPO"
logged 06-variables.log gh variable list --env release --repo "$REPO"
```

Replace `https://pub-<id>.r2.dev` with the address from 6a, without a `/` at the end.

**Pass if:** `06-secrets.log` lists the three `R2_` secrets, next to `BLINUX_GPG_KEY` and `BLINUX_GPG_PASSPHRASE`, and `06-variables.log` lists `R2_BUCKET` and `R2_PUBLIC_URL`.

**6d. Try an upload** with a tiny stand-in ISO, so a mistake shows up now and not at the end of a release run. It needs the AWS command-line tool, which speaks R2's protocol. `read -rs` asks for each value without showing or saving it.

```sh
sudo pacman -S --needed aws-cli-v2
read -rs R2_ACCOUNT_ID; read -rs R2_ACCESS_KEY_ID; read -rs R2_SECRET_ACCESS_KEY
export R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET=blinux-iso R2_PUBLIC_URL="https://pub-<id>.r2.dev"
mkdir -p /tmp/r2-test && echo test > /tmp/r2-test/blinux-test.iso && touch /tmp/r2-test/blinux-test.iso.sig
KEEP=100 logged 06-upload-test.log scripts/publish-iso.sh upload-test /tmp/r2-test
AWS_ACCESS_KEY_ID=$R2_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$R2_SECRET_ACCESS_KEY AWS_DEFAULT_REGION=auto \
  aws s3 rm --recursive "s3://blinux-iso/releases/upload-test/" --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"
```

**Pass if:** `06-upload-test.log` ends with your `https://pub-....r2.dev/releases/upload-test/blinux-test.iso` address, then `# exit status: 0`. The last command deletes the test files.

**If it fails:** `is the bucket's public access on?` means the upload worked but the public address didn't serve it: check 6a step 2, and the address you gave. An `AccessDenied` or `InvalidAccessKeyId` means the token: check 6b. Tell Claude to read the log if it's anything else.

---

## 7. Protect `main`

**Goal:** from now on, nothing merges into `main` unless CI passes.

**Only do this** once CI's `packages`, `iso` and `integration-smoke` jobs have each passed at least once. They all passed on `7c996bf` (run 47613755485, see [keyring-fixes-log.md](keyring-fixes-log.md#ci-after-the-push)), but check a fresh `gh run list` in case a later push broke something. A required check that can't pass blocks every merge, yours included. After this, change `main` through pull requests.

```sh
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 07-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts
```

**Pass if:** `07-protection.log` lists `lint`, `unit`, `packages`, `iso` and `integration-smoke`.

---

## 8. Tag and release v0.1.0

**Goal:** build, sign, test and publish the first release.

**Only do this when** steps 1 to 7 are done.

Tagging starts `release.yml`. It builds every package, tests them, then signs them with the release key, and builds the ISO from them. It asks for your approval in the `release` environment first: approve it in the Actions tab on GitHub. Then it runs the full test suite against the ISO, publishes the packages as the stable `repo` release, uploads the ISO to R2, and creates a **draft** release with the checksums, the signatures and the ISO's link. Wait about 15 seconds after pushing the tag before watching.

```sh
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 08-push-tag.log git push origin v0.1.0
logged 08-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 08-releases.log gh release list
```

**Pass if:**

- `08-release-run.log` ends with `# exit status: 0`.
- `08-releases.log` shows `v0.1.0` as a draft, and `repo` as a pre-release.

Then download the ISO from the link in the draft release's notes, and verify it as the notes say. `gpg --verify` should say `using EDDSA key C5B752656457DCABB5645E14FF32AE999CDAA004`, the main key. If it names `451C…`, the testing subkey, don't publish: tell Claude. Then work through [the release checklist](../tests/manual/release-checklist.md) with the screen off. Only when every item passes, publish:

```sh
gh release edit v0.1.0 --draft=false
```

That makes the release public. It's the last step. Machines from step 4 can then switch to the stable repository: in `/etc/pacman.d/blinux.conf`, change `repo-testing` to `repo`.

---

## Optional, any time: a bootstrap script in your dotfiles

If `OrghoN/.dotfiles` gets an executable `blinux-bootstrap` script at its top level, `blinux-dotfiles` runs it during install, instead of its own linking. Nothing changes in this repository.

## Later: extend the keys before they expire

pacman rejects signatures by an expired key, so extend each key before its date, not after. `sign-repo.sh` warns when its key has under 30 days left.

- The testing subkey, `451C…`, signs `[blinux-testing]` and expires on **2027-12-05**.
- The main key, `C5B7…`, signs releases and expires on **2029-12-04**. Extend it the same way, with `gpg --quick-set-expire "$FPR" 3y`, without the subkey's fingerprint.

For the subkey: extend it, export the public key again, and push. CI then builds a new `blinux-keyring`.

```sh
FPR=$(cut -d: -f1 keys/blinux-trusted)
gpg --quick-set-expire "$FPR" 1y 451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0
gpg --armor --export "$FPR" > keys/blinux.asc
```
