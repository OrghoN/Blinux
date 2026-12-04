#!/usr/bin/env bash
# Blinux next steps, one command per line, in order. Explained in docs/next-steps.md.
# Copy one line at a time into a terminal at the top of the repository.
# Don't run this file as a whole: some steps need you to check the result first.
exit 0

# ---- 1. Install the tools that are missing
sudo pacman -Syu
sudo pacman -S --needed github-cli bats shellcheck shfmt devtools qemu-full edk2-ovmf libisoburn jq python-jsonschema markdownlint-cli2 lychee
gh auth login
python -m venv .venv
.venv/bin/pip install -r tests/integration/requirements.txt

# ---- 2. See whether CI has run on main
gh run list --limit 10
gh run view --log-failed
gh run rerun --failed  # only if a run failed at its first step, seeding from repo-testing

# ---- 3. Run the fast checks locally, with every tool present
make lint STRICT=1
make unit
unshare --map-root-user --map-auto bats -r tests/unit  # as root, the way CI runs it
make fmt  # only if lint fails on formatting

# ---- 4. Build the packages and the ISO locally
sudo rm -rf --one-file-system build/chroot build/chroot-pacman.conf
sudo scripts/build-repo.sh --force --only blinux-tools blinux-config
grep -A2 '^\[blinux\]' build/chroot/root/etc/pacman.conf
make packages 2>&1 | tee docs/make.log
make iso 2>&1 | tee docs/make-iso.log
ls -lh out/

# ---- 5. Run the QEMU tests locally
make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
ls tests/integration/artifacts/
make test-iso PYTEST=".venv/bin/python -m pytest"
make test-a11y PYTEST=".venv/bin/python -m pytest"

# ---- 6. Create the signing key and the GitHub environments
BLINUX_EMAIL="you@example.org"  # change this to your email first
gpg --quick-generate-key "Blinux package signing <$BLINUX_EMAIL>" ed25519 sign 3y
FPR=$(gpg --with-colons --list-keys "Blinux package signing" | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 1y
SUB=$(gpg --with-colons --list-keys "$FPR" | awk -F: '/^fpr/{n++} /^fpr/ && n==2 {print $10; exit}')
echo "primary $FPR, subkey $SUB"
gpg --armor --export "$FPR" > keys/blinux.asc
echo "$FPR:4:" > keys/blinux-trusted
gpg --armor --export-secret-keys "$FPR" > ~/blinux-signing-key-PRIVATE.asc  # move this to offline storage, then delete it here
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/environments/release" --input - <<< "{\"reviewers\":[{\"type\":\"User\",\"id\":$(gh api user --jq .id)}]}"
gh api -X PUT "repos/$REPO/environments/testing"
gpg --armor --export-secret-keys "$FPR" | gh secret set BLINUX_GPG_KEY --env release
gh secret set BLINUX_GPG_PASSPHRASE --env release
gpg --armor --export-secret-subkeys "$SUB"'!' | gh secret set BLINUX_TESTING_GPG_KEY --env testing
gh secret set BLINUX_TESTING_GPG_PASSPHRASE --env testing
gh secret list --env release
gh secret list --env testing

# ---- 7. Require signatures in installed systems
sed -i '/^# TODO(v0.1.0)/,/^SigLevel = Optional TrustAll$/{/^#/d;s/Optional TrustAll/Required/}' tools/lib/install.sh
git diff
make unit
git add keys/blinux.asc keys/blinux-trusted tools/lib/install.sh
git commit -m "Signing key, and require signatures from [blinux]"
git push

# ---- 8. Protect main
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts

# ---- 9. Check what only real hardware can show
sudo blinux-console-speech enable
blinux-console-speech status
pactl info
systemctl --user status pulseaudio speech-dispatcher

# ---- 10. Build DECtalk for AsTeR, once
sudo pacman -S blinux-aster
blinux-aster-setup

# ---- 11. Optional: a bootstrap script in your dotfiles

# ---- 12. Tag v0.1.0
git tag -a v0.1.0 -m "Blinux 0.1.0"
git push origin v0.1.0
gh run watch
gh release list
gh release edit v0.1.0 --draft=false  # publishes: only after the checklist passes
