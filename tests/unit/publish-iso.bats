#!/usr/bin/env bats
# scripts/publish-iso.sh, with aws and curl stubbed.

load helpers

setup() {
    setup_stubs aws curl
    # aws s3 ls lists four releases; curl reports the ISO's size.
    printf '#!/bin/sh\necho "aws $*" >>"$STUB_LOG"\ncase "$*" in *" ls "*) printf "  PRE v0.1.0/\\n  PRE v0.10.0/\\n  PRE v0.2.0/\\n  PRE v0.9.0/\\n";; esac\n' >"$STUBS/aws"
    printf '#!/bin/sh\nprintf "HTTP/2 200\\r\\ncontent-length: %%s\\r\\n" "${SIZE:-3}"\n' >"$STUBS/curl"
    OUT="$BATS_TEST_TMPDIR/out"
    mkdir -p "$OUT"
    printf iso >"$OUT/blinux-2027.01.01-x86_64.iso"
    touch "$OUT/blinux-2027.01.01-x86_64.iso.sig"
    export R2_ACCOUNT_ID=acc R2_ACCESS_KEY_ID=k R2_SECRET_ACCESS_KEY=s R2_BUCKET=b R2_PUBLIC_URL=https://pub.r2.dev
}

@test "uploads the ISO and its signature under the tag, and prints the public URL" {
    run "$REPO/scripts/publish-iso.sh" v0.10.0 "$OUT"
    [ "$status" -eq 0 ]
    [ "${lines[-1]}" = "https://pub.r2.dev/releases/v0.10.0/blinux-2027.01.01-x86_64.iso" ]
    grep -q "s3://b/releases/v0.10.0/blinux-2027.01.01-x86_64.iso$" "$STUB_LOG"
    grep -q "s3://b/releases/v0.10.0/blinux-2027.01.01-x86_64.iso.sig$" "$STUB_LOG"
}

@test "keeps the newest two releases, in version order" {
    run "$REPO/scripts/publish-iso.sh" v0.10.0 "$OUT"
    [ "$status" -eq 0 ]
    grep -q "rm --recursive s3://b/releases/v0.1.0/" "$STUB_LOG"
    grep -q "rm --recursive s3://b/releases/v0.2.0/" "$STUB_LOG"
    ! grep -q "rm --recursive s3://b/releases/v0.9.0/" "$STUB_LOG"
    ! grep -q "rm --recursive s3://b/releases/v0.10.0/" "$STUB_LOG"
}

@test "fails when the public copy isn't the size uploaded" {
    SIZE=0 run "$REPO/scripts/publish-iso.sh" v0.10.0 "$OUT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"public access"* ]]
}

@test "fails without the R2 settings, naming the missing one" {
    unset R2_PUBLIC_URL
    run "$REPO/scripts/publish-iso.sh" v0.10.0 "$OUT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"R2_PUBLIC_URL is not set"* ]]
}

@test "fails on an unsigned ISO" {
    rm "$OUT"/*.sig
    run "$REPO/scripts/publish-iso.sh" v0.10.0 "$OUT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"sign the ISO first"* ]]
}
