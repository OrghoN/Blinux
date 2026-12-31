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
    # Tests that stage this repository's own packages don't depend on its
    # history: CI's unit job has a shallow clone. The versioning tests below
    # turn it back on, in a git repository of their own.
    export SOURCE_VERSIONS=0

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

@test "the chroot doesn't check [blinux]'s signatures, which its keyring can't" {
    # The chroot's keyring has Arch's keys only. A signed repository stopped
    # pacman -Sy with 'key ... is unknown' (docs/keyring-failure.md).
    build_repo
    [ "$status" -eq 0 ]
    grep -A2 '^\[blinux\]' "$CHROOT/etc/pacman.conf" | grep -qx "SigLevel = Never"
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
    grep -q "^arch-nspawn $CHROOT pacman -Syu --noconfirm " "$STUB_LOG"
    [ ! -e "$CHROOT/srv" ]
}

@test "the chroot has gcc-libs, which gfortran needs and nothing else brings in" {
    # Without libquadmath, anything linked with gfortran's libraries stopped
    # at 'cannot find -lquadmath' (docs/nightly-fastjet-failure.md).
    build_repo
    [ "$status" -eq 0 ]
    grep -q "^arch-nspawn $CHROOT pacman -Syu --noconfirm --needed gcc-libs$" "$STUB_LOG"
}

@test "chroot mode refuses to run without root" {
    stub_uid 1000
    build_repo
    [ "$status" -ne 0 ]
    [[ "$output" == *"chroot mode needs root"* ]]
    ! grep -q '^mkarchroot' "$STUB_LOG"
}

# Builds: --only blinux-tools, a local package, with makepkg, runuser, chown
# and makechrootpkg stubbed. MAKEPKG_LIST is what makepkg --packagelist
# prints; MAKEPKG_FAIL=1 makes it fail, as it does in a directory the build
# user can't write to.
stub_build() {
    export BUILD_USER="$(id -un)"
    setup_stubs chown
    cat >"$STUBS/runuser" <<'EOF'
#!/bin/sh
echo "runuser $*" >>"$STUB_LOG"
while [ "$1" != -- ]; do shift; done
shift
exec "$@"
EOF
    cat >"$STUBS/makepkg" <<'EOF'
#!/bin/sh
echo "makepkg $*" >>"$STUB_LOG"
[ "${MAKEPKG_FAIL:-0}" = 1 ] && { echo "==> ERROR: can't write here" >&2; exit 1; }
[ -n "${MAKEPKG_LIST:-}" ] && echo "$MAKEPKG_LIST"
exit 0
EOF
    cat >"$STUBS/makechrootpkg" <<'EOF'
#!/bin/sh
echo "makechrootpkg $*" >>"$STUB_LOG"
: >"$MAKEPKG_LIST"
EOF
    chmod +x "$STUBS/runuser" "$STUBS/makepkg" "$STUBS/makechrootpkg"
}

build_tools() {
    run "$REPO/scripts/build-repo.sh" --only blinux-tools
}

@test "a failing makepkg --packagelist stops the build, not 'up to date'" {
    stub_build
    MAKEPKG_FAIL=1 build_tools
    [ "$status" -ne 0 ]
    [[ "$output" == *"makepkg --packagelist failed"* ]]
    [[ "$output" != *"up to date"* ]]
    [[ "$output" != *"Repository ready"* ]]
    ! grep -q '^makechrootpkg' "$STUB_LOG"
}

@test "an empty package list stops the build, not 'up to date'" {
    stub_build
    MAKEPKG_LIST= build_tools
    [ "$status" -ne 0 ]
    [[ "$output" == *"listed no packages"* ]]
    [[ "$output" != *"up to date"* ]]
}

