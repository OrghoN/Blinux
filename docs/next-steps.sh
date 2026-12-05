#!/usr/bin/env bash
# Blinux next steps: the commands from docs/next-steps.md, in the same order.
# Copy one line at a time into a terminal at the top of the repository.
# Don't run this file as a whole. After each step, check its "Pass if" in the
# doc; if it failed, stop and ask Claude to read the log named on that line.
# Every "logged NAME cmd" writes cmd's full output, errors included, to logs/NAME.
exit 0

# ---- Once in every new terminal
source scripts/logged.sh

# ---- 1. Follow CI (Claude pushed; check the newest ci run passed)
logged 01-git.log git status -sb
logged 01-ci-runs.log gh run list --limit 10
# only if the newest ci run is still in_progress:
logged 01-ci-watch.log gh run watch "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
# only if the newest ci run failed:
logged 01-ci-failed.log gh run view "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --log-failed
# only if it failed on a download that couldn't connect:
logged 01-ci-rerun.log gh run rerun "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --failed

# ---- 2. Fast checks (Claude ran them at 1cd36e4: optional)
logged 02-lint.log make lint STRICT=1
logged 02-unit.log make unit
logged 02-unit-root.log unshare --map-root-user --map-auto bats -r tests/unit
logged 02-harness.log make test-harness PYTEST=".venv/bin/python -m pytest"

# ---- 3. Rebuild the packages and test them (sudo)
logged 03-repo.log sudo scripts/build-repo.sh
logged 03-repo-files.log ls repo/x86_64
logged 03-packages-tests.log make packages-tests

# ---- 4. Build the ISO (sudo)
logged 04-disk.log df -h . /var/cache/pacman/pkg
logged 04-iso.log make iso
logged 04-iso-size.log ls -l --block-size=M out/

# ---- 5. QEMU tests on the new ISO (the first, 30-60 min, must pass before the others)
logged 05-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
BLINUX_TEST_REPO=repo/x86_64 logged 05-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 05-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"
logged 05-artifacts.log ls -lR tests/integration/artifacts/

# ---- 6a. Signing key (secrets are not logged; change the email first)
BLINUX_EMAIL="you@example.org"
gpg --quick-generate-key "Blinux package signing <$BLINUX_EMAIL>" ed25519 sign 3y
FPR=$(gpg --with-colons --list-keys "Blinux package signing" | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 1y
SUB=$(gpg --with-colons --list-keys "$FPR" | awk -F: '/^fpr/{n++} /^fpr/ && n==2 {print $10; exit}')
gpg --armor --export "$FPR" > keys/blinux.asc
echo "$FPR:4:" > keys/blinux-trusted
logged 06-key.log gpg --list-keys "$FPR"

# ---- 6b. Back up the private key: copy the file to offline storage, then delete it here
gpg --armor --export-secret-keys "$FPR" > ~/blinux-signing-key-PRIVATE.asc
rm ~/blinux-signing-key-PRIVATE.asc

# ---- 6c. GitHub environments and secrets (each PASSPHRASE line asks you to type it)
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/environments/release" --input - <<< "{\"reviewers\":[{\"type\":\"User\",\"id\":$(gh api user --jq .id)}]}"
gh api -X PUT "repos/$REPO/environments/testing"
gpg --armor --export-secret-keys "$FPR" | gh secret set BLINUX_GPG_KEY --env release
gh secret set BLINUX_GPG_PASSPHRASE --env release
gpg --armor --export-secret-subkeys "$SUB"'!' | gh secret set BLINUX_TESTING_GPG_KEY --env testing
gh secret set BLINUX_TESTING_GPG_PASSPHRASE --env testing
logged 06-secrets-release.log gh secret list --env release
logged 06-secrets-testing.log gh secret list --env testing

# ---- 7. Require signatures
sed -i '/^# TODO(v0.1.0)/,/^SigLevel = Optional TrustAll$/{/^#/d;s/Optional TrustAll/Required/}' tools/lib/install.sh
logged 07-diff.log git diff
logged 07-unit.log make unit
git add keys/blinux.asc keys/blinux-trusted tools/lib/install.sh
git commit -m "Signing key, and require signatures from [blinux]"
logged 07-push.log git push
logged 07-ci-runs.log gh run list --limit 5
# once testing-repo passes: the [blinux] cases against the signed, published repo
logged 07-iso.log make iso
logged 07-test-iso-stacks.log make test-iso CASES="all-stacks nvidia-cuda" FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"

# ---- 8a. Write the ISO to a USB stick (replace sdX: everything on it is erased)
logged 08-lsblk.log lsblk -o NAME,SIZE,MODEL,TRAN
sudo dd if="$(ls -t out/blinux-*.iso | head -n 1)" of=/dev/sdX bs=4M status=progress oflag=sync

# ---- 8c. On the Blinux machine, after listening for the 8b checklist
source scripts/logged.sh
logged 08-console-speech-enable.log sudo blinux-console-speech enable
logged 08-console-speech-status.log blinux-console-speech status
logged 08-pactl.log pactl info
logged 08-services.log systemctl --user status pulseaudio speech-dispatcher --no-pager

# ---- 9. DECtalk for AsTeR (on your installed Blinux system)
logged 09-install-aster.log sudo pacman -S blinux-aster
logged 09-aster-setup.log blinux-aster-setup

# ---- 10. ISO hosting on Cloudflare R2 (first create the bucket and token: see the doc)
REPO=OrghoN/Blinux
gh secret set R2_ACCOUNT_ID --env release --repo "$REPO"
gh secret set R2_ACCESS_KEY_ID --env release --repo "$REPO"
gh secret set R2_SECRET_ACCESS_KEY --env release --repo "$REPO"
gh variable set R2_BUCKET --env release --repo "$REPO" --body blinux-iso
gh variable set R2_PUBLIC_URL --env release --repo "$REPO" --body "https://pub-<id>.r2.dev"
logged 10-secrets.log gh secret list --env release --repo "$REPO"
logged 10-variables.log gh variable list --env release --repo "$REPO"
# 10d. a test upload (read -rs asks for each value without showing it)
sudo pacman -S --needed aws-cli-v2
read -rs R2_ACCOUNT_ID; read -rs R2_ACCESS_KEY_ID; read -rs R2_SECRET_ACCESS_KEY
export R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET=blinux-iso R2_PUBLIC_URL="https://pub-<id>.r2.dev"
mkdir -p /tmp/r2-test && echo test > /tmp/r2-test/blinux-test.iso && touch /tmp/r2-test/blinux-test.iso.sig
KEEP=100 logged 10-upload-test.log scripts/publish-iso.sh upload-test /tmp/r2-test
AWS_ACCESS_KEY_ID=$R2_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=$R2_SECRET_ACCESS_KEY AWS_DEFAULT_REGION=auto \
  aws s3 rm --recursive "s3://blinux-iso/releases/upload-test/" --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"

# ---- 11. Protect main (only once packages, iso and integration-smoke have passed in CI)
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 11-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts

# ---- 12. Tag and release v0.1.0 (approve the release environment on GitHub when asked)
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 12-push-tag.log git push origin v0.1.0
logged 12-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 12-releases.log gh release list
# publishes the release: only after the release checklist passes
gh release edit v0.1.0 --draft=false
