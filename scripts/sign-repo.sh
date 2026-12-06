#!/usr/bin/env bash
# Sign a built [blinux] package repository: every package without a good
# signature, then the databases.
#
# Usage:
#   GPGKEY=<fingerprint> scripts/sign-repo.sh [DIR]
#
# DIR defaults to repo/x86_64. Run it as the user who holds the key, never
# through sudo: gpg needs that user's keyring and agent. build-repo.sh runs as
# root, so it doesn't sign; this runs after it. If root owns DIR, chown it to
# yourself first.
#
# Packages keep a signature that already verifies, so a repository fetched
# from a release and topped up with new builds only signs the new packages.
# The databases are always signed again, since every build rewrites them.
# pacman downloads each package's .sig next to the package (repo-add doesn't
# put signatures in the database unless asked to with --include-sigs).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dir="${1:-$ROOT/repo/x86_64}"
REPO_NAME=blinux

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}
log() { printf '==> %s\n' "$*"; }

: "${GPGKEY:?set GPGKEY to the fingerprint of the key to sign with}"
[[ "$(id -u)" -ne 0 ]] || die "run this as the key's owner, not as root"
[[ -f "$dir/$REPO_NAME.db.tar.zst" ]] || die "no $REPO_NAME.db.tar.zst in $dir: build the repository first"
[[ -w "$dir" ]] || die "$dir isn't writable by $USER: sudo chown -R \"$USER\" \"$dir\""
gpg --list-secret-keys "$GPGKEY" >/dev/null 2>&1 || die "no secret key $GPGKEY in this keyring"

# Without a terminal (CI), the passphrase must already be in gpg-agent
# (scripts/ci/import-key.sh puts it there). With one, gpg asks for it once.
gpg_sign=(gpg --yes --detach-sign --use-agent -u "$GPGKEY")
[[ -t 0 ]] || gpg_sign+=(--batch)

verifies() { gpg --batch --verify "$1.sig" "$1" >/dev/null 2>&1; }

shopt -s nullglob
signed=0 kept=0
for f in "$dir"/*.pkg.tar.zst; do
    if [[ -f "$f.sig" ]] && verifies "$f"; then
        kept=$((kept + 1))
        continue
    fi
    "${gpg_sign[@]}" "$f"
    signed=$((signed + 1))
done
# Signatures of packages that are gone (repo-add -R removes both, but a
# fetched release can carry strays).
for s in "$dir"/*.pkg.tar.zst.sig; do
    [[ -f "${s%.sig}" ]] || rm -f "$s"
done
log "Packages: signed $signed, kept $kept already signed"

for db in "$REPO_NAME.db" "$REPO_NAME.files"; do
    [[ -f "$dir/$db.tar.zst" ]] || continue
    "${gpg_sign[@]}" "$dir/$db.tar.zst"
    ln -sfn "$db.tar.zst.sig" "$dir/$db.sig"
done

# Check everything the way pacman will: each file against its signature.
bad=0
for f in "$dir"/*.pkg.tar.zst "$dir/$REPO_NAME.db" "$dir/$REPO_NAME.files"; do
    [[ -e "$f" ]] || continue
    verifies "$f" || {
        echo "BAD signature: $(basename "$f")" >&2
        bad=1
    }
done
((bad == 0)) || die "some signatures don't verify"
log "Signed $dir with $GPGKEY"
