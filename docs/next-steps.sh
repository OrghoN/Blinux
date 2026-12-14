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

# ======== YOUR STEPS TO THE FIRST RELEASE (7 to 10). Start at 7b. ========

# ---- 6. Done 14 Dec (bucket created and public). If cf says you aren't signed in:
cf auth login --no-device
logged 06-whoami.log cf auth whoami
# ---- 6. To check the bucket's public access ("enabled": false means the guard turned it off)
export CLOUDFLARE_ACCOUNT_ID=$(cf accounts list | jq -r '.[0].id')
logged 06-public.log cf r2 buckets domains managed get blinux-iso

# ---- 7a. In the dashboard: R2, Manage API tokens, Create Account API token: Object Read & Write, only blinux-iso
# ---- 7b. Store the keys. read -rs: paste silently, Enter. Expect 32, then 64 characters (0 = paste failed, redo that line)
read -rs R2_ACCESS_KEY_ID; echo "${#R2_ACCESS_KEY_ID} characters"
read -rs R2_SECRET_ACCESS_KEY; echo "${#R2_SECRET_ACCESS_KEY} characters"
printf %s "$R2_ACCESS_KEY_ID" | gh secret set R2_ACCESS_KEY_ID --env release --repo OrghoN/Blinux
printf %s "$R2_SECRET_ACCESS_KEY" | gh secret set R2_SECRET_ACCESS_KEY --env release --repo OrghoN/Blinux
unset R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY
logged 07-secrets.log gh secret list --env release --repo OrghoN/Blinux
# ---- 7c. Done by Claude (account ID, bucket, address)
# ---- 7d. In the dashboard: Profile, API Tokens, Create Custom Token: Account Analytics Read + Workers R2 Storage Edit
# ----     read -rs: paste silently, Enter (expect about 40 characters, not 0). Wait 15 s after gh workflow run
read -rs CLOUDFLARE_API_TOKEN; echo "${#CLOUDFLARE_API_TOKEN} characters"; export CLOUDFLARE_API_TOKEN
printf %s "$CLOUDFLARE_API_TOKEN" | gh secret set CLOUDFLARE_API_TOKEN --env r2-guard --repo OrghoN/Blinux
export R2_ACCOUNT_ID=$(cf accounts list | jq -r '.[0].id') R2_BUCKET=blinux-iso
logged 07-guard.log scripts/r2-guard.sh
unset CLOUDFLARE_API_TOKEN
gh workflow run r2-guard.yml
logged 07-guard-run.log gh run watch "$(gh run list --workflow r2-guard.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
# ---- 7e. A budget alert at $1 (emails your Cloudflare address)
export CLOUDFLARE_ACCOUNT_ID=$(cf accounts list | jq -r '.[0].id')
cf alerting policies create --name "Any spend at all" --description "Emails at the first dollar of usage charges" --alert-type billing_budget_alert --filters-total-spend-dollars 1 --mechanisms-email "$(cf auth whoami | jq -c '[{id: .email}]')"
logged 07-alerts.log cf alerting policies list

# ---- 8. Try an upload (sudo; read -rs asks for each key without showing it: Access Key ID, then Secret Access Key)
sudo pacman -S --needed aws-cli-v2
read -rs R2_ACCESS_KEY_ID; read -rs R2_SECRET_ACCESS_KEY; echo "${#R2_ACCESS_KEY_ID} and ${#R2_SECRET_ACCESS_KEY} characters"
R2_PUBLIC_URL=$(gh variable get R2_PUBLIC_URL --env release --repo OrghoN/Blinux)
export R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_ACCOUNT_ID=$(cf accounts list | jq -r '.[0].id') R2_BUCKET=blinux-iso R2_PUBLIC_URL
mkdir -p /tmp/r2-test && echo test > /tmp/r2-test/blinux-test.iso && touch /tmp/r2-test/blinux-test.iso.sig
KEEP=100 logged 08-upload-test.log scripts/publish-iso.sh upload-test /tmp/r2-test
AWS_ACCESS_KEY_ID=$R2_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$R2_SECRET_ACCESS_KEY AWS_DEFAULT_REGION=auto \
  aws s3 rm --recursive "s3://blinux-iso/releases/upload-test/" --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"
unset R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY

# ---- If the guard turned downloads off, and you've read "Guardrails against Cloudflare charges": turn them back on
export CLOUDFLARE_ACCOUNT_ID=$(cf accounts list | jq -r '.[0].id')
cf r2 buckets domains managed replace blinux-iso --enabled --force

# ---- 9a. Run nightly now with the fix (about an hour; wait 15 seconds after the first line)
gh workflow run nightly.yml
logged 09-nightly.log gh run watch "$(gh run list --workflow nightly.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 09-ci.log gh run list --branch main --limit 6
# ---- 9b. Protect main (only once 9a passes)
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 09-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts

# ---- 10a. Tag and push (starts release.yml, about two hours)
git pull --ff-only
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 10-push-tag.log git push origin v0.1.0
# ---- 10b. Approve, three times (packages, iso, publish). Line 3 shows what's waiting; line 4 approves it
RUN=$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')
ENV_ID=$(gh api repos/OrghoN/Blinux/environments/release --jq .id)
gh api "repos/OrghoN/Blinux/actions/runs/$RUN/pending_deployments" --jq '.[].environment.name'
gh api -X POST "repos/OrghoN/Blinux/actions/runs/$RUN/pending_deployments" -F "environment_ids[]=$ENV_ID" -f state=approved -f comment="v0.1.0"
# ---- 10c. Watch it (in a second terminal, or after the last approval)
logged 10-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 10-releases.log gh release list
# ---- 10d. Download and verify the ISO as a user would
mkdir -p ~/blinux-v0.1.0 && cd ~/blinux-v0.1.0
ISO_URL=$(gh release view v0.1.0 --repo OrghoN/Blinux --json body --jq .body | grep -o 'https://[^ ]*\.iso' | head -n 1)
echo "$ISO_URL"
curl -fL -O "$ISO_URL"
gh release download v0.1.0 --repo OrghoN/Blinux --pattern '*.sig' --pattern 'sha256sums'
gpg --import ~/Documents/blinux/keys/blinux.asc
gpg --verify blinux-*.iso.sig 2>&1 | tee verify-iso.txt
gpg --verify sha256sums.sig && sha256sum -c sha256sums
cd ~/Documents/blinux
# ---- 10e. Release checklist with the screen off; add known issues to the draft notes
gh release view v0.1.0 --json body --jq .body > /tmp/v0.1.0-notes.md
nano /tmp/v0.1.0-notes.md
gh release edit v0.1.0 --notes-file /tmp/v0.1.0-notes.md
# ---- 10f. Publish: makes the release public (last step)
gh release edit v0.1.0 --draft=false
logged 10-published.log gh release view v0.1.0 --json isDraft,url

# ---- Later, before 2027-12-05: extend the testing subkey, then commit and push keys/blinux.asc
FPR=$(cut -d: -f1 keys/blinux-trusted)
gpg --quick-set-expire "$FPR" 1y 451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0
gpg --armor --export "$FPR" > keys/blinux.asc
# ---- Later, before 2029-12-04: extend the main key the same way (no subkey fingerprint), then export and push
gpg --quick-set-expire "$FPR" 3y
gpg --armor --export "$FPR" > keys/blinux.asc
