# Shared setup for the bats unit tests.

REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
FIXTURES="$REPO/tests/fixtures"
TOOLS="$REPO/tools/bin"
export LOG_FILE=/dev/null

# Stub commands that would touch the real system. Each stub logs its
# arguments to $STUB_LOG so tests can assert on them.
setup_stubs() {
    STUBS="$BATS_TEST_TMPDIR/stubs"
    STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
    export STUB_LOG
    mkdir -p "$STUBS"
    local cmd
    for cmd in "$@"; do
        printf '#!/bin/sh\necho "%s $*" >>"$STUB_LOG"\n' "$cmd" >"$STUBS/$cmd"
        chmod +x "$STUBS/$cmd"
    done
    PATH="$STUBS:$PATH"
}

# Make id -u report the given UID, for scripts that check for root. Call
# after setup_stubs. CI runs the unit tests as root, so a test that needs a
# normal user must say so.
stub_uid() {
    printf '#!/bin/sh\n[ "$1" = -u ] && { echo %s; exit 0; }\nexec /usr/bin/id "$@"\n' "$1" >"$STUBS/id"
    chmod +x "$STUBS/id"
}

# Load the tool libraries into the test's shell.
load_libs() {
    # shellcheck source=/dev/null
    source "$REPO/tools/lib/common.sh"
    # shellcheck source=/dev/null
    source "$REPO/tools/lib/detect.sh"
    # shellcheck source=/dev/null
    source "$REPO/tools/lib/drivers.sh"
    # shellcheck source=/dev/null
    source "$REPO/tools/lib/packages.sh"
}

# Run the installer in dry-run mode on an install fixture. The disks it sees
# are tests/fixtures/disks/CASE if there is one, else an empty disk, never the
# machine's own. DISKS=NAME picks another.
install_dry_run() {
    local disks="${DISKS:-$(basename "$1" .json)}"
    [[ -d "$FIXTURES/disks/$disks" ]] || disks=blank
    run env DRY_RUN=1 BLINUX_ONLINE="${ONLINE:-1}" BLINUX_OFFLINE="${OFFLINE:-0}" \
        OFFLINE_REPO="${OFFLINE_REPO:-/nonexistent}" MNT="${MNT:-/mnt}" \
        LSBLK_PARTS_FILE="$FIXTURES/disks/$disks/lsblk.json" SFDISK_DIR="$FIXTURES/disks/$disks" \
        "$TOOLS/blinux-install" --dry-run --config "$1"
}
