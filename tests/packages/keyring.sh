# shellcheck shell=bash
# Sourced by resolve-matrix.sh and smoke.sh. Needs ROOT_DIR.
#
# scratch_keyring DIR: make a pacman keyring in DIR that trusts Arch's keys
# and the Blinux key in keys/, the way an installed Blinux system does after
# blinux-keyring. A signed [blinux] is then checked for real (a package or
# database signed by any other key fails), and the host's own keyring is left
# alone: before this, these tests used the host's, which has no reason to
# know the Blinux key, so a signed repository failed with
# 'key "..." is unknown' (docs/keyring-failure.md).
#
# Point pacman at it with GPGDir = DIR, and call scratch_keyring_stop DIR
# before deleting DIR: pacman-key leaves a gpg-agent running in it.
scratch_keyring() {
    local gpgdir="$1" from="$1.keyrings" out
    mkdir -p "$from"
    cp /usr/share/pacman/keyrings/archlinux* "$from/"
    if [[ -f "$ROOT_DIR/keys/blinux.asc" ]]; then
        cp "$ROOT_DIR/keys/blinux.asc" "$from/blinux.gpg"
        cp "$ROOT_DIR/keys/blinux-trusted" "$from/blinux-trusted"
    fi
    if ! out="$(pacman-key --gpgdir "$gpgdir" --init 2>&1 &&
        pacman-key --gpgdir "$gpgdir" --populate-from "$from" --populate 2>&1)"; then
        printf '%s\n' "$out" >&2
        echo "error: couldn't set up a scratch pacman keyring in $gpgdir" >&2
        return 1
    fi
}

scratch_keyring_stop() {
    gpgconf --homedir "$1" --kill all 2>/dev/null || true
}