@test "the build user owns the package directory before makepkg runs" {
    stub_build
    MAKEPKG_LIST="$BUILD_DIR/pkgs/blinux-tools/blinux-tools-0.1.0-1-any.pkg.tar.zst" build_tools
    [ "$status" -eq 0 ]
    local chown_line makepkg_line
    chown_line="$(grep -n "^chown -R $BUILD_USER $BUILD_DIR/pkgs/blinux-tools" "$STUB_LOG" | cut -d: -f1)"
    makepkg_line="$(grep -n '^makepkg --packagelist' "$STUB_LOG" | head -1 | cut -d: -f1)"
    [ -n "$chown_line" ] && [ -n "$makepkg_line" ]
    [ "$chown_line" -lt "$makepkg_line" ]
}

@test "a package already in the repository is up to date and not rebuilt" {
    stub_build
    mkdir -p "$REPO_DIR"
    : >"$REPO_DIR/blinux-tools-0.1.0-1-any.pkg.tar.zst"
    MAKEPKG_LIST="$BUILD_DIR/pkgs/blinux-tools/blinux-tools-0.1.0-1-any.pkg.tar.zst" build_tools
    [ "$status" -eq 0 ]
    [[ "$output" == *"blinux-tools is up to date"* ]]
    ! grep -q '^makechrootpkg' "$STUB_LOG"
}

@test "a package missing from the repository is built and added to it" {
    stub_build
    MAKEPKG_LIST="$BUILD_DIR/pkgs/blinux-tools/blinux-tools-0.1.0-1-any.pkg.tar.zst" build_tools
    [ "$status" -eq 0 ]
    [[ "$output" == *"Building blinux-tools"* ]]
    grep -q "^makechrootpkg -c -U $BUILD_USER -r $BUILD_DIR/chroot" "$STUB_LOG"
    [ -f "$REPO_DIR/blinux-tools-0.1.0-1-any.pkg.tar.zst" ]
    grep -q "^repo-add -q -R $REPO_DIR/blinux.db.tar.zst $REPO_DIR/blinux-tools-0.1.0-1-any.pkg.tar.zst$" "$STUB_LOG"
}

@test "a build drops the signatures it makes stale, and keeps the others" {
    # A signed repository (fetched from a release, or signed locally) with one
    # package rebuilt: repo-add rewrites the databases, so their signatures
    # and the rebuilt package's no longer match. pacman rejects a signature
    # that doesn't match, so they go until sign-repo.sh signs again.
    stub_build
    mkdir -p "$REPO_DIR"
    local f
    for f in blinux.db.tar.zst blinux.files.tar.zst blinux-tools-0.1.0-1-any.pkg.tar.zst other-1-1-any.pkg.tar.zst; do
        : >"$REPO_DIR/$f.sig"
    done
    ln -s blinux.db.tar.zst.sig "$REPO_DIR/blinux.db.sig"
    ln -s blinux.files.tar.zst.sig "$REPO_DIR/blinux.files.sig"
    MAKEPKG_LIST="$BUILD_DIR/pkgs/blinux-tools/blinux-tools-0.1.0-1-any.pkg.tar.zst" \
        run "$REPO/scripts/build-repo.sh" --only blinux-tools --force
    [ "$status" -eq 0 ]
    [ -f "$REPO_DIR/blinux-tools-0.1.0-1-any.pkg.tar.zst" ]
    [ ! -e "$REPO_DIR/blinux-tools-0.1.0-1-any.pkg.tar.zst.sig" ]
    for f in blinux.db blinux.files blinux.db.tar.zst blinux.files.tar.zst; do
        [ ! -e "$REPO_DIR/$f.sig" ] && [ ! -L "$REPO_DIR/$f.sig" ]
    done
    [ -f "$REPO_DIR/other-1-1-any.pkg.tar.zst.sig" ]
}

