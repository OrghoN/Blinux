#!/usr/bin/env bash
# Build the [blinux] package repository.
#
# Builds, in order:
#   1. AUR packages pinned in packages/aur.lock (dependencies first)
#   2. Blinux's own packages, in the order listed in pkgbuilds/ORDER
# and adds them to repo/x86_64/blinux.db.
#
# Usage:
#   sudo scripts/build-repo.sh [--mode chroot|nodeps] [--only PKG...] [--force]
#
# It doesn't sign anything: scripts/sign-repo.sh does that afterwards, as the
# key's owner. Root's gpg would need the key, and the build user checks source
# signatures with its own keyring, which must not be the signing one.
#
# Modes:
#   chroot  (default) clean-chroot builds with devtools. Needs root and devtools.
#           This is what CI and releases use.
#   nodeps  makepkg -d on the host, skipping dependency checks. Only useful for
#           data-only packages (blinux-config, blinux-tools, blinux-meta) when
#           testing packaging without root.
#
# Environment:
#   REPO_DIR     output directory (default: repo/x86_64)
#   BUILD_DIR    scratch directory (default: build)
#   SOURCE_DIR   where AUR packages' source downloads are kept between builds
#                (default: BUILD_DIR/sources)
#   BUILD_USER   unprivileged user for builds when running as root (default: builder,
#                or $SUDO_USER when run through sudo)
#   AUR_URL      where AUR package bases are cloned from (default: https://aur.archlinux.org)
#   SOURCE_VERSIONS  0 keeps Blinux's own packages at their PKGBUILD's pkgver
#                instead of numbering them from git history (default: 1)
#   PGP_KEYSERVER  where to fetch source signing keys that a package doesn't ship
#                (default: hkps://keyserver.ubuntu.com)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="${REPO_DIR:-$ROOT/repo/x86_64}"
BUILD_DIR="${BUILD_DIR:-$ROOT/build}"
CHROOT_DIR="$BUILD_DIR/chroot"
SOURCE_DIR="${SOURCE_DIR:-$BUILD_DIR/sources}"
REPO_NAME=blinux
AUR_URL="${AUR_URL:-https://aur.archlinux.org}"
SOURCE_VERSIONS="${SOURCE_VERSIONS:-1}"
PGP_KEYSERVER="${PGP_KEYSERVER:-hkps://keyserver.ubuntu.com}"
MODE=chroot
FORCE=0
ONLY=()

usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; }

