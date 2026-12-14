#!/usr/bin/env bash
# Guardrail against Cloudflare charges: turn the bucket's public access off
# before R2's free tier runs out.
#
# Usage: scripts/r2-guard.sh
#
# R2 bills past its free tier, each month: 10 GB-month of storage, 1 million
# Class A operations (writes, lists) and 10 million Class B operations
# (reads). Downloads themselves are free, but each one is a Class B read,
# and the public r2.dev address has no cap of its own, so a flood of
# requests could cost money. Cloudflare has no spending limit for R2, only
# email alerts, so this is the limit.
#
# It reads the account's R2 usage over the last 30 days from Cloudflare's
# analytics, a window that covers any billing month. Then:
#   - Class A or Class B over 80% of free: it turns the bucket's public
#     r2.dev address off and exits 1. Downloads stop until you turn it back
#     on (docs/next-steps.md says how). Already off: it says so, exits 0.
#   - Storage over 9 GB: it exits 1. It deletes nothing: you decide what goes.
#   - The analytics can't be read: it exits 2, so a broken guard is noticed.
#
# Run every 15 minutes by .github/workflows/r2-guard.yml. A failed run is
# what emails you.
#
# Needs: CLOUDFLARE_API_TOKEN (Account Analytics: Read, and Workers R2
# Storage: Edit to turn public access off), R2_ACCOUNT_ID, R2_BUCKET.
# Without the token it warns and exits 0, so it can be merged before the
# token exists. Thresholds: R2_GUARD_CLASS_A, R2_GUARD_CLASS_B,
# R2_GUARD_STORAGE_BYTES.
set -euo pipefail

api="${CF_API:-https://api.cloudflare.com/client/v4}"
lim_a="${R2_GUARD_CLASS_A:-800000}"
lim_b="${R2_GUARD_CLASS_B:-8000000}"
lim_s="${R2_GUARD_STORAGE_BYTES:-9000000000}"

if [[ -z "${CLOUDFLARE_API_TOKEN:-}" ]]; then
    echo "::warning::r2-guard isn't watching: CLOUDFLARE_API_TOKEN is not set (docs/next-steps.md, step 7)"
    exit 0
fi
for v in R2_ACCOUNT_ID R2_BUCKET; do
    [[ -n "${!v:-}" ]] || {
        echo "::error::$v is not set"
        exit 2
    }
done

cfapi() {
    curl -fsS -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" -H "Content-Type: application/json" "$@"
}

until=$(date -u +%Y-%m-%dT%H:%M:%SZ)
since=$(date -u -d '30 days ago' +%Y-%m-%dT%H:%M:%SZ)
# GraphQL variables, not shell ones.
# shellcheck disable=SC2016
query='query ($account: string!, $since: Time!, $until: Time!) {
  viewer {
    accounts(filter: {accountTag: $account}) {
      ops: r2OperationsAdaptiveGroups(limit: 10000,
          filter: {datetime_geq: $since, datetime_leq: $until}) {
        sum { requests }
        dimensions { actionType }
      }
      storage: r2StorageAdaptiveGroups(limit: 10000,
          filter: {datetime_geq: $since, datetime_leq: $until},
          orderBy: [datetime_DESC]) {
        max { payloadSize metadataSize }
        dimensions { bucketName datetime }
      }
    }
  }
}'
body=$(jq -n --arg q "$query" --arg a "$R2_ACCOUNT_ID" --arg s "$since" --arg u "$until" \
    '{query: $q, variables: {account: $a, since: $s, until: $u}}')
resp=$(cfapi -X POST "$api/graphql" --data "$body") || {
    echo "::error::r2-guard couldn't reach Cloudflare's analytics: is the token valid?"
    exit 2
}
if [[ "$(jq '.errors | length' <<<"$resp")" != 0 ]] || [[ "$(jq '.data.viewer.accounts | length' <<<"$resp")" == 0 ]]; then
    echo "::error::r2-guard couldn't read the R2 analytics: $(jq -c '.errors' <<<"$resp")"
    exit 2
fi

# Class B: reads. Free: deletes and aborts. Everything else counts as Class A,
# the dearer class, so an operation this list doesn't know is counted high.
read -r class_a class_b storage < <(jq -r '.data.viewer.accounts[0] |
    ([.ops[] | select(.dimensions.actionType | IN("HeadBucket", "HeadObject", "GetObject",
        "UsageSummary", "GetBucketEncryption", "GetBucketLocation", "GetBucketCors",
        "GetBucketLifecycleConfiguration")) | .sum.requests] | add // 0) as $b |
    ([.ops[] | select(.dimensions.actionType | IN("DeleteObject", "DeleteObjects", "DeleteBucket",
        "AbortMultipartUpload")) | .sum.requests] | add // 0) as $free |
    (([.ops[].sum.requests] | add // 0) - $b - $free) as $a |
    ([.storage | group_by(.dimensions.bucketName)[] | max_by(.dimensions.datetime) |
        .max.payloadSize + .max.metadataSize] | add // 0) as $s |
    "\($a) \($b) \($s)"' <<<"$resp")

echo "R2 use over the last 30 days, against the free tier:"
echo "  Class A (writes): $class_a of 1000000, guard at $lim_a"
echo "  Class B (reads):  $class_b of 10000000, guard at $lim_b"
echo "  Storage now:      $storage bytes of 10000000000, guard at $lim_s"

status=0
if ((class_a >= lim_a || class_b >= lim_b)); then
    url="$api/accounts/$R2_ACCOUNT_ID/r2/buckets/$R2_BUCKET/domains/managed"
    enabled=$(cfapi "$url" | jq -r '.result.enabled')
    if [[ "$enabled" == false ]]; then
        echo "::notice::Over the guard, and $R2_BUCKET's public access is already off."
    else
        cfapi -X PUT "$url" --data '{"enabled": false}' >/dev/null
        [[ "$(cfapi "$url" | jq -r '.result.enabled')" == false ]] || {
            echo "::error::Over the guard, and turning $R2_BUCKET's public access off FAILED. Turn it off in the dashboard."
            exit 2
        }
        echo "::error::R2 operations are near the free tier: turned $R2_BUCKET's public access off. Downloads stop until it's back on."
        status=1
    fi
fi
if ((storage >= lim_s)); then
    echo "::error::$R2_BUCKET holds $storage bytes, near R2's free 10 GB. Delete an old release from it."
    status=1
fi
exit "$status"
