#!/usr/bin/env bash
# Upload a release ISO to Cloudflare R2, where users download it.
#
# Usage: scripts/publish-iso.sh TAG [OUT_DIR]
#        scripts/publish-iso.sh --check
#
# --check tests the settings without an ISO: it uploads a file of a few bytes
# to check/ in the bucket, reads it back from the public address, and deletes
# it. release.yml runs it first, so a wrong key stops a release in its first
# minutes, not at its last step two hours later.
#
# The ISO is over GitHub's 2 GiB limit for one release file, so it lives in
# an R2 bucket: 10 GB of storage free, and downloads are free. The GitHub
# release keeps what proves the download genuine: the checksums, and the
# signatures of the ISO and of sha256sums. Those are small, and on GitHub
# they don't depend on the bucket being honest.
#
# Uploads OUT_DIR/blinux-*.iso and its .sig to releases/TAG/ in the bucket,
# and checks the public copy's size. Before uploading, it deletes all but the
# newest KEEP-1 other releases (KEEP defaults to 2), so the bucket never holds
# more than KEEP at once, not even during the upload.
#
# Guardrail against charges: R2 bills storage past 10 GB-month, averaged from
# each day's peak. If the bucket would hold more than R2_MAX_BYTES (default
# 9000000000, 9 GB) after the upload, it stops before deleting or uploading
# anything. Raising the cap can cost money.
#
# Needs, from the release environment:
#   R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY  (secrets)
#   R2_BUCKET, R2_PUBLIC_URL                               (variables)
# R2_PUBLIC_URL is the bucket's public address, such as
# https://pub-<id>.r2.dev or https://iso.example.org, without a trailing /.
# Prints the ISO's public URL as its last line.
set -euo pipefail

tag="${1:?usage: scripts/publish-iso.sh TAG [OUT_DIR] | --check}"
out="${2:-out}"
keep="${KEEP:-2}"
max="${R2_MAX_BYTES:-9000000000}"
[[ "$keep" =~ ^[1-9][0-9]*$ ]] || {
    echo "error: KEEP must be 1 or more, not '$keep'" >&2
    exit 1
}
for v in R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET R2_PUBLIC_URL; do
    [[ -n "${!v:-}" ]] || {
        echo "error: $v is not set (see docs/next-steps.md: Your steps to the first release)" >&2
        exit 1
    }
done

export AWS_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY"
export AWS_DEFAULT_REGION=auto
# AWS CLI 2.23 and later add checksum headers to every upload by default.
# Cloudflare's R2 docs ask S3 tools to send them only when an operation
# requires them, so the upload doesn't depend on which ones R2 accepts.
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required AWS_RESPONSE_CHECKSUM_VALIDATION=when_required
s3() { aws s3 --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com" "$@"; }

if [[ "$tag" == --check ]]; then
    key="check/$(date +%s)-$$.txt"
    tmp="$(mktemp)"
    echo "blinux $key" >"$tmp"
    s3 cp --no-progress "$tmp" "s3://$R2_BUCKET/$key" || {
        echo "error: couldn't upload to the bucket: check R2_ACCESS_KEY_ID and R2_SECRET_ACCESS_KEY in the release environment, and that their token has Object Read & Write on $R2_BUCKET" >&2
        rm -f "$tmp"
        exit 1
    }
    status=0
    curl -fsS --retry 3 "$R2_PUBLIC_URL/$key" | cmp -s - "$tmp" || {
        echo "error: $R2_PUBLIC_URL doesn't serve the uploaded file: is the bucket's public access on?" >&2
        status=1
    }
    s3 rm "s3://$R2_BUCKET/$key" || {
        echo "error: couldn't delete $key from the bucket, which old releases need" >&2
        status=1
    }
    rm -f "$tmp"
    ((status)) || echo "R2 is ready: upload, public download and delete all work"
    exit "$status"
fi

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

prefix="releases/$tag"

# One listing of the whole bucket: "date time size key" per object.
# aws exits 1 for an empty bucket; anything else is an error, and a listing
# that failed would undercount the bucket against the cap.
rc=0
listing=$(s3 ls --recursive "s3://$R2_BUCKET/") || rc=$?
if ((rc != 0)) && { ((rc != 1)) || [[ -n "$listing" ]]; }; then
    echo "error: couldn't list the bucket (aws exited $rc): check the R2 keys" >&2
    exit 1
fi

# The other releases, oldest first by version order of their tags. Keep the
# newest KEEP-1 of them; this upload is the KEEP-th.
mapfile -t others < <(awk '{print $4}' <<<"$listing" | awk -F/ -v t="$tag" '$1 == "releases" && NF > 2 && $2 != t {print $2}' |
    sort -uV)
old=()
if ((${#others[@]} > keep - 1)); then
    old=("${others[@]:0:${#others[@]}-keep+1}")
fi

# What the bucket will hold afterwards: everything not deleted and not
# replaced by this upload, plus the ISO and its signature.
new=$(($(stat -c %s "$iso") + $(stat -c %s "$iso.sig")))
kept=$(awk -v t="$tag" -v drop=" ${old[*]} " '{
        split($4, p, "/")
        if (p[1] == "releases" && (p[2] == t || index(drop, " " p[2] " "))) next
        n += $3
    } END {print n + 0}' <<<"$listing")
total=$((kept + new))
echo "The bucket will hold $((total / 1000000)) MB of its $((max / 1000000)) MB cap"
((total <= max)) || {
    echo "error: the bucket would hold $total bytes, over R2_MAX_BYTES=$max." >&2
    echo "R2 charges for storage past 10 GB. Nothing was deleted or uploaded." >&2
    echo "Keep fewer releases (KEEP=1), make the ISO smaller, or delete other files from the bucket." >&2
    exit 1
}

for t in "${old[@]}"; do
    echo "Deleting the old release $t from the bucket"
    s3 rm --recursive "s3://$R2_BUCKET/releases/$t/"
done

s3 cp --no-progress "$iso" "s3://$R2_BUCKET/$prefix/$name"
s3 cp --no-progress "$iso.sig" "s3://$R2_BUCKET/$prefix/$name.sig"

url="$R2_PUBLIC_URL/$prefix/$name"
want=$(stat -c %s "$iso")
got=$(curl -fsSIL "$url" | tr -d '\r' | awk 'tolower($1) == "content-length:" {n = $2} END {print n}')
[[ "$got" == "$want" ]] || {
    echo "error: $url serves ${got:-nothing}, not $want bytes: is the bucket's public access on?" >&2
    echo "The r2-guard workflow turns it off when R2's free tier is close to running out." >&2
    exit 1
}

echo "$url"