# build-repo.sh in a tree of its own with one local package, fakepkg, whose
# .SRCINFO lists the given validpgpkeys. gpg is stubbed: GPG_KNOWN lists the
# keys it already has.
fake_tree() {
    T="$BATS_TEST_TMPDIR/tree"
    mkdir -p "$T/scripts" "$T/pkgbuilds/fakepkg" "$T/packages"
    cp "$REPO/scripts/build-repo.sh" "$T/scripts/"
    : >"$T/packages/aur.lock"
    echo fakepkg >"$T/pkgbuilds/ORDER"
    : >"$T/pkgbuilds/fakepkg/PKGBUILD"
    {
        echo "pkgbase = fakepkg"
        local k
        for k in "$@"; do printf '\tvalidpgpkeys = %s\n' "$k"; done
        echo
        echo "pkgname = fakepkg"
    } >"$T/pkgbuilds/fakepkg/.SRCINFO"
    stub_build
    export MAKEPKG_LIST="$BUILD_DIR/pkgs/fakepkg/fakepkg-1-1-any.pkg.tar.zst"
    cat >"$STUBS/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >>"$STUB_LOG"
while [ "$1" != gpg ]; do shift; done
exec "$@"
EOF
    cat >"$STUBS/gpg" <<'EOF'
#!/bin/sh
echo "gpg $*" >>"$STUB_LOG"
case " $* " in
    *" --list-keys "*) for k in $GPG_KNOWN; do case " $* " in *" $k "*) exit 0 ;; esac; done; exit 2 ;;
esac
exit 0
EOF
    chmod +x "$STUBS/sudo" "$STUBS/gpg"
}

build_fake() {
    run "$T/scripts/build-repo.sh"
}

@test "a source signing key is fetched for the build user before the build" {
    fake_tree 70CDE487C45540307F86972BE2FD58BF20485F50
    build_fake
    [ "$status" -eq 0 ]
    grep -q "^sudo -u $BUILD_USER --preserve-env=GNUPGHOME gpg --batch --keyserver hkps://keyserver.ubuntu.com --recv-keys 70CDE487C45540307F86972BE2FD58BF20485F50$" "$STUB_LOG"
    local fetch build
    fetch="$(grep -n 'recv-keys' "$STUB_LOG" | head -1 | cut -d: -f1)"
    build="$(grep -n '^makechrootpkg' "$STUB_LOG" | cut -d: -f1)"
    [ "$fetch" -lt "$build" ]
}

@test "a key the package ships in keys/pgp is imported from there, not fetched" {
    fake_tree AAAA1111
    mkdir -p "$T/pkgbuilds/fakepkg/keys/pgp"
    : >"$T/pkgbuilds/fakepkg/keys/pgp/AAAA1111.asc"
    build_fake
    [ "$status" -eq 0 ]
    grep -q "gpg --batch --import $BUILD_DIR/pkgs/fakepkg/keys/pgp/AAAA1111.asc$" "$STUB_LOG"
    ! grep -q 'recv-keys' "$STUB_LOG"
}

@test "keys the build user already has are not fetched again, the rest are" {
    GPG_KNOWN="AAAA1111" fake_tree AAAA1111 BBBB2222
    GPG_KNOWN="AAAA1111" build_fake
    [ "$status" -eq 0 ]
    ! grep -q 'recv-keys AAAA1111' "$STUB_LOG"
    grep -q 'recv-keys BBBB2222' "$STUB_LOG"
}

@test "a package without validpgpkeys needs no gpg at all" {
    fake_tree
    build_fake
    [ "$status" -eq 0 ]
    ! grep -q '^gpg' "$STUB_LOG"
}

@test "a key that can't be fetched stops the build" {
    fake_tree CCCC3333
    printf '#!/bin/sh\necho "gpg $*" >>"$STUB_LOG"\nexit 2\n' >"$STUBS/gpg"
    build_fake
    [ "$status" -ne 0 ]
    ! grep -q '^makechrootpkg' "$STUB_LOG"
}