while (($#)); do
    case "$1" in
        --mode)
            MODE="$2"
            shift 2
            ;;
        --only)
            shift
            while (($#)) && [[ "$1" != --* ]]; do
                ONLY+=("$1")
                shift
            done
            ;;
        --force)
            FORCE=1
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

log() { printf '==> %s\n' "$*"; }
die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

wanted() {
    # True if PKG should be built given --only.
    local pkg="$1"
    ((${#ONLY[@]} == 0)) && return 0
    local o
    for o in "${ONLY[@]}"; do [[ "$o" == "$pkg" ]] && return 0; done
    return 1
}

is_root() {
    # id -u rather than $EUID, so unit tests can stand in a stub id.
    [[ $(id -u) -eq 0 ]]
}

build_user() {
    if [[ -n "${BUILD_USER:-}" ]]; then
        echo "$BUILD_USER"
    elif [[ -n "${SUDO_USER:-}" ]]; then
        echo "$SUDO_USER"
    else
        echo builder
    fi
}

as_user() {
    # makepkg refuses to run as root, even for --packagelist.
    if is_root; then
        runuser -u "$(build_user)" -- "$@"
    else
        "$@"
    fi
}

ensure_repo() {
    mkdir -p "$REPO_DIR"
    REPO_DIR="$(cd "$REPO_DIR" && pwd)" # absolute: it becomes a file:// URL
    if [[ ! -f "$REPO_DIR/$REPO_NAME.db.tar.zst" ]]; then
        log "Creating empty $REPO_NAME database"
        repo-add -q "$REPO_DIR/$REPO_NAME.db.tar.zst"
    fi
}

ensure_chroot() {
    is_root || die "chroot mode needs root (run with sudo)"
    command -v mkarchroot >/dev/null || die "install devtools: pacman -S devtools"
    local base_conf=/usr/share/devtools/pacman.conf.d/extra.conf
    [[ -f "$base_conf" ]] || base_conf=/etc/pacman.conf
    local root="$CHROOT_DIR/root"
    mkdir -p "$CHROOT_DIR"

    # mkarchroot refuses a directory that exists, and writes .arch-chroot only
    # once pacstrap has succeeded: without that file, root/ is a leftover.
    if [[ ! -f "$root/.arch-chroot" ]]; then
        if [[ -e "$root" ]]; then
            log "Removing incomplete chroot $root"
            rm -rf --one-file-system "$root"
        fi
        log "Creating clean chroot in $root"
        mkarchroot -C "$base_conf" "$root" base-devel
    fi

    # [blinux] points at the repository on the host: devtools' arch-nspawn
    # bind-mounts every file:// server of the chroot's pacman.conf at the same
    # path. It is added only after mkarchroot, so that an empty or missing
    # repository can't break pacstrap, and rewritten on every run, in case
    # REPO_DIR has changed. SigLevel = Never: once the repository is signed
    # (a later run, or CI seeding from a release), the chroot's keyring
    # doesn't know the Blinux key, and pacman -Sy stopped at the database
    # signature (docs/keyring-failure.md). These are the packages this script
    # built, or fetched from Blinux's own release; the tests check signatures.
    local conf="$root/etc/pacman.conf"
    awk -v sect="[$REPO_NAME]" '
        $0 == sect { skip = 1; next }
        /^\[/ { skip = 0 }
        !skip
    ' "$conf" | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}' >"$conf.new" # and trailing blank lines
    printf '\n[%s]\nSigLevel = Never\nServer = file://%s\n' \
        "$REPO_NAME" "$REPO_DIR" >>"$conf.new"
    mv "$conf.new" "$conf"
    sync_chroot_repo
}

sync_chroot_repo() {
    # arch-nspawn bind-mounts REPO_DIR, so pacman sees new packages at once.
    #
    # gcc-libs, by name: gfortran links every program with -lquadmath, but
    # gcc-fortran doesn't depend on libquadmath. base-devel used to bring it
    # in through gc, until gc 8.2.12-2 (24 December 2026) dropped gcc-libs,
    # and fastjet stopped linking (docs/nightly-fastjet-failure.md).
    [[ "$MODE" == chroot ]] || return 0
    arch-nspawn "$CHROOT_DIR/root" pacman -Syu --noconfirm --needed gcc-libs >/dev/null
}

stage_local() {
    # Copy pkgbuilds/PKG to the build dir, adding repo trees some packages need.
    # Prints the directory; everything else goes to stderr.
    local pkg="$1" dest="$BUILD_DIR/pkgs/$1" sources=("pkgbuilds/$1") base version
    rm -rf "$dest"
    mkdir -p "$dest"
    cp -a "$ROOT/pkgbuilds/$pkg/." "$dest/"
    case "$pkg" in
        blinux-tools)
            mkdir -p "$dest/files"
            cp -a "$ROOT/tools" "$ROOT/packages" "$dest/files/"
            sources+=(tools packages)
            ;;
        blinux-config)
            cp -a "$ROOT/config" "$dest/files"
            sources+=(config)
            ;;
        blinux-keyring)
            cp -a "$ROOT/keys" "$dest/files"
            sources+=(keys)
            ;;
    esac
    # Only Blinux's own packages: emacspeak and aster-math carry their upstream
    # version, which their source URLs are built from.
    base="$(sed -n 's/^pkgver=//p' "$dest/PKGBUILD")"
    if [[ "$pkg" == blinux-* && -n "$base" ]]; then
        version="$(source_version "$base" "${sources[@]}")" || exit 1
        sed -i "s/^pkgver=.*/pkgver=$version/" "$dest/PKGBUILD"
    fi
    echo "$dest"
}

source_version() {
    # The pkgver for one of Blinux's own packages: the PKGBUILD's pkgver, then
    # the number of commits that touched its sources (0.1.0.37), then the time
    # if they have uncommitted changes (0.1.0.37.1764860000, which sorts
    # between .37 and .38). Its version used to stay 0.1.0 while tools/ or
    # config/ changed, so the repository's copy counted as up to date, and a
    # same-named rebuild would clash with pacman's cached copy.
    # --no-optional-locks: run as root, git status mustn't rewrite .git/index.
    local base="$1" git=(git --no-optional-locks -c safe.directory="$ROOT" -C "$ROOT") count
    shift
    if ((! SOURCE_VERSIONS)) || ! "${git[@]}" rev-parse --git-dir >/dev/null 2>&1; then
        echo "$base"
        return
    fi
    [[ "$("${git[@]}" rev-parse --is-shallow-repository)" == false ]] ||
        die "a shallow clone can't number Blinux's package versions: run git fetch --unshallow (in CI: fetch-depth: 0)"
    count="$("${git[@]}" rev-list --count HEAD -- "$@")"
    if [[ -n "$("${git[@]}" status --porcelain -- "$@")" ]]; then
        echo "$base.$count.$(date +%s)"
    else
        echo "$base.$count"
    fi
}

stage_aur() {
    # Clone an AUR package base at its pinned commit, then apply Blinux's own
    # patches for it, packages/aur-patches/<pkgbase>/*.patch, in name order.
    # Prints the directory; everything else goes to stderr.
    local base="$1" commit="$2" dest="$BUILD_DIR/aur/$1" patch
    if [[ ! -d "$dest/.git" ]]; then
        rm -rf "$dest"
        git clone -q "$AUR_URL/$base.git" "$dest" >&2
    fi
    git -C "$dest" fetch -q origin >&2
    # -f drops the patches an earlier run applied, so they apply afresh.
    git -C "$dest" checkout -q -f --detach "$commit" >&2
    for patch in "$ROOT/packages/aur-patches/$base"/*.patch; do
        [[ -f "$patch" ]] || continue
        log "Patching $base with $(basename "$patch")" >&2
        git -C "$dest" apply "$patch" >&2 ||
            die "$(basename "$patch") no longer applies to $base at $commit: update or remove it"
    done
    echo "$dest"
}

package_list() {
    # Packages makepkg would produce, minus -debug packages (debug builds are
    # optional and never produced for arch=any). Fails rather than print
    # nothing: an empty list would make every package look built.
    local out
    out="$(cd "$1" && as_user makepkg --packagelist)" ||
        die "makepkg --packagelist failed in $1"
    out="$(grep -v -- '-debug-' <<<"$out" || true)"
    [[ -n "$out" ]] || die "makepkg --packagelist listed no packages in $1"
    printf '%s\n' "$out"
}

already_built() {
    local dir="$1" list f
    ((FORCE)) && return 1
    # package_list dies in a subshell, and set -e is off in an if condition,
    # so pass its failure on by hand.
    list="$(package_list "$dir")" || exit 1
    while read -r f; do
        [[ -f "$REPO_DIR/$(basename "$f")" ]] || return 1
    done <<<"$list"
    return 0
}

user_gpg() {
    # gpg with the keyring makepkg checks source signatures against: the
    # build user's, reached the way makechrootpkg runs makepkg --verifysource.
    if is_root; then
        sudo -u "$(build_user)" --preserve-env=GNUPGHOME gpg --batch "$@"
    else
        gpg --batch "$@"
    fi
}

import_pgp_keys() {
    # Import the keys a package's sources are signed with (validpgpkeys), so
    # makepkg can verify them: from the package's keys/pgp/, where AUR
    # packages keep them, or else from a keyserver.
    local dir="$1" key
    [[ -f "$dir/.SRCINFO" ]] || return 0
    while read -r key; do
        user_gpg --list-keys "$key" >/dev/null 2>&1 && continue
        if [[ -f "$dir/keys/pgp/$key.asc" ]]; then
            log "Importing PGP key $key from $(basename "$dir")/keys/pgp"
            user_gpg --import "$dir/keys/pgp/$key.asc"
        else
            log "Fetching PGP key $key from $PGP_KEYSERVER"
            user_gpg --keyserver "$PGP_KEYSERVER" --recv-keys "$key"
        fi
    done < <(awk -F' = ' '$1 ~ /^[[:space:]]*validpgpkeys$/ {print $2}' "$dir/.SRCINFO")
}

fetch_from_mirror() {
    # Download a package's sources from packages/source-mirrors.conf into
    # SOURCE_DIR, unless they're there already. Only a file whose checksum
    # matches is kept. Never fatal: makepkg fetches what's missing upstream.
    local dir="$1" base pkg file sum url part
    base="$(basename "$dir")"
    [[ -f "$ROOT/packages/source-mirrors.conf" && -f "$dir/.SRCINFO" ]] || return 0
    while read -r pkg file sum url; do
        [[ "$pkg" == "$base" && ! -f "$SOURCE_DIR/$file" ]] || continue
        grep -q "^[[:space:]]*source = .*/$file\$" "$dir/.SRCINFO" || continue
        part="$SOURCE_DIR/$file.mirror"
        log "Fetching $file from $url"
        if as_user curl -fsSL --connect-timeout 20 --max-time 300 --retry 2 -o "$part" "$url" &&
            sha512sum --status -c <<<"$sum  $part"; then
            as_user mv "$part" "$SOURCE_DIR/$file"
        else
            log "No good copy of $file there: makepkg will try upstream"
            rm -f "$part"
        fi
    done <"$ROOT/packages/source-mirrors.conf"
}

build_dir() {
    # AUR packages skip their own test suites (--nocheck): their checkdepends
    # form cycles. Blinux's packages always run check().
    local dir="$1" user extra=() env=()
    user="$(build_user)"
    if [[ "$dir" == "$BUILD_DIR/aur/"* ]]; then
        extra=(--nocheck)
        # Downloads outlive the package's directory, so CI can keep them from
        # one night to the next: fastjet.fr often doesn't answer. makepkg
        # checks a kept file against the PKGBUILD's checksum like a new one.
        mkdir -p "$SOURCE_DIR"
        if is_root; then chown "$user" "$SOURCE_DIR"; fi
        env=(SRCDEST="$SOURCE_DIR")
    fi
    # The build user owns the directory before makepkg runs as that user at
    # all: even makepkg --packagelist needs to write there.
    if is_root; then chown -R "$user" "$dir"; fi
    if already_built "$dir"; then
        log "$(basename "$dir") is up to date"
        return 0
    fi
    log "Building $(basename "$dir")"
    import_pgp_keys "$dir"
    [[ "$dir" == "$BUILD_DIR/aur/"* ]] && fetch_from_mirror "$dir"
    case "$MODE" in
        chroot)
            (cd "$dir" && env "${env[@]}" makechrootpkg -c -U "$user" -r "$CHROOT_DIR" -- --noconfirm "${extra[@]}")
            ;;
        nodeps)
            (cd "$dir" && as_user makepkg -d -f --noconfirm)
            ;;
        *) die "unknown mode $MODE" ;;
    esac
    add_to_repo "$dir"
}

