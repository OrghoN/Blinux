# shellcheck shell=bash
# Hardware and environment detection for the Blinux installer and helpers.
#
# Every input can be replaced with a fixture file, so the unit tests can feed in
# recorded output from real machines:
#   LSPCI_FILE   output of `lspci -mm -nn`
#   CPUINFO_FILE /proc/cpuinfo
#   LSBLK_FILE   output of `lsblk -J -d -b -o NAME,PATH,SIZE,MODEL,TYPE,TRAN,RM,RO`
#   LSBLK_PARTS_FILE  output of `lsblk -J -b -o NAME,PATH,SIZE,FSTYPE,LABEL,PARTLABEL,PARTTYPE,TYPE`
#   SFDISK_DIR   a folder of `sfdisk --json DISK` outputs, one NAME.json per disk (vda.json)
#   EFI_DIR      /sys/firmware/efi (present on UEFI boots)

_lspci() {
    if [[ -n "${LSPCI_FILE:-}" ]]; then cat "$LSPCI_FILE"; else lspci -mm -nn; fi
}

# boot_mode: "uefi" or "bios"
boot_mode() {
    if [[ -d "${EFI_DIR:-/sys/firmware/efi}" ]]; then echo uefi; else echo bios; fi
}

# cpu_vendor: "intel", "amd" or "unknown"
cpu_vendor() {
    local vendor
    vendor="$(awk -F': *' '/^vendor_id/ {print $2; exit}' "${CPUINFO_FILE:-/proc/cpuinfo}")"
    case "$vendor" in
        GenuineIntel) echo intel ;;
        AuthenticAMD) echo amd ;;
        *) echo unknown ;;
    esac
}

# microcode_package VENDOR: package name, or nothing for unknown CPUs
microcode_package() {
    case "$1" in
        intel) echo intel-ucode ;;
        amd) echo amd-ucode ;;
    esac
}

# gpus: one line per display controller: "<vendor> <turing+|legacy|-> <description>"
#   vendor is intel, amd, nvidia or other. The second field only matters for
#   NVIDIA: nvidia-open supports Turing (2018) and newer.
gpus() {
    _lspci | awk '
        # lspci -mm -nn: slot "Class [cccc]" "Vendor [vvvv]" "Device [dddd]" ...
        {
            n = split($0, q, "\"")
            class = q[2]; vendor = q[4]; device = q[6]
            if (class !~ /\[03(00|02|80)\]$/) next
            vid = vendor; sub(/.*\[/, "", vid); sub(/\].*/, "", vid)
            name = vendor " " device
            gsub(/ \[[0-9a-f]{4}\]/, "", name)
            if (vid == "8086") v = "intel"
            else if (vid == "1002") v = "amd"
            else if (vid == "10de") v = "nvidia"
            else v = "other"
            gen = "-"
            if (v == "nvidia") gen = (device ~ /(^|[^A-Z])(TU|GA|AD|GH|GB)[0-9][0-9][0-9]/) ? "turing+" : "legacy"
            print v, gen, name
        }'
}

# has_gpu VENDOR [GEN]: true if a GPU from VENDOR (and generation) is present
has_gpu() {
    local vendor="$1" gen="${2:-}"
    gpus | awk -v v="$vendor" -v g="$gen" '$1 == v && (g == "" || $2 == g) {found = 1} END {exit !found}'
}

# suggested_graphics: "open" or "nvidia". Suggest the proprietary driver only
# when an NVIDIA GPU that nvidia-open supports is present.
suggested_graphics() {
    if has_gpu nvidia turing+; then echo nvidia; else echo open; fi
}

# needs_broadcom_wl: true if a Broadcom Wi-Fi card is present
needs_broadcom_wl() {
    _lspci | awk -F'"' '$2 ~ /\[0280\]$/ && $4 ~ /\[14e4\]$/ {found = 1} END {exit !found}'
}

