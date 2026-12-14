#!/usr/bin/env bash
# Upload a release ISO to Cloudflare R2, where users download it.
#
# Usage: scripts/publish-iso.sh TAG [OUT_DIR]
#
# The ISO is over GitHub's 2 GiB limit for one release file, so it lives in
# an R2 bucket: 10 GB of storage free, and downloads are free. The GitHub
# release keeps what proves the download genuine: the checksums, and the
# signatures of the ISO and of sha256sums. Those are small, and on GitHub
# they don't depend on the bucket being honest.
#
# Uploads OUT_DIR/blinux-*.iso and its .sig to releases/TAG/ in the bucket,
# checks the public copy's size, then deletes all but the newest KEEP
# releases (default 2), so the bucket stays inside the free 10 GB.
#
# Needs, from the release environment:
#   R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY  (secrets)
#   R2_BUCKET, R2_PUBLIC_URL                               (variables)
# R2_PUBLIC_URL is the bucket's public address, such as
# https://pub-<id>.r2.dev or https://iso.example.org, without a trailing /.
# Prints the ISO's public URL as its last line.
set -euo pipefail

tag="${1:?usage: scripts/publish-iso.sh TAG [OUT_DIR]}"
out="${2:-out}"
keep="${KEEP:-2}"
for v in R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET R2_PUBLIC_URL; do
    [[ -n "${!v:-}" ]] || {
        echo "error: $v is not set (see docs/next-steps.md: Your steps to the first release)" >&2
        exit 1
    }
done

shopt -s nullglob
isos=("$out"/blinux-*.iso)
((${#isos[@]} == 1)) || {
    echo "error: expected one ISO in $out, found ${#isos[@]}" >&2
    exit 1
}
iso="${isos[0]}"
name="$(basename "$iso")"
[[ -f "$iso.sig" ]] || {
    echo "error: $iso.sig is missing: sign the ISO first" >&2
    exit 1
}

export AWS_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY"
export AWS_DEFAULT_REGION=auto
# AWS CLI 2.23 and later add checksum headers to every upload by default.
# Cloudflare's R2 docs ask S3 tools to send them only when an operation
# requires them, so the upload doesn't depend on which ones R2 accepts.
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required AWS_RESPONSE_CHECKSUM_VALIDATION=when_required
s3() { aws s3 --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com" "$@"; }

prefix="releases/$tag"
s3 cp --no-progress "$iso" "s3://$R2_BUCKET/$prefix/$name"
s3 cp --no-progress "$iso.sig" "s3://$R2_BUCKET/$prefix/$name.sig"

url="$R2_PUBLIC_URL/$prefix/$name"
want=$(stat -c %s "$iso")
got=$(curl -fsSIL "$url" | tr -d '\r' | awk 'tolower($1) == "content-length:" {n = $2} END {print n}')
[[ "$got" == "$want" ]] || {
    echo "error: $url serves ${got:-nothing}, not $want bytes: is the bucket's public access on?" >&2
    exit 1
}

# Keep the newest $keep releases, by version order of their tags.
mapfile -t old < <(s3 ls "s3://$R2_BUCKET/releases/" | awk '$1 == "PRE" {sub(/\/$/, "", $2); print $2}' |
    sort -V | head -n "-$keep")
for t in "${old[@]}"; do
    [[ "$t" == "$tag" ]] && continue
    echo "Deleting the old release $t from the bucket"
    s3 rm --recursive "s3://$R2_BUCKET/releases/$t/"
done

echo "$url"
