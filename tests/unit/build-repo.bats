#!/usr/bin/env bats
# scripts/build-repo.sh's clean chroot setup, with devtools stubbed out.
# --only with a name that matches nothing runs just the repository and chroot
# setup, then builds nothing.

load helpers

setup() {
    setup_stubs arch-nspawn
    export BUILD_DIR="$BATS_TEST_TMPDIR/build"
    export REPO_DIR="$BATS_TEST_TMPDIR/repo"
    CHROOT="$BUILD_DIR/chroot/root"

    stub_uid 0 # pretend to be root: build-repo.sh asks id -u, not $EUID
    # repo-add creates the database it is given.
    cat >"$STUBS/repo-add" <<'EOF'
#!/bin/sh
echo "repo-add $*" >>"$STUB_LOG"
for a in "$@"; do case "$a" in *.db.tar.zst) : >"$a" ;; esac; done
EOF
    # mkarchroot behaves like devtools': it refuses a directory that exists,
    # and the -C config ends up as the chroot's pacman.conf.
    cat >"$STUBS/mkarchroot" <<'EOF'
#!/bin/sh
echo "mkarchroot $*" >>"$STUB_LOG"
conf=
while getopts C: o; do [ "$o" = C ] && conf="$OPTARG"; done
shift $((OPTIND - 1))
[ -e "$1" ] && { echo "==> ERROR: Working directory '$1' already exists" >&2; exit 1; }
cp "$conf" "$BATS_TEST_TMPDIR/mkarchroot.conf"
mkdir -p "$1/etc"
cp "$conf" "$1/etc/pacman.conf"
: >"$1/.arch-chroot"
EOF
    chmod +x "$STUBS/repo-add" "$STUBS/mkarchroot"
}

build_repo() {
    run "$REPO/scripts/build-repo.sh" --only nothing-matches
}

@test "creates the chroot with mkarchroot, into a directory that doesn't exist yet" {
    build_repo
    [ "$status" -eq 0 ]
    grep -q "^mkarchroot -C .* $CHROOT base-devel$" "$STUB_LOG"
    [ -f "$CHROOT/.arch-chroot" ]
}

@test "the config pacstrap reads on the host has no [blinux]" {
    build_repo
    [ "$status" -eq 0 ]
    ! grep -q '^\[blinux\]' "$BATS_TEST_TMPDIR/mkarchroot.conf"
}

@test "[blinux] in the chroot points at the repository on the host" {
    # arch-nspawn bind-mounts file:// servers from the host at the same path.
    build_repo
    [ "$status" -eq 0 ]
    grep -A2 '^\[blinux\]' "$CHROOT/etc/pacman.conf" | grep -qx "Server = file://$REPO_DIR"
}

@test "[blinux] is in the chroot's pacman.conf once, and the file is stable over runs" {
    build_repo
    [ "$status" -eq 0 ]
    build_repo
    [ "$status" -eq 0 ]
    cp "$CHROOT/etc/pacman.conf" "$BATS_TEST_TMPDIR/second"
    build_repo
    [ "$status" -eq 0 ]
    [ "$(grep -c '^\[blinux\]' "$CHROOT/etc/pacman.conf")" -eq 1 ]
    diff "$BATS_TEST_TMPDIR/second" "$CHROOT/etc/pacman.conf"
    [ "$(grep -c '^mkarchroot' "$STUB_LOG")" -eq 1 ]
}

@test "a new REPO_DIR replaces the old [blinux] server, and keeps the other repos" {
    build_repo
    [ "$status" -eq 0 ]
    local repos_before
    repos_before="$(grep -c '^\[' "$CHROOT/etc/pacman.conf")"
    REPO_DIR="$BATS_TEST_TMPDIR/elsewhere" build_repo
    [ "$status" -eq 0 ]
    grep -A2 '^\[blinux\]' "$CHROOT/etc/pacman.conf" | grep -qx "Server = file://$BATS_TEST_TMPDIR/elsewhere"
    ! grep -qx "Server = file://$REPO_DIR" "$CHROOT/etc/pacman.conf"
    [ "$(grep -c '^\[' "$CHROOT/etc/pacman.conf")" -eq "$repos_before" ]
}

@test "a relative REPO_DIR becomes an absolute file:// URL" {
    cd "$BATS_TEST_TMPDIR"
    REPO_DIR=rel/x86_64 build_repo
    [ "$status" -eq 0 ]
    grep -qx "Server = file://$BATS_TEST_TMPDIR/rel/x86_64" "$CHROOT/etc/pacman.conf"
}

@test "a half-made chroot from an earlier failed run is removed and rebuilt" {
    # What the first make packages run left behind: root/ with only srv/.
    mkdir -p "$CHROOT/srv/blinux-repo"
    build_repo
    [ "$status" -eq 0 ]
    [[ "$output" == *"Removing incomplete chroot $CHROOT"* ]]
    grep -q '^mkarchroot' "$STUB_LOG"
    [ -f "$CHROOT/.arch-chroot" ]
}

@test "pacman is updated inside the chroot, and nothing is copied into it" {
    build_repo
    [ "$status" -eq 0 ]
    grep -q "^arch-nspawn $CHROOT pacman -Syu --noconfirm$" "$STUB_LOG"
    [ ! -e "$CHROOT/srv" ]
}

@test "chroot mode refuses to run without root" {
    stub_uid 1000
    build_repo
    [ "$status" -ne 0 ]
    [[ "$output" == *"chroot mode needs root"* ]]
    ! grep -q '^mkarchroot' "$STUB_LOG"
}