# An AUR package base, fakeaur, served from a local git repository through
# AUR_URL, pinned in the fake tree's aur.lock. Patches go in
# $T/packages/aur-patches/fakeaur/.
fake_aur() {
    fake_tree
    local aur="$BATS_TEST_TMPDIR/aur/fakeaur.git"
    mkdir -p "$aur"
    git -C "$aur" init -q
    printf 'pkgname=fakeaur\npkgver=1\npkgrel=1\nbuild() {\n  make\n}\n' >"$aur/PKGBUILD"
    printf 'pkgbase = fakeaur\n\npkgname = fakeaur\n' >"$aur/.SRCINFO"
    git -C "$aur" add -A
    git -C "$aur" -c user.name=t -c user.email=t@t commit -qm pin
    echo "fakeaur 1-1 $(git -C "$aur" rev-parse HEAD)" >"$T/packages/aur.lock"
    export AUR_URL="$BATS_TEST_TMPDIR/aur"
    export MAKEPKG_LIST="$BUILD_DIR/aur/fakeaur/fakeaur-1-1-x86_64.pkg.tar.zst"
    # makechrootpkg records the PKGBUILD it was given.
    cat >"$STUBS/makechrootpkg" <<'EOF'
#!/bin/sh
echo "makechrootpkg $*" >>"$STUB_LOG"
cp PKGBUILD "$BATS_TEST_TMPDIR/built-PKGBUILD"
: >"$MAKEPKG_LIST"
EOF
    chmod +x "$STUBS/makechrootpkg"
    mkdir -p "$T/packages/aur-patches/fakeaur"
}

add_patch() {
    cat >"$T/packages/aur-patches/fakeaur/$1" <<'EOF'
--- a/PKGBUILD
+++ b/PKGBUILD
@@ -2,5 +2,5 @@
 pkgver=1
 pkgrel=1
 build() {
-  make
+  make BLINUX_PATCHED=1
 }
EOF
}

build_aur() {
    run "$T/scripts/build-repo.sh" --only fakeaur
}

@test "an AUR package's patch from packages/aur-patches is applied before the build" {
    fake_aur
    add_patch 0001-test.patch
    build_aur
    [ "$status" -eq 0 ]
    [[ "$output" == *"Patching fakeaur with 0001-test.patch"* ]]
    grep -q 'make BLINUX_PATCHED=1' "$BATS_TEST_TMPDIR/built-PKGBUILD"
}

@test "a second run applies the patch again, on a fresh checkout" {
    fake_aur
    add_patch 0001-test.patch
    build_aur
    [ "$status" -eq 0 ]
    rm -rf "$REPO_DIR"
    build_aur
    [ "$status" -eq 0 ]
    [ "$(grep -c 'BLINUX_PATCHED' "$BATS_TEST_TMPDIR/built-PKGBUILD")" -eq 1 ]
}

@test "a patch that no longer applies stops the build" {
    fake_aur
    add_patch 0001-test.patch
    sed -i 's/^-  make$/-  ninja/' "$T/packages/aur-patches/fakeaur/0001-test.patch"
    build_aur
    [ "$status" -ne 0 ]
    [[ "$output" == *"0001-test.patch no longer applies to fakeaur"* ]]
    ! grep -q '^makechrootpkg' "$STUB_LOG"
}

@test "an AUR package's downloads are kept outside its directory, for the next build" {
    fake_aur
    cat >"$STUBS/makechrootpkg" <<'EOF'
#!/bin/sh
echo "SRCDEST=$SRCDEST" >>"$STUB_LOG"
[ -d "$SRCDEST" ] || exit 1
[ -f "$SRCDEST/fakeaur-1.tar.gz" ] && echo "source kept" >>"$STUB_LOG"
: >"$SRCDEST/fakeaur-1.tar.gz"
: >"$MAKEPKG_LIST"
EOF
    build_aur
    [ "$status" -eq 0 ]
    grep -qx "SRCDEST=$BUILD_DIR/sources" "$STUB_LOG"
    ! grep -q 'source kept' "$STUB_LOG"
    # The next night: a new checkout and a new repository, the same downloads.
    rm -rf "$REPO_DIR" "$BUILD_DIR/aur"
    build_aur
    [ "$status" -eq 0 ]
    grep -q 'source kept' "$STUB_LOG"
}

