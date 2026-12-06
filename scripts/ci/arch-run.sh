#!/usr/bin/env bash
# CI helper: run a command inside a privileged Arch Linux container with the
# repository mounted at /src. mkarchiso and devtools' clean chroots need
# --privileged, which a GitHub Actions `container:` job can't provide.
#
# Usage: scripts/ci/arch-run.sh "extra packages" command [args...]
set -euo pipefail

pkgs="$1"
shift
image="${ARCH_IMAGE:-archlinux:base-devel}"

# The signing keyring (GNUPGHOME, GPGKEY) stays outside: scripts/sign-repo.sh
# signs on the runner, where import-key.sh's gpg-agent holds the passphrase.
# Inside, makechrootpkg would hand GNUPGHOME to the build user to check
# source signatures with, and that user can't read it.
env_args=()
for var in SOURCE_DATE_EPOCH STRICT BUILD_USER; do
    [[ -n "${!var:-}" ]] && env_args+=(-e "$var")
done
mounts=(-v "$PWD:/src")
[[ -e /dev/kvm ]] && mounts+=(--device /dev/kvm)

# shellcheck disable=SC2016 # expanded inside the container
docker run --rm --privileged "${mounts[@]}" "${env_args[@]}" -w /src "$image" \
    bash -euo pipefail -c '
        pkgs="$1"; shift
        # shellcheck disable=SC2086
        pacman -Syu --noconfirm --needed git rsync $pkgs >/dev/null
        # systemd-nspawn (arch-nspawn, mkarchroot) needs the host to have a
        # machine ID, and the archlinux Docker image ships without one.
        [[ -s /etc/machine-id ]] || systemd-machine-id-setup >/dev/null
        # systemd-nspawn also asks PID 1, over D-Bus, for a scope to run in,
        # and there is no systemd in this container. --keep-unit skips that.
        # It cannot be combined with --slice, which arch-nspawn passes.
        cat >/usr/local/bin/systemd-nspawn <<"EOS"
#!/bin/bash
args=()
for a in "$@"; do [[ "$a" == --slice=* ]] || args+=("$a"); done
exec /usr/bin/systemd-nspawn --keep-unit "${args[@]}"
EOS
        chmod +x /usr/local/bin/systemd-nspawn
        id builder >/dev/null 2>&1 || useradd -m builder
        echo "builder ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/builder
        git config --global --add safe.directory /src
        mkdir -p /src/build /src/repo /src/out
        chown -R builder /src/build
        "$@"
    ' bash "$pkgs" "$@"