# disks: one line per installable disk: "<path> <size bytes> <transport> <model>"
# Skips read-only devices, the live medium, loop devices and zram.
disks() {
    local json
    if [[ -n "${LSBLK_FILE:-}" ]]; then
        json="$(cat "$LSBLK_FILE")"
    else
        json="$(lsblk -J -d -b -o NAME,PATH,SIZE,MODEL,TYPE,TRAN,RM,RO)"
    fi
    local live="${LIVE_DEVICE:-}"
    if [[ -z "$live" && -z "${LSBLK_FILE:-}" ]]; then
        live="$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null | sed 's/[0-9]*$//; s/p$//')" || true
    fi
    jq -r --arg live "$live" '
        .blockdevices[]
        | select(.type == "disk")
        | select((.ro | tostring) != "true" and (.ro | tostring) != "1")
        | select(.path != $live)
        | select(.name | test("^(loop|zram|sr)") | not)
        | "\(.path) \(.size) \(.tran // "internal") \((.model // "unknown model") | gsub("\\s+$"; ""))"
    ' <<<"$json"
}

# human_size BYTES: "512 gigabytes" style, for reading aloud
human_size() {
    awk -v b="$1" 'BEGIN {
        split("bytes kilobytes megabytes gigabytes terabytes", u, " ")
        i = 1
        while (b >= 1000 && i < 5) { b /= 1000; i++ }
        printf (b >= 10 || i == 1) ? "%d %s\n" : "%.1f %s\n", b, u[i]
    }'
}

# partition_path DISK N: /dev/sda + 2 -> /dev/sda2, /dev/nvme0n1 + 2 -> /dev/nvme0n1p2
partition_path() {
    local disk="$1" n="$2"
    if [[ "$disk" =~ [0-9]$ ]]; then
        echo "${disk}p${n}"
    else
        echo "${disk}${n}"
    fi
}

# network_online: true if the Arch mirrors are reachable
network_online() {
    [[ "${BLINUX_OFFLINE:-0}" == 1 ]] && return 1
    [[ "${BLINUX_ONLINE:-0}" == 1 ]] && return 0
    curl -fsS --max-time 8 -o /dev/null https://archlinux.org/ 2>/dev/null
}

# ---------------------------------------------------------------- partitions
#
# For installing next to another system, or in place of one partition, and for
# a separate home partition. Sizes are in bytes, positions in sectors.

ESP_TYPE=c12a7328-f81f-11d2-ba4b-00a0c93ec93b
# GiB, for the system partition and a separate home partition. Used by
# install.sh and blinux-install.
# shellcheck disable=SC2034
MIN_ROOT_GIB=20
# shellcheck disable=SC2034
MIN_HOME_GIB=5
GIB=1073741824

_sfdisk_json() {
    if [[ -n "${SFDISK_DIR:-}" ]]; then
        cat "$SFDISK_DIR/$(basename "$1").json" 2>/dev/null || echo '{}'
    else
        sfdisk --json "$1" 2>/dev/null || echo '{}'
    fi
}

_lsblk_parts() {
    if [[ -n "${LSBLK_PARTS_FILE:-}" ]]; then
        cat "$LSBLK_PARTS_FILE"
    else
        lsblk -J -b -o NAME,PATH,SIZE,FSTYPE,LABEL,PARTLABEL,PARTTYPE,TYPE
    fi
}

# partition_table DISK: "gpt", "dos", or "none"
partition_table() {
    _sfdisk_json "$1" | jq -r '.partitiontable.label // "none"'
}

# sector_size DISK: bytes per logical sector
sector_size() {
    _sfdisk_json "$1" | jq -r '.partitiontable.sectorsize // 512'
}

