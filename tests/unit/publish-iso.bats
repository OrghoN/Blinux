#!/usr/bin/env bats
# scripts/publish-iso.sh, with aws and curl stubbed.

load helpers

setup() {
    setup_stubs aws curl
    # aws s3 ls lists four releases of 1000 bytes each, and a 500-byte file
    # outside releases/; curl reports the ISO's size.
    cat >"$STUBS/aws" <<'EOS'
#!/bin/sh
echo "aws $*" >>"$STUB_LOG"
case "$*" in *" ls "*)
    [ -n "$LS_EXIT" ] && exit "$LS_EXIT"
    for t in v0.1.0 v0.10.0 v0.2.0 v0.9.0; do
        echo "2026-12-01 10:00:00        990 releases/$t/blinux-x86_64.iso"
        echo "2026-12-01 10:00:00         10 releases/$t/blinux-x86_64.iso.sig"
    done
    echo "2026-12-01 10:00:00        500 README.txt";;
esac
EOS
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

@test "re-releasing a tag keeps it and the newest other release, in version order" {
    run "$REPO/scripts/publish-iso.sh" v0.10.0 "$OUT"
    [ "$status" -eq 0 ]
    grep -q "rm --recursive s3://b/releases/v0.1.0/" "$STUB_LOG"
    grep -q "rm --recursive s3://b/releases/v0.2.0/" "$STUB_LOG"
    ! grep -q "rm --recursive s3://b/releases/v0.9.0/" "$STUB_LOG"
    ! grep -q "rm --recursive s3://b/releases/v0.10.0/" "$STUB_LOG"
}

@test "a new release keeps only the newest other one, deleted before the upload" {
    run "$REPO/scripts/publish-iso.sh" v0.11.0 "$OUT"
    [ "$status" -eq 0 ]
    grep -q "rm --recursive s3://b/releases/v0.9.0/" "$STUB_LOG"
    ! grep -q "rm --recursive s3://b/releases/v0.10.0/" "$STUB_LOG"
    last_rm=$(grep -n " rm " "$STUB_LOG" | tail -n 1 | cut -d: -f1)
    first_cp=$(grep -n " cp " "$STUB_LOG" | head -n 1 | cut -d: -f1)
    [ "$last_rm" -lt "$first_cp" ]
}

@test "counts what stays in the bucket against the cap" {
    # Kept: v0.10.0 (1000) + README.txt (500) + the new ISO and sig (3).
    R2_MAX_BYTES=1503 run "$REPO/scripts/publish-iso.sh" v0.11.0 "$OUT"
    [ "$status" -eq 0 ]
}

@test "over the cap, stops before deleting or uploading anything" {
    R2_MAX_BYTES=1502 run "$REPO/scripts/publish-iso.sh" v0.11.0 "$OUT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"over R2_MAX_BYTES=1502"* ]]
    ! grep -q " rm " "$STUB_LOG"
    ! grep -q " cp " "$STUB_LOG"
}

@test "an empty bucket, which aws lists with exit status 1, is fine" {
    LS_EXIT=1 run "$REPO/scripts/publish-iso.sh" v0.1.0 "$OUT"
    [ "$status" -eq 0 ]
    ! grep -q " rm " "$STUB_LOG"
}

@test "fails when the bucket can't be listed" {
    LS_EXIT=255 run "$REPO/scripts/publish-iso.sh" v0.1.0 "$OUT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"couldn't list the bucket"* ]]
    ! grep -q " cp " "$STUB_LOG"
}

@test "refuses KEEP=0" {
    KEEP=0 run "$REPO/scripts/publish-iso.sh" v0.11.0 "$OUT"
    [ "$status" -ne 0 ]
    [[ "$output" == *"KEEP must be 1 or more"* ]]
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

# --check with a bucket that is a directory: aws copies into it, curl reads
# from it. CP_EXIT or PUBLIC_OFF=1 break one side.
stub_bucket() {
    export BUCKET="$BATS_TEST_TMPDIR/bucket"
    mkdir -p "$BUCKET/check"
    cat >"$STUBS/aws" <<'EOS'
#!/bin/sh
echo "aws $*" >>"$STUB_LOG"
case "$*" in
*" cp "*)
    [ -n "$CP_EXIT" ] && exit "$CP_EXIT"
    while [ $# -gt 2 ]; do shift; done
    cp "$1" "$BUCKET/${2#s3://b/}" ;;
*" rm "*)
    while [ $# -gt 1 ]; do shift; done
    rm "$BUCKET/${1#s3://b/}" ;;
esac
EOS
    cat >"$STUBS/curl" <<'EOS'
#!/bin/sh
[ "$PUBLIC_OFF" = 1 ] && exit 22
while [ $# -gt 1 ]; do shift; done
cat "$BUCKET/${1#https://pub.r2.dev/}"
EOS
}

@test "--check uploads, reads back and deletes a small file, and needs no ISO" {
    stub_bucket
    run "$REPO/scripts/publish-iso.sh" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"R2 is ready"* ]]
    [ -z "$(ls "$BUCKET/check")" ]
    ! grep -q releases/ "$STUB_LOG"
}

@test "--check fails on a refused key, and names the secrets" {
    stub_bucket
    CP_EXIT=1 run "$REPO/scripts/publish-iso.sh" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"R2_SECRET_ACCESS_KEY"* ]]
}

@test "--check fails when the public address doesn't serve the file, and still deletes it" {
    stub_bucket
    PUBLIC_OFF=1 run "$REPO/scripts/publish-iso.sh" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"public access"* ]]
    [ -z "$(ls "$BUCKET/check")" ]
}