# fakeaur with a source that packages/source-mirrors.conf also lists. curl is
# stubbed: it writes MIRROR_SERVES, or fails if that's empty. What the build
# finds in SRCDEST is logged.
fake_mirror() {
    fake_aur
    local aur="$BATS_TEST_TMPDIR/aur/fakeaur.git"
    printf 'pkgbase = fakeaur\n\tsource = http://upstream.invalid/fakeaur-1.tar.gz\n\npkgname = fakeaur\n' >"$aur/.SRCINFO"
    git -C "$aur" -c user.name=t -c user.email=t@t commit -qam source
    echo "fakeaur 1-1 $(git -C "$aur" rev-parse HEAD)" >"$T/packages/aur.lock"
    echo "fakeaur fakeaur-1.tar.gz $(printf good | sha512sum | cut -d' ' -f1) https://mirror.invalid/fakeaur-1.tar.gz" \
        >"$T/packages/source-mirrors.conf"
    cat >"$STUBS/curl" <<'EOF'
#!/bin/sh
echo "curl $*" >>"$STUB_LOG"
[ -n "$MIRROR_SERVES" ] || exit 28
while [ "$1" != -o ]; do shift; done
printf %s "$MIRROR_SERVES" >"$2"
EOF
    cat >"$STUBS/makechrootpkg" <<'EOF'
#!/bin/sh
echo "sources: $(ls "$SRCDEST")" >>"$STUB_LOG"
: >"$MAKEPKG_LIST"
EOF
    chmod +x "$STUBS/curl"
}

@test "a source with a mirror is fetched from there, once" {
    fake_mirror
    MIRROR_SERVES=good build_aur
    [ "$status" -eq 0 ]
    grep -qx "sources: fakeaur-1.tar.gz" "$STUB_LOG"
    rm -rf "$REPO_DIR"
    MIRROR_SERVES=good build_aur
    [ "$status" -eq 0 ]
    [ "$(grep -c '^curl' "$STUB_LOG")" -eq 1 ]
}

@test "a mirror that fails, or serves another file, leaves the download to makepkg" {
    fake_mirror
    local serves
    for serves in "" bad; do
        rm -rf "$REPO_DIR"
        MIRROR_SERVES="$serves" build_aur
        [ "$status" -eq 0 ]
        [[ "$output" == *"makepkg will try upstream"* ]]
    done
    [ "$(grep -cx 'sources: ' "$STUB_LOG")" -eq 2 ]
}

@test "Blinux's own packages keep their sources in their own directory" {
    stub_build
    cat >"$STUBS/makechrootpkg" <<'EOF'
#!/bin/sh
echo "SRCDEST=${SRCDEST-unset}" >>"$STUB_LOG"
: >"$MAKEPKG_LIST"
EOF
    unset SRCDEST
    MAKEPKG_LIST="$BUILD_DIR/pkgs/blinux-tools/blinux-tools-0.1.0-1-any.pkg.tar.zst" build_tools
    [ "$status" -eq 0 ]
    grep -qx "SRCDEST=unset" "$STUB_LOG"
}

@test "an AUR package without patches is built as pinned" {
    fake_aur
    build_aur
    [ "$status" -eq 0 ]
    [[ "$output" != *"Patching"* ]]
    grep -qx '  make' "$BATS_TEST_TMPDIR/built-PKGBUILD"
}

