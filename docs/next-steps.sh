#!/usr/bin/env bash
# Blinux next steps: the commands from docs/next-steps.md, in the same order.
# Copy one line at a time into a terminal at the top of the repository.
# Don't run this file as a whole. Wait for each command to end before the
# next. After each step, check its "Pass if" in the doc; if it failed, stop
# and ask Claude to read the log named on that line.
# Every "logged NAME cmd" writes cmd's full output, errors included, to logs/NAME.
exit 0

# ---- Once in every new terminal
source scripts/logged.sh

# ---- 1. Rebuild blinux-tools and blinux-config, sign them (asks for the passphrase), test them
logged 01-repo.log sudo scripts/build-repo.sh
sudo chown -R "$USER" repo/x86_64
export GPG_TTY=$(tty)
GPGKEY=$(cut -d: -f1 keys/blinux-trusted) logged 01-sign.log scripts/sign-repo.sh
logged 01-repo-files.log ls repo/x86_64
logged 01-packages-tests.log make packages-tests

# ---- 2. Build the ISO (sudo)
logged 02-disk.log df -h . /var/cache/pacman/pkg
logged 02-iso.log make iso
logged 02-iso-size.log ls -l --block-size=M out/

# ---- 3. QEMU tests on the new ISO (the first must pass before the others; one at a time)
BLINUX_TEST_REPO=repo/x86_64 logged 03-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
BLINUX_TEST_REPO=repo/x86_64 logged 03-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 03-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"
logged 03-artifacts.log ls -lR tests/integration/artifacts/

# ---- 4a. Write the new ISO to the USB stick (replace sdX: everything on it is erased)
logged 04-lsblk.log lsblk -o NAME,SIZE,MODEL,TRAN
sudo dd if="$(ls -t out/blinux-*.iso | head -n 1)" of=/dev/sdX bs=4M status=progress oflag=sync

# ---- 4b. On the TEST machine, booted from the stick: reinstall from repo-testing (whole disk; home on a new partition)
BLINUX_SERVER=https://github.com/OrghoN/Blinux/releases/download/repo-testing blinux-install

# ---- 4c. On the installed Blinux machine, after listening for the 4b checklist
source scripts/logged.sh
logged 04-console-speech-enable.log sudo blinux-console-speech enable
logged 04-console-speech-status.log blinux-console-speech status
logged 04-pactl.log pactl info
logged 04-services.log systemctl --user status pulseaudio speech-dispatcher --no-pager
logged 04-keyring.log pacman-key --list-keys C5B752656457DCABB5645E14FF32AE999CDAA004
logged 04-pacman-sync.log sudo pacman -Sy
logged 04-disks.log lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,MOUNTPOINTS
logged 04-orca-sleep.log dconf read /org/gnome/orca/default/sleep-mode/apps

# ---- 4d. Optional, on a Windows computer (Fast Startup off, C: shrunk): install next to Windows, then from Blinux
logged 04-dualboot-disks.log lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,MOUNTPOINTS
systemctl reboot --boot-loader-entry=auto-windows

# ---- 5. DECtalk for AsTeR (on the installed Blinux machine from step 4)
logged 05-install-aster.log sudo pacman -S blinux-aster
logged 05-aster-setup.log blinux-aster-setup

# ---- 6. ISO hosting on Cloudflare R2 (first create the bucket and token: see the doc)
REPO=OrghoN/Blinux
gh secret set R2_ACCOUNT_ID --env release --repo "$REPO"
gh secret set R2_ACCESS_KEY_ID --env release --repo "$REPO"
gh secret set R2_SECRET_ACCESS_KEY --env release --repo "$REPO"
gh variable set R2_BUCKET --env release --repo "$REPO" --body blinux-iso
gh variable set R2_PUBLIC_URL --env release --repo "$REPO" --body "https://pub-<id>.r2.dev"
logged 06-secrets.log gh secret list --env release --repo "$REPO"
logged 06-variables.log gh variable list --env release --repo "$REPO"
# 6d. a test upload (read -rs asks for each value without showing it)
sudo pacman -S --needed aws-cli-v2
read -rs R2_ACCOUNT_ID; read -rs R2_ACCESS_KEY_ID; read -rs R2_SECRET_ACCESS_KEY
export R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET=blinux-iso R2_PUBLIC_URL="https://pub-<id>.r2.dev"
mkdir -p /tmp/r2-test && echo test > /tmp/r2-test/blinux-test.iso && touch /tmp/r2-test/blinux-test.iso.sig
KEEP=100 logged 06-upload-test.log scripts/publish-iso.sh upload-test /tmp/r2-test
AWS_ACCESS_KEY_ID=$R2_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$R2_SECRET_ACCESS_KEY AWS_DEFAULT_REGION=auto \
  aws s3 rm --recursive "s3://blinux-iso/releases/upload-test/" --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"

# ---- 7. Protect main (only once packages, iso and integration-smoke have passed in CI)
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 07-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts

# ---- 8. Tag and release v0.1.0 (approve the release environment on GitHub when asked)
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 08-push-tag.log git push origin v0.1.0
logged 08-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 08-releases.log gh release list
# publishes the release: only after the release checklist passes
gh release edit v0.1.0 --draft=false

# ---- Later, before 2027-12-05: extend the testing subkey, then commit and push keys/blinux.asc
FPR=$(cut -d: -f1 keys/blinux-trusted)
gpg --quick-set-expire "$FPR" 1y 451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0
gpg --armor --export "$FPR" > keys/blinux.asc
# ---- Later, before 2029-12-04: extend the main key the same way (no subkey fingerprint), then export and push
gpg --quick-set-expire "$FPR" 3y
gpg --armor --export "$FPR" > keys/blinux.asc
