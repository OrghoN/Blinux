#!/usr/bin/env bats
# scripts/sign-repo.sh, against a throwaway key and a stand-in repository.

load helpers

setup() {
    setup_stubs
    stub_uid 1000
    export GNUPGHOME="$BATS_TEST_TMPDIR/gnupg"
    mkdir -m 700 "$GNUPGHOME"
    gpg --batch --passphrase '' --quick-generate-key "Test <test@example.invalid>" ed25519 sign 1d 2>/dev/null
    GPGKEY="$(gpg --with-colons --list-keys Test | awk -F: '/^fpr/ {print $10; exit}')"
    export GPGKEY
    DIR="$BATS_TEST_TMPDIR/repo"
    mkdir "$DIR"
    local p
    for p in a b; do echo "$p" >"$DIR/$p-1-1-any.pkg.tar.zst"; done
    for p in db files; do
        echo "$p" >"$DIR/blinux.$p.tar.zst"
        ln -s "blinux.$p.tar.zst" "$DIR/blinux.$p"
    done
}

teardown() {
    gpgconf --kill gpg-agent 2>/dev/null || true
}

verifies() { gpg --batch --verify "$1.sig" "$1" 2>/dev/null; }

@test "sign-repo signs every package and both databases, as pacman reads them" {
    run "$REPO/scripts/sign-repo.sh" "$DIR" </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *"signed 2, kept 0"* ]]
    verifies "$DIR/a-1-1-any.pkg.tar.zst"
    verifies "$DIR/b-1-1-any.pkg.tar.zst"
    # pacman downloads blinux.db and blinux.db.sig.
    verifies "$DIR/blinux.db"
    verifies "$DIR/blinux.files"
}

@test "sign-repo keeps good signatures, re-signs changed packages and drops strays" {
    "$REPO/scripts/sign-repo.sh" "$DIR" </dev/null
    echo rebuilt >>"$DIR/a-1-1-any.pkg.tar.zst"
    echo c >"$DIR/c-1-1-any.pkg.tar.zst"
    echo stray >"$DIR/gone-1-1-any.pkg.tar.zst.sig"
    run "$REPO/scripts/sign-repo.sh" "$DIR" </dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *"signed 2, kept 1"* ]]
    verifies "$DIR/a-1-1-any.pkg.tar.zst"
    verifies "$DIR/c-1-1-any.pkg.tar.zst"
    [ ! -e "$DIR/gone-1-1-any.pkg.tar.zst.sig" ]
}

@test "sign-repo refuses root, a missing key and an unbuilt repository" {
    stub_uid 0
    run "$REPO/scripts/sign-repo.sh" "$DIR" </dev/null
    [ "$status" -ne 0 ]
    [[ "$output" == *"not as root"* ]]
    stub_uid 1000
    GPGKEY=0000000000000000000000000000000000000000 run "$REPO/scripts/sign-repo.sh" "$DIR" </dev/null
    [ "$status" -ne 0 ]
    [[ "$output" == *"no secret key"* ]]
    rm "$DIR/blinux.db.tar.zst"
    run "$REPO/scripts/sign-repo.sh" "$DIR" </dev/null
    [ "$status" -ne 0 ]
    [[ "$output" == *"build the repository first"* ]]
}