add_to_repo() {
    local dir="$1" list f pkgs=()
    list="$(package_list "$dir")" || exit 1
    while read -r f; do
        [[ -f "$f" ]] || die "expected package not built: $f"
        cp -f "$f" "$REPO_DIR/"
        pkgs+=("$REPO_DIR/$(basename "$f")")
        # A rebuild with the same file name (--force) leaves the old
        # signature, which no longer matches.
        rm -f "$REPO_DIR/$(basename "$f").sig"
    done <<<"$list"
    repo-add -q -R "$REPO_DIR/$REPO_NAME.db.tar.zst" "${pkgs[@]}"
    # repo-add rewrote the databases, so their signatures are stale: pacman
    # would reject them as corrupted. scripts/sign-repo.sh signs them again;
    # until then the repository is honestly unsigned.
    rm -f "$REPO_DIR/$REPO_NAME".{db,files}{,.tar.zst}.sig
    sync_chroot_repo
}

main() {
    ensure_repo
    [[ "$MODE" == chroot ]] && ensure_chroot

    if [[ "$MODE" == chroot ]]; then
        local base _version commit dir
        while read -r base _version commit; do
            [[ -z "$base" || "$base" == \#* ]] && continue
            wanted "$base" || continue
            # Not build_dir "$(stage_aur ...)": set -e ignores a failure there.
            dir="$(stage_aur "$base" "$commit")" || exit 1
            build_dir "$dir"
        done <"$ROOT/packages/aur.lock"
    else
        log "nodeps mode: skipping AUR packages"
    fi

    local pkg dir
    while read -r pkg; do
        [[ -z "$pkg" || "$pkg" == \#* ]] && continue
        wanted "$pkg" || continue
        if [[ "$pkg" == blinux-keyring && ! -f "$ROOT/keys/blinux.asc" ]]; then
            log "Skipping blinux-keyring: keys/blinux.asc doesn't exist yet (see keys/README.md)"
            continue
        fi
        if [[ "$MODE" == nodeps ]] && [[ "$pkg" != blinux-* ]]; then
            log "nodeps mode: skipping $pkg (has real build dependencies)"
            continue
        fi
        dir="$(stage_local "$pkg")" || exit 1
        build_dir "$dir"
    done <"$ROOT/pkgbuilds/ORDER"

    log "Repository ready in $REPO_DIR"
}

main
