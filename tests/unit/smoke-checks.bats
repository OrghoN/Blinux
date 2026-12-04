#!/usr/bin/env bats
# The per-package checks in tests/packages/smoke.sh. Running smoke.sh needs
# root, pacstrap and a built repository, so these tests take its CHECK
# strings and run what they can against the repository's own tools.

load helpers

# Print the check for package $1, as smoke.sh defines it.
smoke_check() {
    local -A CHECK
    eval "$(sed -n '/^declare -A CHECK=(/,/^)$/p' "$REPO/tests/packages/smoke.sh" | sed '1s/^declare -A //')"
    [[ -n "${CHECK[$1]:-}" ]] || return 1
    printf '%s\n' "${CHECK[$1]}"
}

@test "no smoke check pipes a command into grep -q" {
    # Under pipefail that fails whenever the writer prints after the match:
    # grep has exited, so the writer dies of SIGPIPE (141). It failed
    # blinux-tools' check on its first run (docs/smoke-test-failure.md).
    run grep -nE '\|[[:space:]]*grep[[:space:]]+-[a-zA-Z]*q' \
        <(sed -n '/^declare -A CHECK=(/,/^)$/p' "$REPO/tests/packages/smoke.sh")
    [ "$status" -eq 1 ]
}

@test "the blinux-tools check passes against tools/bin, as smoke.sh runs it" {
    setup_stubs blinux-drivers
    local check
    check="$(smoke_check blinux-tools)"
    check="${check//\/usr\/share\/blinux\/smoke.json/$FIXTURES/install/minimal.json}"
    PATH="$STUBS:$TOOLS:$PATH" DRY_RUN=1 BLINUX_ONLINE=1 BLINUX_OFFLINE=0 \
        OFFLINE_REPO=/nonexistent run bash -euo pipefail -c "$check"
    [ "$status" -eq 0 ]
    grep -qx 'blinux-drivers --status' "$STUB_LOG"
}

@test "the package tests write their own pacman.conf, never a copy of the host's" {
    # CI's container sets NoExtract = etc/pacman.conf, and a copied config
    # passed that on, so roots installed by smoke.sh had no pacman.conf.
    local f
    for f in smoke.sh resolve-matrix.sh; do
        ! grep -nE '(cp|cat|<)[[:space:]]+/etc/pacman\.conf' "$REPO/tests/packages/$f"
        grep -q '^\[options\]$' "$REPO/tests/packages/$f"
    done
}
