#!/usr/bin/env bash
# Blinux next steps, one command per line, in order. Explained in docs/next-steps.md.
# Copy one line at a time into a terminal at the top of the repository.
# Don't run this file as a whole: some steps need you to check the result first.
# Every "logged NAME cmd" writes cmd's full output, errors included, to logs/NAME.
exit 0

# ---- Once in every new terminal: load the logged helper
source scripts/logged.sh

# ---- 1. Record where things stand
logged 01-tools.log pacman -Q archiso devtools arch-install-scripts qemu-full edk2-ovmf libisoburn github-cli bats shellcheck shfmt markdownlint-cli2 lychee
logged 01-git.log git status -sb
logged 01-ci-runs.log gh run list --limit 10
logged 01-ci-failed.log gh run view "$(gh run list --workflow ci.yml --status failure --limit 1 --json databaseId --jq '.[0].databaseId')" --log-failed

# ---- 2. Run the fast checks
logged 02-lint.log make lint STRICT=1
logged 02-unit.log make unit
logged 02-unit-root.log unshare --map-root-user --map-auto bats -r tests/unit

# ---- 3. Download the two HepForge sources by hand (in a browser, to ~/Downloads):
#      https://fastjet.hepforge.org/contrib/downloads/fjcontrib-1.052.tar.gz
#      https://lhapdf.hepforge.org/downloads/?f=LHAPDF-6.5.5.tar.gz
mkdir -p build/sources
mv ~/Downloads/fjcontrib-1.052.tar.gz ~/Downloads/LHAPDF-6.5.5.tar.gz build/sources/
logged 03-sources.log bash -c 'cd build/sources || exit 1; file *; echo "9427a0b20151db828306547c8bfb1653  fjcontrib-1.052.tar.gz" | md5sum -c; m=$?; echo "14677cfb0e40e61006eb2cd69373a14d8c4049a6c19d2a504b736c733be35c25a11362e5aa0d0fe233d7c477fe5f9ef60084ca71330566b2728908017ccf90e7  LHAPDF-6.5.5.tar.gz" | b2sum -c && exit $m'

# ---- 4. Build the packages (the full build takes hours: run it in tmux)
logged 04-clean.log sudo rm -rf --one-file-system build/chroot build/chroot-pacman.conf build/pkgs build/aur repo/x86_64
logged 04-chroot.log sudo scripts/build-repo.sh --only blinux-tools blinux-config
logged 04-chroot-pacman-conf.log grep -A2 '^\[blinux\]' build/chroot/root/etc/pacman.conf
logged 04-repo.log sudo env SRCDEST="$PWD/build/sources" scripts/build-repo.sh
logged 04-packages-tests.log make packages-tests

# ---- 5. Build the ISO
logged 05-iso.log make iso
logged 05-iso-size.log ls -lh out/

# ---- 6. Run the QEMU tests
logged 06-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
logged 06-artifacts.log ls -lR tests/integration/artifacts/
logged 06-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 06-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"

# ---- 7. Create the signing key and the GitHub environments (secrets are not logged)
BLINUX_EMAIL="you@example.org"  # change this to your email first
gpg --quick-generate-key "Blinux package signing <$BLINUX_EMAIL>" ed25519 sign 3y
FPR=$(gpg --with-colons --list-keys "Blinux package signing" | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 1y
SUB=$(gpg --with-colons --list-keys "$FPR" | awk -F: '/^fpr/{n++} /^fpr/ && n==2 {print $10; exit}')
gpg --armor --export "$FPR" > keys/blinux.asc
echo "$FPR:4:" > keys/blinux-trusted
logged 07-key.log gpg --list-keys "$FPR"
gpg --armor --export-secret-keys "$FPR" > ~/blinux-signing-key-PRIVATE.asc  # move this to offline storage, then delete it here
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/environments/release" --input - <<< "{\"reviewers\":[{\"type\":\"User\",\"id\":$(gh api user --jq .id)}]}"
gh api -X PUT "repos/$REPO/environments/testing"
gpg --armor --export-secret-keys "$FPR" | gh secret set BLINUX_GPG_KEY --env release
gh secret set BLINUX_GPG_PASSPHRASE --env release
gpg --armor --export-secret-subkeys "$SUB"'!' | gh secret set BLINUX_TESTING_GPG_KEY --env testing
gh secret set BLINUX_TESTING_GPG_PASSPHRASE --env testing
logged 07-secrets-release.log gh secret list --env release
logged 07-secrets-testing.log gh secret list --env testing

# ---- 8. Require signatures in installed systems
sed -i '/^# TODO(v0.1.0)/,/^SigLevel = Optional TrustAll$/{/^#/d;s/Optional TrustAll/Required/}' tools/lib/install.sh
logged 08-diff.log git diff
logged 08-unit.log make unit
git add keys/blinux.asc keys/blinux-trusted tools/lib/install.sh
git commit -m "Signing key, and require signatures from [blinux]"
git push
logged 08-ci-runs.log gh run list --limit 5

# ---- 9. Check the real hardware (on that machine, with scripts/logged.sh copied there)
source scripts/logged.sh
logged 09-console-speech-enable.log sudo blinux-console-speech enable
logged 09-console-speech-status.log blinux-console-speech status
logged 09-pactl.log pactl info
logged 09-services.log systemctl --user status pulseaudio speech-dispatcher --no-pager

# ---- 10. Build DECtalk for AsTeR, once
logged 10-install-aster.log sudo pacman -S blinux-aster
logged 10-aster-setup.log blinux-aster-setup

# ---- 11. Protect main (only after CI's packages, iso and integration-smoke have passed once)
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 11-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts

# ---- 12. Optional: a bootstrap script in your dotfiles

# ---- 13. Tag v0.1.0
git tag -a v0.1.0 -m "Blinux 0.1.0"
git push origin v0.1.0
logged 13-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 13-releases.log gh release list
gh release edit v0.1.0 --draft=false  # publishes: only after the checklist passes
