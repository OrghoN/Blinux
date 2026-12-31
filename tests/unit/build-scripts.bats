#!/usr/bin/env bats
# The build helpers that don't need root.

load helpers

# makepkg --printsrcinfo for the PKGBUILD in $1. makepkg refuses to run as
# root, even for this, and CI's unit job runs as root: there, copy the
# directory somewhere nobody owns and run makepkg as nobody.
printsrcinfo() {
    if [[ $(id -u) -ne 0 ]]; then
        (cd "$1" && makepkg --printsrcinfo 2>/dev/null)
        return
    fi
    local tmp
    tmp="$(mktemp -d)"
    cp -a "$1/." "$tmp/"
    chown -R nobody "$tmp"
    (cd "$tmp" && runuser -u nobody -- makepkg --printsrcinfo 2>/dev/null)
    rm -rf "$tmp"
}

@test "aur-resolve strips version constraints" {
    run python3 -c "
import importlib.util, sys
spec = importlib.util.spec_from_file_location('r', '$REPO/scripts/aur-resolve.py')
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
assert m.strip_version('tcl=8.6.16-1') == 'tcl'
assert m.strip_version('python>=3') == 'python'
assert m.strip_version('clhep>=2.4.6.0') == 'clhep'
assert m.strip_version('zsh') == 'zsh'
print('ok')"
    [ "$output" = ok ]
}

@test "aur.lock lines are '<pkgbase> <version> <40-char commit>'" {
    run awk '!/^#/ && !($3 ~ /^[0-9a-f]{40}$/ && NF == 3) {print "bad: " $0; bad=1} END {exit bad}' \
        "$REPO/packages/aur.lock"
    [ "$status" -eq 0 ]
}

@test "blinux-meta matches packages/*.txt" {
    command -v pacman >/dev/null || skip "needs pacman to expand groups"
    run "$REPO/scripts/gen-meta.sh" --check
    [ "$status" -eq 0 ]
}

@test "every local PKGBUILD has an up-to-date .SRCINFO" {
    command -v makepkg >/dev/null || skip "needs makepkg"
    local d
    for d in "$REPO"/pkgbuilds/*/; do
        printsrcinfo "$d" | diff -q - "$d/.SRCINFO" >/dev/null ||
            { echo "stale .SRCINFO in $d"; return 1; }
    done
}

@test "pkgbuilds/ORDER lists every local package exactly once" {
    run bash -c "cd '$REPO/pkgbuilds' && diff <(ls -d */ | tr -d / | sort) <(grep -v '^#' ORDER | sort)"
    [ "$status" -eq 0 ]
}

@test "no array key has been split by shfmt into [a - b]" {
    # shfmt reads an unquoted [ml-cuda]= as arithmetic and rewrites it as
    # [ml - cuda]=. Hyphenated keys must be quoted: ["ml-cuda"]=.
    local files
    mapfile -t files < <(cd "$REPO" && git ls-files 'scripts/*' 'tools/*' 'tests/static/*' 'tests/packages/*' 'config/*')
    run bash -c 'cd "$1" && shift && grep -nE "^[[:space:]]*\[[A-Za-z0-9_]+( - [A-Za-z0-9_]+)+\]=" "$@"' _ "$REPO" "${files[@]}"
    [ "$status" -eq 1 ]
}

@test "geant4, lhapdf and fastjet-contrib stay out of the build" {
    # geant4 takes hours to build; lhapdf and fastjet-contrib download from
    # HepForge, which blocks unattended downloads. See packages/hep.txt.
    run bash -c "cd '$REPO' && grep -nwE 'geant4|lhapdf|fastjet-contrib|clhep' packages/*.txt packages/aur.lock pkgbuilds/*/PKGBUILD pkgbuilds/*/.SRCINFO | grep -v ':[0-9]*:#'"
    [ "$status" -eq 1 ]
}

@test "every packages/aur-patches directory names a package pinned in aur.lock" {
    local d
    for d in "$REPO"/packages/aur-patches/*/; do
        [ -d "$d" ] || continue
        awk '{print $1}' "$REPO/packages/aur.lock" | grep -qx "$(basename "$d")" ||
            { echo "no pinned package for $d"; return 1; }
    done
}

@test "every packages/source-mirrors.conf line names a package pinned in aur.lock" {
    local pkg file sum url n=0
    while read -r pkg file sum url; do
        [[ -z "$pkg" || "$pkg" == \#* ]] && continue
        grep -q "^$pkg " "$REPO/packages/aur.lock"
        [[ "$sum" =~ ^[0-9a-f]{128}$ && "$url" == https://*/"$file" ]]
        n=$((n + 1))
    done <"$REPO/packages/source-mirrors.conf"
    [ "$n" -gt 0 ]
}

@test "every script that is run directly is executable in git" {
    # scripts/build-iso.sh was committed as 644, so "sudo scripts/build-iso.sh"
    # (make iso, and CI's iso job) failed with "command not found".
    run bash -c "cd '$REPO' && git ls-files -s scripts tools/bin tests/static tests/packages |
        while read -r mode _ _ path; do
            head -c2 \"\$path\" | grep -q '#!' && [ \"\$mode\" != 100755 ] && echo \"\$path\"
        done; true"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "make test-iso and test-a11y stop when there is no ISO, instead of skipping every test" {
    cd "$REPO"
    run make --no-print-directory test-iso ISO= PYTEST=true
    [ "$status" -ne 0 ]
    [[ "$output" == *"no ISO to test"* ]]
    run make --no-print-directory test-a11y ISO="$BATS_TEST_TMPDIR/none.iso" PYTEST=true
    [ "$status" -ne 0 ]
    touch "$BATS_TEST_TMPDIR/blinux.iso"
    run make --no-print-directory test-iso ISO="$BATS_TEST_TMPDIR/blinux.iso" PYTEST=true
    [ "$status" -eq 0 ]
}

@test "make picks the newest ISO in out/" {
    mkdir -p "$BATS_TEST_TMPDIR/r/out"
    cp "$REPO/Makefile" "$BATS_TEST_TMPDIR/r/"
    touch -d '2026-01-02' "$BATS_TEST_TMPDIR/r/out/blinux-2026.01.02-x86_64.iso"
    touch -d '2026-01-01' "$BATS_TEST_TMPDIR/r/out/blinux-2026.01.01-x86_64.iso"
    touch -d '2026-01-03' "$BATS_TEST_TMPDIR/r/out/blinux-2025.12.31-x86_64.iso"
    run make --no-print-directory -C "$BATS_TEST_TMPDIR/r" test-iso PYTEST=echo
    [ "$status" -eq 0 ]
    [[ "$output" == *"--iso out/blinux-2025.12.31-x86_64.iso"* ]]
}

@test "every workflow job that builds packages checks out the full history" {
    # build-repo.sh numbers Blinux's own package versions from git history,
    # and stops in a shallow clone, actions/checkout's default.
    local f
    for f in "$REPO"/.github/workflows/*.yml; do
        run awk '
            /^jobs:/ { injobs = 1; next }
            injobs && /^  [A-Za-z0-9_-]+:/ { check(); job = $1; builds = deep = 0; next }
            injobs && /run:.*scripts\/build-repo\.sh/ { builds = 1 }
            injobs && /fetch-depth: 0/ { deep = 1 }
            function check() { if (builds && !deep) { print FILENAME ": " job; bad = 1 } }
            END { check(); exit bad }
        ' "$f"
        [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    done
}
