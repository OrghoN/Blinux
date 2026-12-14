#!/usr/bin/env bats
# scripts/r2-guard.sh, with curl stubbed as Cloudflare's API.

load helpers

setup() {
    setup_stubs curl
    STATE="$BATS_TEST_TMPDIR/enabled"
    echo true >"$STATE"
    export STATE
    # GraphQL answers with $OPS_A writes, $OPS_B reads and $BYTES stored;
    # the managed domain's state lives in $STATE, and a PUT turns it off.
    cat >"$STUBS/curl" <<'EOS'
#!/bin/sh
echo "curl $*" >>"$STUB_LOG"
case "$*" in
*/graphql*)
    [ -n "$GQL_FAIL" ] && { echo '{"data":null,"errors":[{"message":"not authorized"}]}'; exit 0; }
    cat <<EOF
{"data":{"viewer":{"accounts":[{
  "ops":[{"sum":{"requests":${OPS_A:-10}},"dimensions":{"actionType":"PutObject"}},
         {"sum":{"requests":${OPS_B:-100}},"dimensions":{"actionType":"GetObject"}},
         {"sum":{"requests":5},"dimensions":{"actionType":"HeadObject"}},
         {"sum":{"requests":999999999},"dimensions":{"actionType":"DeleteObject"}}],
  "storage":[{"max":{"payloadSize":${BYTES:-1000},"metadataSize":0},"dimensions":{"bucketName":"b","datetime":"2026-12-14T10:00:00Z"}},
             {"max":{"payloadSize":999999999999,"metadataSize":0},"dimensions":{"bucketName":"b","datetime":"2026-12-01T10:00:00Z"}}]
}]}},"errors":null}
EOF
    ;;
*"-X PUT"*) echo false >"$STATE"; echo '{"success":true}' ;;
*/domains/managed*) echo "{\"result\":{\"enabled\":$(cat "$STATE")}}" ;;
esac
EOS
    export CLOUDFLARE_API_TOKEN=t R2_ACCOUNT_ID=acc R2_BUCKET=b CF_API=https://api.test
}

@test "under the free tier: reports the use, changes nothing" {
    run "$REPO/scripts/r2-guard.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Class A (writes): 10 of"* ]]
    [[ "$output" == *"Class B (reads):  105 of"* ]]
    [[ "$output" == *"Storage now:      1000 bytes"* ]]
    ! grep -q "PUT" "$STUB_LOG"
}

@test "reads near the free tier: turns public access off and fails" {
    OPS_B=8000000 run "$REPO/scripts/r2-guard.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"turned b's public access off"* ]]
    grep -q -- '-X PUT https://api.test/accounts/acc/r2/buckets/b/domains/managed --data {"enabled": false}' "$STUB_LOG"
    [ "$(cat "$STATE")" = false ]
}

@test "writes near the free tier: turns public access off too" {
    OPS_A=800000 run "$REPO/scripts/r2-guard.sh"
    [ "$status" -eq 1 ]
    [ "$(cat "$STATE")" = false ]
}

@test "already off: says so and passes" {
    echo false >"$STATE"
    OPS_B=9000000 run "$REPO/scripts/r2-guard.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"already off"* ]]
    ! grep -q "PUT" "$STUB_LOG"
}

@test "storage near 10 GB: fails, deletes nothing, keeps downloads on" {
    BYTES=9500000000 run "$REPO/scripts/r2-guard.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Delete an old release"* ]]
    ! grep -q "PUT" "$STUB_LOG"
}

@test "unreadable analytics: fails loudly" {
    GQL_FAIL=1 run "$REPO/scripts/r2-guard.sh"
    [ "$status" -eq 2 ]
    [[ "$output" == *"not authorized"* ]]
}

@test "no token yet: warns and passes" {
    unset CLOUDFLARE_API_TOKEN
    run "$REPO/scripts/r2-guard.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"isn't watching"* ]]
    [ ! -s "$STUB_LOG" ]
}