# fake_tree as a git repository with one commit, its package renamed to
# $FAKE (default blinux-fake: only blinux-* packages are numbered), at pkgver=1.
fake_git_tree() {
    fake_tree
    FAKE="${FAKE:-blinux-fake}"
    if [[ "$FAKE" != fakepkg ]]; then
        mv "$T/pkgbuilds/fakepkg" "$T/pkgbuilds/$FAKE"
        echo "$FAKE" >"$T/pkgbuilds/ORDER"
        sed -i "s/fakepkg/$FAKE/" "$T/pkgbuilds/$FAKE/.SRCINFO"
        export MAKEPKG_LIST="$BUILD_DIR/pkgs/$FAKE/$FAKE-1-1-any.pkg.tar.zst"
    fi
    echo 'pkgver=1' >"$T/pkgbuilds/$FAKE/PKGBUILD"
    echo readme >"$T/README"
    git -C "$T" init -q
    tree_commit "first"
    export SOURCE_VERSIONS=1
}

tree_commit() {
    git -C "$T" add -A
    git -C "$T" -c user.name=t -c user.email=t@t commit -qm "$1"
}

staged_version() {
    sed -n 's/^pkgver=//p' "$BUILD_DIR/pkgs/$FAKE/PKGBUILD"
}

@test "a local package's version counts the commits that touched its sources" {
    fake_git_tree
    build_fake
    [ "$status" -eq 0 ]
    [ "$(staged_version)" = 1.1 ]
    echo '# a change' >>"$T/pkgbuilds/$FAKE/PKGBUILD"
    tree_commit "change the package"
    build_fake
    [ "$(staged_version)" = 1.2 ]
    # The source keeps its own pkgver; only the staged copy is numbered.
    grep -qx 'pkgver=1' "$T/pkgbuilds/$FAKE/PKGBUILD"
}

@test "a commit that doesn't touch a package's sources leaves its version alone" {
    fake_git_tree
    echo more >>"$T/README"
    tree_commit "unrelated"
    build_fake
    [ "$status" -eq 0 ]
    [ "$(staged_version)" = 1.1 ]
}

@test "uncommitted changes add the time, which sorts between two commits" {
    fake_git_tree
    echo '# not committed yet' >>"$T/pkgbuilds/$FAKE/PKGBUILD"
    build_fake
    [ "$status" -eq 0 ]
    local v
    v="$(staged_version)"
    [[ "$v" =~ ^1\.1\.[0-9]{10}$ ]]
    [ "$(vercmp "$v" 1.1)" -eq 1 ]
    [ "$(vercmp 1.2 "$v")" -eq 1 ]
}

@test "a shallow clone stops the build instead of numbering versions wrongly" {
    fake_git_tree
    echo '# 2' >>"$T/pkgbuilds/$FAKE/PKGBUILD"
    tree_commit second
    local shallow="$BATS_TEST_TMPDIR/shallow"
    git clone -q --depth 1 "file://$T" "$shallow"
    T="$shallow"
    build_fake
    [ "$status" -ne 0 ]
    [[ "$output" == *"a shallow clone can't number Blinux's package versions"* ]]
    ! grep -q '^makechrootpkg' "$STUB_LOG"
}

@test "SOURCE_VERSIONS=0, or no git checkout, keeps the PKGBUILD's pkgver" {
    fake_git_tree
    SOURCE_VERSIONS=0 build_fake
    [ "$status" -eq 0 ]
    [ "$(staged_version)" = 1 ]
    rm -rf "$T/.git"
    build_fake
    [ "$status" -eq 0 ]
    [ "$(staged_version)" = 1 ]
}

@test "a package with an upstream version, not named blinux-*, keeps its pkgver" {
    # emacspeak 60.0 became 60.0.2, and its source URL, built from pkgver,
    # was a 404.
    FAKE=fakepkg
    fake_git_tree
    echo '# a change' >>"$T/pkgbuilds/fakepkg/PKGBUILD"
    tree_commit "change fakepkg"
    build_fake
    [ "$status" -eq 0 ]
    [ "$(staged_version)" = 1 ]
}
