# Next steps

A runbook: do the steps in order, top to bottom. Each one says what to run, how to tell it worked, and what to do if it didn't. The same commands, without the explanations, are in [next-steps.sh](next-steps.sh), to copy one line at a time. Don't run that file as a whole.

Updated 2026-12-14. Steps 1 to 3 passed on 8 December on commit `2de3d9d`, and you have since tested that ISO by hand on real hardware. Not everything is perfect, but you're ready for a first release.

**Where you are:** `cf` is signed in (step 6b, done on 14 December). R2 isn't turned on yet, so **start at step 6a**, in the dashboard, then 6c.

**[Your steps to the first release](#your-steps-to-the-first-release)** are steps 6 to 10: the Cloudflare bucket, its keys in GitHub, a test upload, a green CI, then the tag and the release. Each needs you: a browser sign-in, a payment card, a secret, sudo or an approval. Claude did what it could without those, and the section says what that was, including a fix for the nightly run, which had failed every night since 9 December.

Steps 1 to 5 stay below for the next time packages change. Older logs are in the dated folders under `logs/`.

## Before you start

**Where:** a terminal at the top of the repository, on your Arch machine.

**Once in every new terminal**, load the `logged` helper:

```sh
source scripts/logged.sh
```

`logged NAME command` runs the command as usual and also saves everything it prints, errors included, to `logs/NAME`. The log's first line has the time and the commit. Its last line is `# exit status: N`, where 0 means success. No last line means the command was interrupted. Rerunning a step overwrites its log.

**Log numbers:** logs `01-` to `19-` are yours. Claude's runs are `20-` onwards, up to `92-` so far; don't reuse those numbers.

**One step at a time.** Wait for each step to end, with its `# exit status:` line, before starting the next, even when the next one looks unrelated. The QEMU tests refuse a second run at once, but the rule holds for everything.

**When a step fails:** stop there, and tell Claude "step N failed, read `logs/<the log>`". Don't run later steps first, because most depend on the ones before.

**Long steps:** steps 2 and 3 can take a long time. If you might close the terminal, work inside `tmux` (`sudo pacman -S tmux`, then `tmux`, then `source scripts/logged.sh` again).

**Commands that handle secrets** (steps 7 and 8) are deliberately not logged.

## Progress

Tick these off as you go.

- [x] Done: CI, fast checks, the signing key, GitHub's environments and secrets, `SigLevel = Required` (your run, and [what was checked](hardware-iso-failure.md#the-signing-key))
- [x] Done, 6 December: steps 1 to 3 on commit `0f71a9d`, and a first install on a test machine
- [x] Done, 8 December: steps 1 to 3 on commit `2de3d9d` (the package smoke tests were cut short; `release.yml` runs them again)
- [x] Done: step 4, your hand testing on real hardware
- [ ] 5. DECtalk for AsTeR (not needed for v0.1.0)
- [ ] 6. Create the R2 bucket
  - [ ] 6a. Turn R2 on in the dashboard ← **next**
  - [x] 6b. Sign `cf` in (14 December)
  - [ ] 6c. Create the bucket and make it public
- [ ] 7. Give GitHub its R2 credentials
- [ ] 8. Try an upload
- [ ] 9. Check nightly, then protect `main`
- [ ] 10. Tag and release v0.1.0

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

**`BLINUX_TEST_REPO=repo/x86_64`** serves your signed local repository to the virtual machines as `[blinux]`. Every run below sets it. The stable `repo` release on GitHub, which installed systems normally use, only exists after the first release (step 10), so without it, any case that installs from `[blinux]` fails with a 404.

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

**Which `[blinux]` to install from.** Installed systems use the stable `repo` release, which only exists after step 10. Until then, install from `repo-testing`, which CI builds on every push and signs with your testing subkey, which `blinux-keyring` trusts. 4b shows how. The installed system keeps `repo-testing` in `/etc/pacman.d/blinux.conf`. That's fine for a test machine. Change it to `repo` after the first release.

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

## Your steps to the first release

Everything here needs you: a browser sign-in, a payment card, a secret, sudo, or a decision only you can make, such as approving a release. Claude did the rest (see "What Claude did on 14 December" below). Do the steps in order. Each step's commands go into one terminal at the top of the repository, after `source scripts/logged.sh`. Copy them one line at a time.

Commands that handle secrets are deliberately not logged. Where a value is secret, the command asks for it, so it never lands in your shell history.

### What Claude did on 14 December

- **Checked the Cloudflare setup that was already there.** `scripts/publish-iso.sh` and `release.yml` upload the signed ISO to R2, check the public copy's size, keep the two newest releases, and create a draft GitHub release with the checksums, the signatures and the ISO's link. None of it has talked to a real bucket yet: step 8 is the first time.
- **`publish-iso.sh` now asks the AWS command-line tool to send checksum headers only when an upload needs them.** Newer versions add them to every upload, and Cloudflare's R2 docs ask S3 tools not to. Its 5 unit tests pass (`logs/86-unit-publish-iso.log`).
- **Fixed the nightly run, which had failed every night since 9 December.** Its `all-stacks` and `nvidia-cuda` installs fetched `blinux.db` from the stable `repo` release, which doesn't exist until you release, so they got a 404. Nightly now signs its packages with the testing subkey and serves them to the VMs, as `release.yml` already does. This matters after the release too: otherwise nightly would test the stable packages instead of the ones it just built. The fix runs at the next nightly, or step 9 starts one now.
- **Couldn't create the bucket.** `cf`, the Cloudflare command-line tool, wasn't signed in on this machine, and signing in needs your browser.
- **Later that day, after you signed `cf` in:** made Firefox your default browser (it was GNOME Web), so `cf auth login` opens its link there. `cf auth whoami` shows a valid token and one account. Listing buckets fails with `[10042] Please enable R2 through the Cloudflare Dashboard` (`logs/90-r2-buckets-list.log`), so R2 isn't turned on yet: that's step 6a, and it needs your card.

**Not blocking the release:** step 5, DECtalk for AsTeR, can wait for v0.1.1. Your `01-packages-tests.log` from 8 December stopped partway through the smoke tests, but `release.yml` runs every package test again before it signs anything, so a failure there stops the release.

---

## 6. Create the R2 bucket

**Goal:** a public Cloudflare R2 bucket, `blinux-iso`, for the release ISOs.

**6a. Turn R2 on (dashboard, once). Not done yet: this is next.** Sign in at <https://dash.cloudflare.com>, open **R2 Object Storage**, and subscribe to R2. It asks for a payment card even on the free plan, so Claude can't do this part. Up to 10 GB of storage, nothing is charged, and downloads are always free.

**6b. Sign `cf` in. Done on 14 December;** redo it only if a `cf` command later says you aren't signed in, because the sign-in expires after a few hours. It opens Firefox. Click Allow, and keep the command in the foreground until it prints `Successfully logged in`: your first try was backgrounded and timed out. If the browser can't reach it, drop `--no-device` to get a link and a code to enter in any browser instead.

```sh
cf auth login --no-device
logged 06-whoami.log cf auth whoami
```

**6c. Create the bucket and make it public.** The first line finds your account ID. If you have more than one Cloudflare account, it picks the first: check that the name it prints is yours.

```sh
cf accounts list | jq -r '(if type == "array" then . else .result end)[] | "\(.id)  \(.name)"'
export CLOUDFLARE_ACCOUNT_ID=$(cf accounts list | jq -r '(if type == "array" then . else .result end)[0].id')
logged 06-bucket.log cf r2 buckets create --name blinux-iso
logged 06-public.log cf r2 buckets domains managed replace blinux-iso --enabled --force
R2_PUBLIC_URL="https://$(cf r2 buckets domains managed get blinux-iso | jq -r '.domain // .result.domain')"
echo "$R2_PUBLIC_URL"
```

**Pass if:** the last line prints an address like `https://pub-0123abcd.r2.dev`, with no `null` in it, and `06-public.log` shows `"enabled": true`.

**If it fails:**

- **An error mentioning a subscription or R2 not being enabled** (`[10042] Please enable R2 through the Cloudflare Dashboard`): do 6a. It can take a minute after subscribing to start working.
- **An error about signing in or an expired token:** redo 6b.
- **`null` in the address:** run `cf r2 buckets domains managed get blinux-iso` and copy the `domain` it shows into `R2_PUBLIC_URL="https://<domain>"` by hand.
- **The bucket already exists:** fine, carry on.

Cloudflare rate-limits `r2.dev` addresses and recommends a custom domain for heavy use. That's fine for a first release. If you later put a domain on Cloudflare, connect it to the bucket under **Custom Domains** and change `R2_PUBLIC_URL` in step 7c. Nothing else changes.

---

## 7. Give GitHub its R2 credentials

**Goal:** the `release` environment can upload to the bucket, and only to it.

**7a. Create an R2 API token** (dashboard; it's a credential, so Claude doesn't make it). In **R2 Object Storage**, open **Manage API tokens**, then **Create Account API token**. Choose:

- **Permissions:** Object Read & Write.
- **Specify bucket(s):** apply to specific buckets only: `blinux-iso`.
- **TTL:** forever, or a date you'll remember to renew. An expired token makes a release fail at its last step.

Keep the page open: it shows the **Access Key ID** and the **Secret Access Key** only once.

**7b. Store the two keys** in the `release` environment. Each line asks you to paste one: the Access Key ID first, then the Secret Access Key.

```sh
REPO=OrghoN/Blinux
gh secret set R2_ACCESS_KEY_ID --env release --repo "$REPO"
gh secret set R2_SECRET_ACCESS_KEY --env release --repo "$REPO"
```

**7c. Store the account ID, the bucket and the address.** In the same terminal as 6c, which set `CLOUDFLARE_ACCOUNT_ID` and `R2_PUBLIC_URL`:

```sh
gh secret set R2_ACCOUNT_ID --env release --repo "$REPO" --body "$CLOUDFLARE_ACCOUNT_ID"
gh variable set R2_BUCKET --env release --repo "$REPO" --body blinux-iso
gh variable set R2_PUBLIC_URL --env release --repo "$REPO" --body "$R2_PUBLIC_URL"
logged 07-secrets.log gh secret list --env release --repo "$REPO"
logged 07-variables.log gh variable list --env release --repo "$REPO"
```

**Pass if:** `07-secrets.log` lists `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY`, next to `BLINUX_GPG_KEY` and `BLINUX_GPG_PASSPHRASE`. `07-variables.log` lists `R2_BUCKET` and `R2_PUBLIC_URL`, and the address has no `/` at the end.

---

## 8. Try an upload

**Goal:** catch a wrong key or a private bucket now, not at the end of a release run of about two hours.

It needs the AWS command-line tool, which speaks R2's protocol (sudo). Then `read -rs` asks for each value without showing or saving it: paste the Access Key ID, press Enter, then the Secret Access Key, then Enter. The rest uses the values from steps 6 and 7.

```sh
sudo pacman -S --needed aws-cli-v2
read -rs R2_ACCESS_KEY_ID; read -rs R2_SECRET_ACCESS_KEY
export R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ACCOUNT_ID="$CLOUDFLARE_ACCOUNT_ID" R2_BUCKET=blinux-iso R2_PUBLIC_URL
mkdir -p /tmp/r2-test && echo test > /tmp/r2-test/blinux-test.iso && touch /tmp/r2-test/blinux-test.iso.sig
KEEP=100 logged 08-upload-test.log scripts/publish-iso.sh upload-test /tmp/r2-test
AWS_ACCESS_KEY_ID=$R2_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$R2_SECRET_ACCESS_KEY AWS_DEFAULT_REGION=auto \
  aws s3 rm --recursive "s3://blinux-iso/releases/upload-test/" --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"
unset R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY
```

**Pass if:** `08-upload-test.log` ends with your `https://pub-….r2.dev/releases/upload-test/blinux-test.iso` address, then `# exit status: 0`. The `aws s3 rm` line deletes the test files, and `unset` forgets the keys.

**If it fails:**

- **`is the bucket's public access on?`:** the upload worked, but the public address didn't serve the file. Check 6c, and the address in `R2_PUBLIC_URL`.
- **`AccessDenied` or `InvalidAccessKeyId`:** the token. Check 7a, and that you pasted the keys in the right order. If a key was wrong, also set it again with 7b.
- **Anything else:** tell Claude "step 8 failed, read `logs/08-upload-test.log`".

---

## 9. Check nightly, then protect `main`

**Goal:** CI is green on the commit you'll tag, and from now on nothing merges into `main` unless CI passes.

**9a. Run nightly now, with Claude's fix**, instead of waiting for tonight. It takes about an hour. Wait about 15 seconds after the first line before the second.

```sh
gh workflow run nightly.yml
logged 09-nightly.log gh run watch "$(gh run list --workflow nightly.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 09-ci.log gh run list --branch main --limit 6
```

**Pass if:** `09-nightly.log` ends with `# exit status: 0`, and in `09-ci.log` the newest `ci` run says `success`. If nightly fails, tell Claude "step 9 failed, read `logs/09-nightly.log`". You could still release, since `release.yml` serves its own packages to the tests, but it's better to know why first.

**9b. Protect `main`.** A required check that can't pass blocks every merge, yours included, so only do this once 9a passes. After this, change `main` through pull requests.

```sh
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 09-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts
```

**Pass if:** `09-protection.log` lists `lint`, `unit`, `packages`, `iso` and `integration-smoke`.

---

## 10. Tag and release v0.1.0

**Goal:** build, sign, test and publish the first release.

**10a. Tag and push.** Tagging starts `release.yml`. It builds and tests every package, signs them with your main key, builds and signs the ISO, runs the full QEMU and accessibility suite on that ISO, then publishes the packages as the stable `repo` release, uploads the ISO to R2 and creates a **draft** GitHub release. It takes about two hours.

```sh
git pull --ff-only
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 10-push-tag.log git push origin v0.1.0
```

**10b. Approve it, three times.** The `packages`, `iso` and `publish` jobs each wait for your approval, because they can use the release key or the R2 keys. GitHub emails you each time, or approve on the run's page in the Actions tab. To approve from the terminal instead, run the first two lines once, then the last line each time a job is waiting. The fourth line shows whether one is waiting; empty output means none is.

```sh
RUN=$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')
ENV_ID=$(gh api repos/OrghoN/Blinux/environments/release --jq .id)
gh api "repos/OrghoN/Blinux/actions/runs/$RUN/pending_deployments" --jq '.[].environment.name'
gh api -X POST "repos/OrghoN/Blinux/actions/runs/$RUN/pending_deployments" -F "environment_ids[]=$ENV_ID" -f state=approved -f comment="v0.1.0"
```

**10c. Watch it to the end,** in a second terminal, or after the last approval:

```sh
source scripts/logged.sh
logged 10-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 10-releases.log gh release list
```

**Pass if:**

- `10-release-run.log` ends with `# exit status: 0`.
- `10-releases.log` shows `v0.1.0` as a draft, and `repo` as a pre-release.

**If it fails:** tell Claude "step 10 failed, read `logs/10-release-run.log`". Nothing is public yet: the draft isn't created until every test passes. The stable `repo` release, though, is published just before the ISO upload, so if only the R2 upload failed, the packages may already be out. That's harmless, since nothing points at them until the ISO is public. A failed run can be retried with `gh run rerun "$RUN" --failed`, without a new tag.

**10d. Download and verify the ISO as a user would.** The first line reads the ISO's address from the draft's notes.

```sh
mkdir -p ~/blinux-v0.1.0 && cd ~/blinux-v0.1.0
ISO_URL=$(gh release view v0.1.0 --repo OrghoN/Blinux --json body --jq .body | grep -o 'https://[^ ]*\.iso' | head -n 1)
echo "$ISO_URL"
curl -fL -O "$ISO_URL"
gh release download v0.1.0 --repo OrghoN/Blinux --pattern '*.sig' --pattern 'sha256sums'
gpg --import ~/Documents/blinux/keys/blinux.asc
gpg --verify blinux-*.iso.sig 2>&1 | tee verify-iso.txt
gpg --verify sha256sums.sig && sha256sum -c sha256sums
cd ~/Documents/blinux
```

**Pass if:** both `gpg` lines say `Good signature`, `verify-iso.txt` says `using EDDSA key C5B752656457DCABB5645E14FF32AE999CDAA004` (your main key), and `sha256sum` says `OK`. If it names `451C…`, the testing subkey, don't publish: tell Claude.

**10e. Release checklist, and known issues.** Work through [the release checklist](../tests/manual/release-checklist.md) with the screen off, on the ISO from 10d. You said not everything is perfect: that's normal for a 0.1.0. Release when nothing in the list would stop a blind user installing and using Blinux, and write what's left into the release notes, so users hear about it before they find it. To add a "Known issues" section to the draft:

```sh
gh release view v0.1.0 --json body --jq .body > /tmp/v0.1.0-notes.md
nano /tmp/v0.1.0-notes.md
gh release edit v0.1.0 --notes-file /tmp/v0.1.0-notes.md
```

In nano, add your section above `### Changes`, then save with Ctrl+O, Enter, and quit with Ctrl+X. Use any editor you like instead.

**10f. Publish.** This makes the release public, so it's the last step.

```sh
gh release edit v0.1.0 --draft=false
logged 10-published.log gh release view v0.1.0 --json isDraft,url
```

**Pass if:** `10-published.log` shows `"isDraft": false`. Then tell Claude, who will update the README, which still says there's no release yet. Machines from step 4 can switch to the stable repository: in `/etc/pacman.d/blinux.conf`, change `repo-testing` to `repo` (sudo).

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
