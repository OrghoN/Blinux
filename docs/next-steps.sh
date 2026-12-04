#!/usr/bin/env bash
# Blinux next steps, one command per line, in order. Explained in docs/next-steps.md.
# Copy one line at a time into a terminal at the top of the repository.
# Don't run this file as a whole: some steps need you to check the result first.
# Every "logged NAME cmd" writes cmd's full output, errors included, to logs/NAME.
exit 0

# ---- Once in every new terminal: load the logged helper
source scripts/logged.sh

# ---- 1. Push, and record where things stand
logged 01-push.log git push
logged 01-tools.log pacman -Q archiso devtools arch-install-scripts qemu-full edk2-ovmf libisoburn github-cli bats shellcheck shfmt markdownlint-cli2 lychee
logged 01-git.log git status -sb
# wait about 15 seconds after the push, so the new CI run exists
logged 01-ci-watch.log gh run watch "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 01-ci-runs.log gh run list --limit 10
# only once the newest ci run shows "completed failure":
logged 01-ci-failed.log gh run view "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --log-failed
# only if it failed on a download that couldn't connect:
logged 01-ci-rerun.log gh run rerun "$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --failed

# ---- 2. Run the fast checks
logged 02-lint.log make lint STRICT=1
logged 02-unit.log make unit
logged 02-unit-root.log unshare --map-root-user --map-auto bats -r tests/unit

# ---- 3. Test the packages (the build is done; 03-repo.log only if a package changed)
logged 03-repo.log sudo scripts/build-repo.sh
logged 03-smoke-tools.log sudo tests/packages/smoke.sh blinux-tools
logged 03-packages-tests.log make packages-tests
# only for a clean start, instead of the two lines above, followed by them:
logged 03-clean.log sudo rm -rf --one-file-system build/chroot build/chroot-pacman.conf build/pkgs build/aur build/sources repo/x86_64
logged 03-chroot.log sudo scripts/build-repo.sh --only blinux-tools blinux-config
logged 03-chroot-pacman-conf.log grep -A2 '^\[blinux\]' build/chroot/root/etc/pacman.conf

# ---- 4. Build the ISO
logged 04-iso.log make iso
logged 04-iso-size.log ls -lh out/

# ---- 5. Run the QEMU tests
logged 05-test-iso-minimal.log make test-iso CASES=minimal FIRMWARE=uefi PYTEST=".venv/bin/python -m pytest"
logged 05-artifacts.log ls -lR tests/integration/artifacts/
logged 05-test-iso.log make test-iso PYTEST=".venv/bin/python -m pytest"
logged 05-test-a11y.log make test-a11y PYTEST=".venv/bin/python -m pytest"

# ---- 6. Create the signing key and the GitHub environments (secrets are not logged)
BLINUX_EMAIL="you@example.org"  # change this to your email first
gpg --quick-generate-key "Blinux package signing <$BLINUX_EMAIL>" ed25519 sign 3y
FPR=$(gpg --with-colons --list-keys "Blinux package signing" | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 1y
SUB=$(gpg --with-colons --list-keys "$FPR" | awk -F: '/^fpr/{n++} /^fpr/ && n==2 {print $10; exit}')
gpg --armor --export "$FPR" > keys/blinux.asc
echo "$FPR:4:" > keys/blinux-trusted
logged 06-key.log gpg --list-keys "$FPR"
gpg --armor --export-secret-keys "$FPR" > ~/blinux-signing-key-PRIVATE.asc  # move this to offline storage, then delete it here
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/environments/release" --input - <<< "{\"reviewers\":[{\"type\":\"User\",\"id\":$(gh api user --jq .id)}]}"
gh api -X PUT "repos/$REPO/environments/testing"
gpg --armor --export-secret-keys "$FPR" | gh secret set BLINUX_GPG_KEY --env release
gh secret set BLINUX_GPG_PASSPHRASE --env release
gpg --armor --export-secret-subkeys "$SUB"'!' | gh secret set BLINUX_TESTING_GPG_KEY --env testing
gh secret set BLINUX_TESTING_GPG_PASSPHRASE --env testing
logged 06-secrets-release.log gh secret list --env release
logged 06-secrets-testing.log gh secret list --env testing

# ---- 7. Require signatures in installed systems
sed -i '/^# TODO(v0.1.0)/,/^SigLevel = Optional TrustAll$/{/^#/d;s/Optional TrustAll/Required/}' tools/lib/install.sh
logged 07-diff.log git diff
logged 07-unit.log make unit
git add keys/blinux.asc keys/blinux-trusted tools/lib/install.sh
git commit -m "Signing key, and require signatures from [blinux]"
logged 07-push.log git push
logged 07-ci-runs.log gh run list --limit 5

# ---- 8. Check the real hardware (on that machine, with scripts/logged.sh copied there)
source scripts/logged.sh
logged 08-console-speech-enable.log sudo blinux-console-speech enable
logged 08-console-speech-status.log blinux-console-speech status
logged 08-pactl.log pactl info
logged 08-services.log systemctl --user status pulseaudio speech-dispatcher --no-pager

# ---- 9. Build DECtalk for AsTeR, once
logged 09-install-aster.log sudo pacman -S blinux-aster
logged 09-aster-setup.log blinux-aster-setup

# ---- 10. Protect main (only after CI's packages, iso and integration-smoke have each passed once)
REPO=OrghoN/Blinux
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<< '{"required_status_checks":{"strict":true,"contexts":["lint","unit","packages","iso","integration-smoke"]},"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null}'
logged 10-protection.log gh api "repos/$REPO/branches/main/protection" --jq .required_status_checks.contexts

# ---- 11. Optional: a bootstrap script in your dotfiles

# ---- 12. Tag v0.1.0
git tag -a v0.1.0 -m "Blinux 0.1.0"
logged 12-push-tag.log git push origin v0.1.0
logged 12-release-run.log gh run watch "$(gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
logged 12-releases.log gh release list
gh release edit v0.1.0 --draft=false  # publishes: only after the checklist passes