# free_regions DISK: one line per free region of at least 1 GiB, largest
# first: "<first sector> <last sector> <bytes>". The first sector is rounded
# up to a 1 MiB boundary, as partitioning tools do.
free_regions() {
    _sfdisk_json "$1" | jq -r '
        .partitiontable // empty
        | select(.label == "gpt") as $t
        | ($t.sectorsize // 512) as $ss
        | (1048576 / $ss) as $align
        | ([$t.partitions[]? | {s: .start, e: (.start + .size - 1)}] | sort_by(.s)) as $parts
        | (reduce $parts[] as $p ({prev: ($t.firstlba - 1), gaps: []};
              .gaps += [{s: (.prev + 1), e: ($p.s - 1)}] | .prev = ([.prev, $p.e] | max))) as $r
        | [($r.gaps + [{s: ($r.prev + 1), e: $t.lastlba}])[]
           | .s = ((((.s + $align - 1) / $align) | floor) * $align)
           | select((.e - .s + 1) * $ss >= 1073741824)
           | .bytes = (.e - .s + 1) * $ss]
        | sort_by(-.bytes)[]
        | "\(.s) \(.e) \(.bytes)"'
}

# partition_extent DISK PART: "<first sector> <last sector> <number>" of PART
partition_extent() {
    _sfdisk_json "$1" | jq -r --arg node "$2" --arg disk "$1" '
        .partitiontable.partitions[]? | select(.node == $node)
        | "\(.start) \(.start + .size - 1) \(.node | ltrimstr($disk) | ltrimstr("p"))"'
}

# used_partition_numbers DISK: one partition number per line
used_partition_numbers() {
    _sfdisk_json "$1" | jq -r --arg disk "$1" '
        .partitiontable.partitions[]? | .node | ltrimstr($disk) | ltrimstr("p")'
}

# esp_partition DISK: the disk's EFI system partition, if it has one
esp_partition() {
    _sfdisk_json "$1" | jq -r --arg esp "$ESP_TYPE" '
        [.partitiontable.partitions[]? | select((.type | ascii_downcase) == $esp) | .node][0] // empty'
}

# disk_partitions DISK: one line per partition on DISK, tab-separated:
# "<path>\t<bytes>\t<fstype>\t<label>\t<parttype>". Empty fields are "-".
disk_partitions() {
    _lsblk_parts | jq -r --arg disk "$1" '
        .blockdevices[] | select(.path == $disk) | .children[]? | select(.type == "part")
        | [.path, .size, (.fstype // "-"), (.label // .partlabel // "-"), (.parttype // "-")]
        | map(tostring) | join("\t")'
}

# all_partitions: like disk_partitions, for every disk
all_partitions() {
    _lsblk_parts | jq -r '
        .blockdevices[] | select(.type == "disk") | .children[]? | select(.type == "part")
        | [.path, .size, (.fstype // "-"), (.label // .partlabel // "-"), (.parttype // "-")]
        | map(tostring) | join("\t")'
}

# partition_fstype PART: the file system lsblk sees on PART, or "-"
partition_fstype() {
    _lsblk_parts | jq -r --arg part "$1" '
        [.. | objects | select(.path? == $part) | .fstype // "-"][0] // "-"'
}

# disk_bytes DISK: the disk's size, or nothing if it isn't known
disk_bytes() {
    _lsblk_parts | jq -r --arg disk "$1" '[.blockdevices[] | select(.path == $disk) | .size][0] // empty'
}

# partition_disk_of PART: the whole disk PART is on
partition_disk_of() {
    _lsblk_parts | jq -r --arg part "$1" '
        [.blockdevices[] | select(.type == "disk") | select(any(.children[]?; .path == $part)) | .path][0] // empty'
}

# describe_partition "<path>\t<bytes>\t<fstype>\t<label>\t<parttype>": for reading aloud
describe_partition() {
    local path size fs label type text
    IFS=$'\t' read -r path size fs label type <<<"$1"
    text="$path, $(human_size "$size")"
    case "$fs" in
        ntfs) text+=", Windows file system" ;;
        vfat) text+=", FAT file system" ;;
        crypto_LUKS) text+=", encrypted" ;;
        -) text+=", no file system found" ;;
        *) text+=", $fs" ;;
    esac
    [[ "${type,,}" == "$ESP_TYPE" ]] && text+=", EFI system partition"
    [[ "$label" != - ]] && text+=", named $label"
    printf '%s\n' "$text"
}

# gib BYTES: whole GiB, rounded down
gib() {
    echo $(($1 / GIB))
}
