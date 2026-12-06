#!/usr/bin/env bash
# Layer 3: every installer choice must resolve (make packages-tests).
#
# For each graphics choice (open, nvidia, nvidia-cuda) and every subset of the
# optional stacks, ask pacman (dry run, -Sp) to resolve the base system plus
# what the installer would install, in the installer's order. Catches missing
# dependencies without downloading anything. -Sp doesn't check conflicts, so
# the resolved set is then checked for them: two packages where one conflicts
# with the other's name or with something it provides. Versioned conflicts
# (foo<2) are left to pacman. CUDA packages only get this check, since CI has
# no GPU.
#
# Needs root (pacman -Sy into a scratch database) and a built repo in
# repo/x86_64 (scripts/build-repo.sh).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REPO_DIR="$(realpath "${REPO_DIR:-$ROOT_DIR/repo/x86_64}")"
# shellcheck source=tools/lib/common.sh
source "$ROOT_DIR/tools/lib/common.sh"
# shellcheck source=tools/lib/drivers.sh
source "$ROOT_DIR/tools/lib/drivers.sh"
# shellcheck source=tools/lib/packages.sh
source "$ROOT_DIR/tools/lib/packages.sh"
# shellcheck source=tests/packages/keyring.sh
source "$ROOT_DIR/tests/packages/keyring.sh"

[[ $EUID -eq 0 ]] || die "needs root (pacman -Sy into a scratch database)"
[[ -f "$REPO_DIR/blinux.db.tar.zst" ]] || die "no repo in $REPO_DIR: run scripts/build-repo.sh"

work="$(mktemp -d)"
trap 'scratch_keyring_stop "$work/gnupg"; rm -rf "$work"' EXIT
conf="$work/pacman.conf"
# A config of its own, not a copy of the host's [options]: those can bring
# along repositories (or Includes) and a DownloadUser that can't write into
# this private scratch directory.
cat >"$conf" <<EOF
[options]
Architecture = auto
GPGDir = $work/gnupg
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

# Optional: CI tests the packages before it signs them. Once they're signed,
# every signature must verify against the Blinux key in keys/ (keyring.sh).
[blinux]
SigLevel = Optional
Server = file://$REPO_DIR
EOF
scratch_keyring "$work/gnupg"
mkdir -p "$work/db"
# --noconfirm: a signature by an unknown key must fail, not ask whether to
# import it (with no terminal, the question waited forever).
pacman -Sy --noconfirm --config "$conf" --dbpath "$work/db" >/dev/null </dev/null

# conflicts FILE: print "a conflicts with b" for each conflict between the
# packages named in FILE, one per line.
conflicts() {
    # shellcheck disable=SC2046 # one package name per word
    pacman -Si --config "$conf" --dbpath "$work/db" $(<"$1") | awk '
        /^[A-Z]/ { field = $1 }                 # other lines continue the last field
        /^Name / { name = $3; prov[name] = prov[name] " " name; next }
        /^(Provides|Conflicts With) / { sub(/^[^:]*: */, "") }
        field == "Provides" || field == "Conflicts" {
            for (i = 1; i <= NF; i++) {
                if ($i == "None") continue
                if (field == "Provides") { split($i, p, /[<>=]/); prov[p[1]] = prov[p[1]] " " name }
                else if ($i !~ /[<>=]/) conf[name] = conf[name] " " $i
            }
        }
        /^[A-Z]/ && field != "Provides" && field != "Conflicts" { field = "" }
        END {
            for (n in conf) {
                k = split(conf[n], c, " ")
                for (i = 1; i <= k; i++) {
                    m = split(prov[c[i]], who, " ")
                    for (j = 1; j <= m; j++) if (who[j] != n) print n " conflicts with " who[j]
                }
            }
        }' | sort -u
}

checks=0 failed=0
for graphics in open nvidia nvidia-cuda; do
    for ((mask = 0; mask < 1 << ${#STACKS[@]}; mask++)); do
        stacks=()
        for ((i = 0; i < ${#STACKS[@]}; i++)); do
            ((mask & (1 << i))) && stacks+=("${STACKS[i]}")
        done
        mapfile -t pkgs < <(
            base_targets
            read_list "$(list_file drivers-open)"
            network_packages "$graphics" "${stacks[@]}"
        )
        checks=$((checks + 1))
        if ! pacman -Sp --print-format '%n' --config "$conf" --dbpath "$work/db" "${pkgs[@]}" >"$work/out" 2>&1; then
            failed=$((failed + 1))
            echo "FAIL: graphics=$graphics stacks=[${stacks[*]}]" >&2
            grep -E '^(error|warning|:: )' "$work/out" | head -5 >&2
        elif conflicts "$work/out" >"$work/conflicts" && [[ -s "$work/conflicts" ]]; then
            failed=$((failed + 1))
            echo "FAIL: graphics=$graphics stacks=[${stacks[*]}]: conflicting packages" >&2
            head -5 "$work/conflicts" >&2
        fi
    done
done

echo "resolution matrix: $((checks - failed))/$checks combinations resolve"
((failed == 0))
