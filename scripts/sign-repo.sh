#!/usr/bin/env bash
# Sign a built [blinux] package repository: every package without a good
# signature, then the databases.
#
# Usage:
#   GPGKEY=<fingerprint> scripts/sign-repo.sh [DIR]
#
# GPGKEY is the full fingerprint of the exact key or subkey to sign with, and
# nothing else signs: gpg is given "$GPGKEY!". Without the "!", gpg takes a
# primary key's fingerprint to mean "this key or its newest signing subkey",
# and signed with the testing subkey, which expires after a year
# (docs/keyring-failure.md). Releases must be signed with the primary key.
#
# DIR defaults to repo/x86_64. Run it as the user who holds the key, never
# through sudo: gpg needs that user's keyring and agent. build-repo.sh runs as
# root, so it doesn't sign; this runs after it. If root owns DIR, chown it to
# yourself first.
#
# Packages keep a signature that already verifies and was made by GPGKEY, so a
# repository fetched from a release and topped up with new builds only signs
# the new packages. A signature by any other key, such as the testing subkey's
# on packages fetched from [blinux-testing], is replaced.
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
key="${GPGKEY%!}"
key="${key^^}"
[[ "$key" =~ ^[0-9A-F]{40}$ ]] || die "GPGKEY must be a full 40-character fingerprint, not '$GPGKEY'"

# key_status: this exact key's line from gpg's colon listing, as
# "VALIDITY:EXPIRES:CAPABILITIES:SECRET", or nothing if there's no secret key.
key_status() {
    { gpg --list-secret-keys --with-colons "$key" 2>/dev/null || true; } | awk -F: -v k="$key" '
        /^(sec|ssb):/ { line = $2 ":" $7 ":" $12 ":" $15; next }
        /^fpr:/ && $10 == k { print line; exit }'
}
status="$(key_status)"
[[ -n "$status" ]] || die "no secret key $key in this keyring"
IFS=: read -r validity expires caps secret <<<"$status"
[[ "$secret" != "#" ]] || die "$key is in this keyring without its secret part: sign with a key whose secret you have"
[[ "$validity" != [er] ]] || die "$key has expired or been revoked"
[[ "$caps" == *s* ]] || die "$key can't sign"
if [[ -n "$expires" ]] && ((expires < $(date +%s) + 30 * 86400)); then
    echo "warning: $key expires on $(date -d "@$expires" +%F): pacman rejects signatures by an expired key, so extend it (keys/README.md)" >&2
fi

# Without a terminal (CI), the passphrase must already be in gpg-agent
# (scripts/ci/import-key.sh puts it there). With one, gpg asks for it once.
gpg_sign=(gpg --yes --detach-sign --use-agent -u "$key!")
[[ -t 0 ]] || gpg_sign+=(--batch)

# verifies FILE: FILE.sig is a good signature of FILE, made by this key.
# VALIDSIG's first field is the fingerprint of the (sub)key that signed.
verifies() {
    gpg --batch --status-fd 1 --verify "$1.sig" "$1" 2>/dev/null |
        awk -v k="$key" '$2 == "GOODSIG" { good = 1 } $2 == "VALIDSIG" && $3 == k { by = 1 }
            END { exit !(good && by) }'
}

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
        echo "BAD signature, or not by $key: $(basename "$f")" >&2
        bad=1
    }
done
((bad == 0)) || die "some signatures don't verify"
log "Signed $dir with $key"
