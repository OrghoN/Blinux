# shellcheck shell=bash
# The installation steps. blinux-install collects answers (interactively or
# from --config) into one JSON config, then runs install_system.
#
# Long-running commands send their output to $LOG_FILE instead of the screen:
# thousands of pacman lines read out by speakup would bury what matters. A
# short spoken line marks each step, a "still working" line repeats every
# minute, and on failure the last lines of the log are read out.

MNT="${MNT:-/mnt}"
OFFLINE_REPO="${OFFLINE_REPO:-/opt/blinux/offline-repo}"
BLINUX_SERVER="${BLINUX_SERVER:-https://github.com/OrghoN/Blinux/releases/download/repo}"
STEP=0
STEPS=11

# ---------------------------------------------------------------- config

# cfg KEY [DEFAULT]: read a value from the loaded config (jq path syntax).
cfg() {
    local value
    value="$(jq -r "$1 // empty" <<<"$CONFIG")"
    printf '%s\n' "${value:-${2:-}}"
}

# load_config FILE|-: read, validate and normalise the install config.
load_config() {
    CONFIG="$(jq -c . "$1")" || die "the config is not valid JSON: $1"
    validate_config
}

validate_config() {
    local disk graphics user host stacks
    disk="$(cfg .disk)"
    [[ -n "$disk" ]] || die "config: disk is required"
    user="$(cfg .username)"
    [[ "$user" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || die "config: username must be lowercase letters, digits, - or _"
    [[ "$user" != root ]] || die "config: username can't be root"
    [[ -n "$(cfg .password)" ]] || die "config: password is required"
    host="$(cfg .hostname blinux)"
    [[ "$host" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] || die "config: invalid hostname"
    if [[ "$(cfg .encrypt false)" == true ]]; then
        [[ -n "$(cfg .passphrase)" ]] || die "config: encrypt is true but passphrase is missing"
    fi
    graphics="$(cfg .graphics open)"
    mapfile -t stacks < <(jq -r '.stacks // [] | .[]' <<<"$CONFIG")
    validate_choices "$graphics" "${stacks[@]}"
    case "$(cfg .firmware auto)" in auto | uefi | bios) ;; *) die "config: firmware must be auto, uefi or bios" ;; esac
    case "$(cfg .microcode auto)" in auto | intel | amd | none) ;; *) die "config: microcode must be auto, intel, amd or none" ;; esac
    local layout
    layout="$(cfg .layout erase)"
    case "$layout" in
        erase) ;;
        free-space | partition)
            [[ "$(cfg .firmware auto)" != bios ]] || die "config: layout $layout needs UEFI, not BIOS"
            ;;
        *) die "config: layout must be erase, free-space or partition" ;;
    esac
    if [[ "$layout" == partition ]]; then
        [[ "$(cfg .partition)" == /dev/* ]] || die "config: layout partition needs partition, such as /dev/sda3"
    fi
    [[ -z "$(cfg .free_start)" || "$(cfg .free_start)" =~ ^[0-9]+$ ]] || die "config: free_start must be a sector number"
    case "$(cfg .home.mode same)" in
        same) ;;
        new)
            local size
            size="$(cfg .home.root_size_gib)"
            if [[ -n "$size" ]]; then
                if [[ ! "$size" =~ ^[0-9]+$ ]] || ((size < MIN_ROOT_GIB)); then
                    die "config: home.root_size_gib must be a whole number of at least $MIN_ROOT_GIB"
                fi
            fi
            ;;
        existing)
            [[ "$(cfg .home.partition)" == /dev/* ]] || die "config: home mode existing needs home.partition, such as /dev/sda4"
            [[ "$(cfg .home.partition)" != "$(cfg .partition)" ]] ||
                die "config: home.partition can't be the partition Blinux replaces"
            ;;
        *) die "config: home.mode must be same, new or existing" ;;
    esac
}

# ---------------------------------------------------------------- narration

step() {
    STEP=$((STEP + 1))
    say "Step $STEP of $STEPS: $*"
}

# quiet CMD...: run CMD with its output going to the log. While it runs, say
# "Still working" every HEARTBEAT seconds. On failure, read out the log tail.
quiet() {
    {
        printf '+'
        printf ' %q' "$@"
        printf '\n'
    } >>"$LOG_FILE"
    if [[ "$DRY_RUN" == 1 ]]; then
        printf 'DRY-RUN:'
        printf ' %q' "$@"
        printf '\n'
        return 0
    fi
    "$@" >>"$LOG_FILE" 2>&1 &
    local pid=$! waited=0 status=0
    while kill -0 "$pid" 2>/dev/null; do
        sleep 1
        waited=$((waited + 1))
        if ((waited % ${HEARTBEAT:-60} == 0)); then
            say "Still working, $((waited / 60)) minutes so far."
        fi
    done
    wait "$pid" || status=$?
    if ((status != 0)); then
        say "That step failed. The last lines of the log say:"
        tail -n 5 "$LOG_FILE"
        say "The full log is in $LOG_FILE."
        return "$status"
    fi
}

in_target() {
    quiet arch-chroot "$MNT" "$@"
}

# ---------------------------------------------------------------- steps

resolve_firmware() {
    FIRMWARE="$(cfg .firmware auto)"
    [[ "$FIRMWARE" == auto ]] && FIRMWARE="$(boot_mode)"
    MICROCODE="$(cfg .microcode auto)"
    [[ "$MICROCODE" == auto ]] && MICROCODE="$(cpu_vendor)"
    MICROCODE_PKG="$(microcode_package "$MICROCODE")"
}

# default_root_gib GIB: the system partition's size when home gets its own,
# out of GIB for both: 100 GiB when there's plenty, otherwise half.
default_root_gib() {
    local total="$1" root
    if ((total >= 150)); then root=100; else root=$((total / 2)); fi
    ((root >= MIN_ROOT_GIB)) || root=$MIN_ROOT_GIB
    echo "$root"
}

# free_partition_numbers DISK [FREED]: unused GPT partition numbers, lowest
# first. FREED is a number about to be deleted, so it counts as unused.
free_partition_numbers() {
    local disk="$1" freed="${2:-}" used n
    used=" $(used_partition_numbers "$disk" | tr '\n' ' ') "
    for ((n = 1; n <= 128; n++)); do
        if [[ "$used" != *" $n "* || "$n" == "$freed" ]]; then echo "$n"; fi
    done
}

# check_sizes GIB: Blinux has GIB for the system and home. Sets ROOT_GIB when
# home gets a partition of its own. Empty GIB (size unknown) skips the checks.
check_sizes() {
    local total="$1"
    ROOT_GIB=""
    if [[ "$HOME_MODE" == new ]]; then
        ROOT_GIB="$(cfg .home.root_size_gib)"
        if [[ -z "$ROOT_GIB" ]]; then
            [[ -n "$total" ]] || die "home.root_size_gib is needed: the size of $DISK isn't known"
            ROOT_GIB="$(default_root_gib "$total")"
        fi
        [[ -z "$total" ]] || ((total - ROOT_GIB >= MIN_HOME_GIB)) ||
            die "There isn't room for a $ROOT_GIB gigabyte system partition and a home partition of at least $MIN_HOME_GIB gigabytes: Blinux has $total gigabytes."
    elif [[ -n "$total" ]]; then
        ((total >= MIN_ROOT_GIB)) ||
            die "Blinux needs at least $MIN_ROOT_GIB gigabytes, and has only $total here."
    fi
}

# plan_layout: work out every partition before anything is changed, and stop
# with nothing changed if the plan can't work.
plan_layout() {
    LAYOUT="$(cfg .layout erase)"
    DISK="$(cfg .disk)"
    HOME_MODE="$(cfg .home.mode same)"
    HOME_KEEP=false
    HOME_PART=""
    HOME_FS=""
    HOME_MAPPED=0
    EFI_PART=""
    WINDOWS=0
    ROOT_GIB=""
    CRYPTTAB=()
    if [[ "$HOME_MODE" == existing ]]; then
        HOME_PART="$(cfg .home.partition)"
        HOME_KEEP="$(cfg .home.keep true)"
    fi

    if [[ "$LAYOUT" == erase ]]; then
        local bytes
        bytes="$(disk_bytes "$DISK")"
        check_sizes "${bytes:+$(($(gib "$bytes") - 2))}"
        if [[ -n "$HOME_PART" && "$(partition_disk_of "$HOME_PART")" == "$DISK" ]]; then
            die "The home partition $HOME_PART is on $DISK, which would be erased."
        fi
    else
        plan_partitions
    fi
    [[ "$HOME_MODE" == existing ]] && plan_existing_home
    return 0
}

# plan_partitions: for installing in free space, or in place of a partition.
# Sets REGION_FIRST/REGION_LAST (sectors), SECTOR, DELETE_NUM and NUMS.
plan_partitions() {
    [[ "$FIRMWARE" == uefi ]] ||
        die "Installing next to another system needs UEFI. Start the install medium in UEFI mode, or install on a whole disk."
    [[ "$(partition_table "$DISK")" == gpt ]] ||
        die "$DISK has no GPT partition table, so Blinux can only go on it by erasing the whole disk."
    SECTOR="$(sector_size "$DISK")"
    DELETE_NUM=""
    local first last num
    if [[ "$LAYOUT" == free-space ]]; then
        local want line
        want="$(cfg .free_start)"
        while read -r first last _; do
            if [[ -z "$want" ]] || ((want >= first && want <= last)); then
                line="$first $last"
                break
            fi
        done < <(free_regions "$DISK")
        [[ -n "${line:-}" ]] || die "$DISK has no free space of at least 1 gigabyte${want:+ at sector $want}."
        read -r REGION_FIRST REGION_LAST <<<"$line"
    else
        OLD_PART="$(cfg .partition)"
        read -r first last num < <(partition_extent "$DISK" "$OLD_PART") ||
            die "$OLD_PART isn't a partition on $DISK."
        [[ "$OLD_PART" != "$(esp_partition "$DISK")" ]] ||
            die "$OLD_PART is the EFI system partition, which other systems need to start. Choose another partition."
        local align=$((1048576 / SECTOR))
        REGION_FIRST=$(((first + align - 1) / align * align))
        REGION_LAST="$last"
        DELETE_NUM="$num"
    fi
    EFI_PART="$(esp_partition "$DISK")"
    mapfile -t NUMS < <(free_partition_numbers "$DISK" "$DELETE_NUM")
    ((${#NUMS[@]} >= 3)) || die "$DISK has no room in its partition table for Blinux's partitions."
    # One gigabyte goes to /boot: a new EFI system partition, or a boot
    # partition next to the one the other system already uses.
    check_sizes $(((REGION_LAST - REGION_FIRST + 1) * SECTOR / GIB - 1))
}

# plan_existing_home: check that the chosen home partition can be used, and
# unlock it if it's encrypted. Unlocking changes nothing on the disk.
plan_existing_home() {
    local disk fs
    disk="$(partition_disk_of "$HOME_PART")"
    [[ -n "$disk" ]] || die "$HOME_PART isn't a partition on any disk here."
    [[ "$HOME_PART" != "$(esp_partition "$disk")" ]] ||
        die "$HOME_PART is an EFI system partition, and can't hold home folders."
    [[ "$HOME_KEEP" == true ]] || return 0
    fs="$(partition_fstype "$HOME_PART")"
    case "$fs" in
        ext4 | btrfs | xfs) HOME_FS="$fs" ;;
        crypto_LUKS)
            local pass
            pass="$(cfg .home.passphrase)"
            [[ -n "$pass" ]] || die "$HOME_PART is encrypted: its passphrase is needed to keep its files."
            if [[ "$DRY_RUN" == 1 ]]; then
                runcmd cryptsetup open --key-file=- "$HOME_PART" blinuxhome
                HOME_FS=ext4
            else
                printf '+ cryptsetup open %q blinuxhome\n' "$HOME_PART" >>"$LOG_FILE"
                printf '%s' "$pass" | cryptsetup open --key-file=- "$HOME_PART" blinuxhome >>"$LOG_FILE" 2>&1 ||
                    die "That passphrase didn't unlock $HOME_PART. Nothing was changed."
                HOME_FS="$(blkid -s TYPE -o value /dev/mapper/blinuxhome || true)"
            fi
            HOME_MAPPED=1
            case "$HOME_FS" in
                ext4 | btrfs | xfs) ;;
                *)
                    runcmd cryptsetup close blinuxhome
                    die "The encrypted partition $HOME_PART holds ${HOME_FS:-no file system Blinux knows}. A home partition must be ext4, btrfs or xfs."
                    ;;
            esac
            ;;
        *) die "$HOME_PART has ${fs/#-/no file system}. To keep its files, a home partition must be ext4, btrfs or xfs, or encrypted with LUKS and holding one of those." ;;
    esac
}

partition_disk() {
    if [[ "$LAYOUT" != erase ]]; then
        add_partitions
        return
    fi
    local disk="$DISK" home=() root_end=0
    [[ -z "$ROOT_GIB" ]] || root_end="+${ROOT_GIB}G"
    step "erasing and partitioning $disk."
    quiet wipefs --all --force "$disk"
    quiet sgdisk --zap-all "$disk"
    if [[ "$FIRMWARE" == uefi ]]; then
        if [[ "$HOME_MODE" == new ]]; then
            home=(-n3:0:0 -t3:8302 -c3:blinux-home)
            HOME_PART="$(partition_path "$disk" 3)"
        fi
        quiet sgdisk -n1:0:+1G -t1:ef00 -c1:EFI -n2:0:"$root_end" \
            -t2:8304 -c2:blinux "${home[@]}" "$disk"
        BOOT_PART="$(partition_path "$disk" 1)"
        ROOT_PART="$(partition_path "$disk" 2)"
    else
        if [[ "$HOME_MODE" == new ]]; then
            home=(-n4:0:0 -t4:8302 -c4:blinux-home)
            HOME_PART="$(partition_path "$disk" 4)"
        fi
        quiet sgdisk -n1:0:+1M -t1:ef02 -c1:bios -n2:0:+1G -t2:8300 -c2:boot \
            -n3:0:"$root_end" -t3:8304 -c3:blinux "${home[@]}" "$disk"
        BOOT_PART="$(partition_path "$disk" 2)"
        ROOT_PART="$(partition_path "$disk" 3)"
    fi
    quiet partprobe "$disk"
    runcmd udevadm settle
}

# add_partitions: Blinux's partitions in the planned region, leaving every
# other partition on the disk as it was.
add_partitions() {
    local disk="$DISK" gib=$((GIB / SECTOR)) next="$REGION_FIRST" args=() b r h new=()
    if [[ "$LAYOUT" == partition ]]; then
        step "replacing $OLD_PART with Blinux's partitions. The rest of $disk stays as it is."
        quiet wipefs --all --force "$OLD_PART"
        quiet sgdisk -d "$DELETE_NUM" "$disk"
    else
        step "making Blinux's partitions in the free space on $disk. The rest of the disk stays as it is."
    fi
    b="${NUMS[0]}" r="${NUMS[1]}" h="${NUMS[2]}"
    if [[ -n "$EFI_PART" ]]; then
        # Share the other system's EFI system partition, mounted at /efi; the
        # kernels go on a boot partition of Blinux's own, which systemd-boot
        # also reads, so a small Windows ESP doesn't fill up.
        args+=(-n "$b:$next:$((next + gib - 1))" -t "$b:ea00" -c "$b:blinux-boot")
    else
        args+=(-n "$b:$next:$((next + gib - 1))" -t "$b:ef00" -c "$b:EFI")
    fi
    next=$((next + gib))
    if [[ "$HOME_MODE" == new ]]; then
        args+=(-n "$r:$next:$((next + ROOT_GIB * gib - 1))" -t "$r:8304" -c "$r:blinux")
        next=$((next + ROOT_GIB * gib))
        args+=(-n "$h:$next:$REGION_LAST" -t "$h:8302" -c "$h:blinux-home")
        HOME_PART="$(partition_path "$disk" "$h")"
        new+=("$HOME_PART")
    else
        args+=(-n "$r:$next:$REGION_LAST" -t "$r:8304" -c "$r:blinux")
    fi
    quiet sgdisk "${args[@]}" "$disk"
    BOOT_PART="$(partition_path "$disk" "$b")"
    ROOT_PART="$(partition_path "$disk" "$r")"
    quiet partprobe "$disk"
    runcmd udevadm settle
    # Old data in that space can leave signatures that confuse blkid.
    local p
    for p in "$BOOT_PART" "$ROOT_PART" "${new[@]}"; do quiet wipefs --all --force "$p"; done
}

format_and_mount() {
    step "formatting and mounting."
    ROOT_DEV="$ROOT_PART"
    if [[ "$(cfg .encrypt false)" == true ]]; then
        say "Setting up disk encryption."
        local pass
        pass="$(cfg .passphrase)"
        if [[ "$DRY_RUN" == 1 ]]; then
            runcmd cryptsetup luksFormat --type luks2 --batch-mode --key-file=- "$ROOT_PART"
            runcmd cryptsetup open --key-file=- "$ROOT_PART" blinuxroot
        else
            # Not through quiet(): background jobs get /dev/null as stdin, and
            # the passphrase has to reach cryptsetup on stdin.
            printf '+ cryptsetup luksFormat %q\n' "$ROOT_PART" >>"$LOG_FILE"
            printf '%s' "$pass" | cryptsetup luksFormat --type luks2 --batch-mode --key-file=- "$ROOT_PART" >>"$LOG_FILE" 2>&1 ||
                die "Setting up encryption failed. See $LOG_FILE."
            printf '%s' "$pass" | cryptsetup open --key-file=- "$ROOT_PART" blinuxroot >>"$LOG_FILE" 2>&1 ||
                die "Unlocking the new encrypted disk failed. See $LOG_FILE."
        fi
        ROOT_DEV=/dev/mapper/blinuxroot
    fi
    quiet mkfs.ext4 -F -L blinux "$ROOT_DEV"
    if [[ "$FIRMWARE" == uefi ]]; then
        if [[ -n "$EFI_PART" ]]; then
            quiet mkfs.fat -F 32 -n BOOT "$BOOT_PART"
        else
            quiet mkfs.fat -F 32 -n EFI "$BOOT_PART"
        fi
    else
        quiet mkfs.ext4 -F -L boot "$BOOT_PART"
    fi
    runcmd mount "$ROOT_DEV" "$MNT"
    runcmd mount --mkdir "$BOOT_PART" "$MNT/boot"
    [[ -z "$EFI_PART" ]] || runcmd mount --mkdir "$EFI_PART" "$MNT/efi"
    setup_home
}

# luks_with_passphrase CMD...: run cryptsetup with the passphrase on stdin.
# Not through quiet(): background jobs get /dev/null as stdin.
luks_with_passphrase() {
    local pass="$1"
    shift
    if [[ "$DRY_RUN" == 1 ]]; then
        runcmd cryptsetup "$@"
        return
    fi
    printf '+ cryptsetup %s\n' "$*" >>"$LOG_FILE"
    printf '%s' "$pass" | cryptsetup "$@" >>"$LOG_FILE" 2>&1 ||
        die "cryptsetup $1 on the home partition failed. See $LOG_FILE."
}

# home_keyfile: a random key, inside the encrypted root, that unlocks home at
# boot, so the one passphrase typed for the root is enough.
HOME_KEYFILE=/etc/cryptsetup-keys.d/blinuxhome.key
make_home_keyfile() {
    if [[ "$DRY_RUN" == 1 ]]; then
        say "DRY-RUN: write a random key to $MNT$HOME_KEYFILE"
        return
    fi
    install -d -m 0700 "$MNT/etc/cryptsetup-keys.d"
    (umask 077 && head -c 4096 /dev/urandom >"$MNT$HOME_KEYFILE")
    chmod 0400 "$MNT$HOME_KEYFILE"
}

luks_uuid() {
    if [[ "$DRY_RUN" == 1 ]]; then echo DRY-RUN-UUID; else blkid -s UUID -o value "$1"; fi
}

setup_home() {
    case "$HOME_MODE" in
        same) return 0 ;;
        existing)
            if [[ "$HOME_KEEP" == true ]]; then
                mount_existing_home
                return
            fi
            ;;
    esac
    say "Setting up the home partition, $HOME_PART."
    HOME_DEV="$HOME_PART"
    HOME_FS=ext4
    if [[ "$(cfg .encrypt false)" == true ]]; then
        local pass
        pass="$(cfg .passphrase)"
        make_home_keyfile
        luks_with_passphrase "$pass" luksFormat --type luks2 --batch-mode --key-file=- "$HOME_PART"
        luks_with_passphrase "$pass" luksAddKey --key-file=- "$HOME_PART" "$MNT$HOME_KEYFILE"
        runcmd cryptsetup open --key-file="$MNT$HOME_KEYFILE" "$HOME_PART" blinuxhome
        HOME_MAPPED=1
        HOME_DEV=/dev/mapper/blinuxhome
        CRYPTTAB+=("blinuxhome UUID=$(luks_uuid "$HOME_PART") $HOME_KEYFILE luks")
    fi
    quiet mkfs.ext4 -F -L home "$HOME_DEV"
    runcmd mount --mkdir "$HOME_DEV" "$MNT/home"
}

# mount_existing_home: use a home partition as it is, files and all.
mount_existing_home() {
    say "Using $HOME_PART as the home partition, keeping its files."
    HOME_DEV="$HOME_PART"
    if ((HOME_MAPPED)); then
        HOME_DEV=/dev/mapper/blinuxhome
        local uuid
        uuid="$(luks_uuid "$HOME_PART")"
        if [[ "$(cfg .encrypt false)" == true ]]; then
            # Add a key slot for the key file; the old passphrase still works.
            make_home_keyfile
            luks_with_passphrase "$(cfg .home.passphrase)" luksAddKey --key-file=- "$HOME_PART" "$MNT$HOME_KEYFILE"
            CRYPTTAB+=("blinuxhome UUID=$uuid $HOME_KEYFILE luks")
        else
            # Nothing on an unencrypted system can hold its key: ask at boot.
            CRYPTTAB+=("blinuxhome UUID=$uuid none luks")
        fi
    fi
    local opts=() sv tmp
    if [[ "$HOME_FS" == btrfs && "$DRY_RUN" != 1 ]]; then
        # Distributions keep home in a subvolume, @home or home. A
        # subvolume's top directory is always inode 256.
        tmp="$(mktemp -d)"
        mount -o ro,subvolid=5 "$HOME_DEV" "$tmp"
        for sv in @home home; do
            if [[ -d "$tmp/$sv" && "$(stat -c %i "$tmp/$sv")" == 256 ]]; then
                opts=(-o "subvol=$sv")
                say "Using its $sv subvolume."
                break
            fi
        done
        umount "$tmp"
        rmdir "$tmp"
    fi
    runcmd mount --mkdir "${opts[@]}" "$HOME_DEV" "$MNT/home"
}

write_pacman_confs() {
    # Offline config: only the ISO's cache of the base stack.
    OFFLINE_CONF="${TMPDIR:-/tmp}/blinux-offline-pacman.conf"
    if [[ "$DRY_RUN" != 1 ]]; then
        cat >"$OFFLINE_CONF" <<EOF
[options]
Architecture = auto
ParallelDownloads = 5
# Packages come from the ISO itself, which is verified by its checksum and
# signature, so the local cache is trusted as-is.
SigLevel = Optional TrustAll

[blinux-offline]
Server = file://$OFFLINE_REPO
EOF
    fi
}

# init_keyring: make sure this (the live) system's pacman keyring holds the
# Arch keys. pacstrap checks every package's signature against the keyring of
# the system it runs on: pacman's --root moves the database into the new
# system, not GPGDir. On the live medium pacman-init.service fills that
# keyring, but only after the clock is synced over the network
# (time-sync.target), so an offline install found it empty and stopped with
# "required key missing from keyring". The keys come from archlinux-keyring,
# which is on the medium. The new system's keyring is pacstrap -K's job.
init_keyring() {
    if [[ "$DRY_RUN" != 1 ]] && grep -q '^pub' < <(pacman-key --list-keys 2>/dev/null); then
        return 0
    fi
    quiet pacman-key --init
    quiet pacman-key --populate
}

install_base() {
    step "installing the base system. This takes several minutes."
    local pkgs
    mapfile -t pkgs < <(base_targets)
    [[ -n "$MICROCODE_PKG" ]] && pkgs+=("$MICROCODE_PKG")
    mapfile -t -O "${#pkgs[@]}" pkgs < <(read_list "$(list_file drivers-open)")
    init_keyring
    if [[ -d "$OFFLINE_REPO" ]]; then
        say "Using the packages on the install medium, so no network is needed."
        write_pacman_confs
        quiet pacstrap -C "$OFFLINE_CONF" -K "$MNT" "${pkgs[@]}"
    else
        say "Downloading packages from the network."
        quiet pacstrap -K "$MNT" "${pkgs[@]}"
    fi
    # [blinux] requires signatures, so the new system must trust the Blinux
    # key before it installs anything more from there (drivers, stacks).
    # blinux-base brings blinux-keyring, whose own scriptlet does this too,
    # but only if pacman happened to be installed before it.
    in_target pacman-key --populate blinux
    # The installed system gets the normal Arch repos plus [blinux].
    write_file /etc/pacman.d/blinux.conf <<EOF
# The Blinux package repository (installed by blinux-install).
[blinux]
SigLevel = Required
Server = $BLINUX_SERVER
EOF
    local conf
    conf="$(rootpath /etc/pacman.conf)"
    if [[ "$DRY_RUN" == 1 ]] || ! grep -q '^Include = /etc/pacman.d/blinux.conf' "$conf" 2>/dev/null; then
        if [[ "$DRY_RUN" == 1 ]]; then
            say "DRY-RUN: add [blinux] to $conf"
        else
            printf '\nInclude = /etc/pacman.d/blinux.conf\n' >>"$conf"
        fi
    fi
}

configure_system() {
    step "setting the time zone, language and host name."
    local tz locale keymap host
    tz="$(cfg .timezone UTC)"
    locale="$(cfg .locale en_US.UTF-8)"
    keymap="$(cfg .keymap us)"
    host="$(cfg .hostname blinux)"
    if [[ "$DRY_RUN" != 1 ]]; then
        genfstab -U "$MNT" >>"$MNT/etc/fstab"
    else
        say "DRY-RUN: genfstab -U $MNT"
    fi
    if ((${#CRYPTTAB[@]})); then
        {
            echo "# Written by blinux-install: unlock the home partition at boot."
            printf '%s\n' "${CRYPTTAB[@]}"
        } | write_file /etc/crypttab 0600
    fi
    if [[ "$HOME_MODE" != same ]]; then
        # systemd-gpt-auto-generator unlocks and mounts any partition of the
        # GPT home type on its own, as "home", asking for a passphrase at
        # boot even when crypttab has a key file: fstab and crypttab decide.
        in_target mkdir -p /etc/systemd/system-generators
        in_target ln -sf /dev/null /etc/systemd/system-generators/systemd-gpt-auto-generator
    fi
    in_target ln -sf "/usr/share/zoneinfo/$tz" /etc/localtime
    in_target hwclock --systohc
    in_target sed -i "s/^#\\(${locale//./\\.} \\)/\\1/" /etc/locale.gen
    in_target locale-gen
    write_file /etc/locale.conf <<<"LANG=$locale"
    write_file /etc/vconsole.conf <<<"KEYMAP=$keymap"
    write_file /etc/hostname <<<"$host"
    write_file /etc/hosts <<EOF
127.0.0.1 localhost
::1       localhost
127.0.1.1 $host.localdomain $host
EOF
}

create_user() {
    local user
    user="$(cfg .username)"
    step "creating the user $user, with zsh as the shell."
    if [[ "$HOME_MODE" == existing && "$HOME_KEEP" == true && -d "$MNT/home/$user" ]]; then
        # Keep the folder as it is: add only the Blinux files it lacks, and
        # give it to the new user, whose number may differ from before.
        say "Keeping the files already in /home/$user."
        in_target useradd -M -G wheel -s /usr/bin/zsh "$user"
        in_target cp -a --update=none /etc/skel/. "/home/$user/"
        in_target chown -R "$user:" "/home/$user"
    else
        in_target useradd -m -G wheel -s /usr/bin/zsh "$user"
    fi
    if [[ "$DRY_RUN" == 1 ]]; then
        runcmd arch-chroot "$MNT" chpasswd
    else
        printf '%s:%s\n' "$user" "$(cfg .password)" | arch-chroot "$MNT" chpasswd
    fi
    # No root password: administration goes through sudo (wheel).
    in_target passwd --lock root
}

configure_boot() {
    step "setting up the boot loader."
    local options
    if [[ "$(cfg .encrypt false)" == true ]]; then
        local uuid
        if [[ "$DRY_RUN" == 1 ]]; then uuid=DRY-RUN-UUID; else uuid="$(blkid -s UUID -o value "$ROOT_PART")"; fi
        options="cryptdevice=UUID=$uuid:blinuxroot root=/dev/mapper/blinuxroot rw"
        write_file /etc/mkinitcpio.conf.d/10-blinux-encrypt.conf <<'EOF'
# Written by blinux-install: unlock the encrypted root at boot.
HOOKS=(base udev autodetect microcode modconf kms keyboard keymap consolefont block encrypt filesystems fsck)
EOF
    else
        local uuid
        if [[ "$DRY_RUN" == 1 ]]; then uuid=DRY-RUN-UUID; else uuid="$(blkid -s UUID -o value "$ROOT_DEV")"; fi
        options="root=UUID=$uuid rw"
    fi

    if [[ "$FIRMWARE" == uefi ]]; then
        local esp=/boot
        if [[ -n "$EFI_PART" ]]; then
            esp=/efi
            [[ -f "$MNT/efi/EFI/Microsoft/Boot/bootmgfw.efi" ]] && WINDOWS=1
            in_target bootctl install --esp-path=/efi --boot-path=/boot
        else
            in_target bootctl install --esp-path=/boot
        fi
        write_file "$esp/loader/loader.conf" <<'EOF'
default blinux.conf
timeout 3
editor no
EOF
        write_file /boot/loader/entries/blinux.conf <<EOF
title   Blinux
linux   /vmlinuz-linux
initrd  /initramfs-linux.img
options $options
EOF
    else
        in_target grub-install --target=i386-pc "$(cfg .disk)"
        in_target sed -i "s|^GRUB_CMDLINE_LINUX=\"\"|GRUB_CMDLINE_LINUX=\"${options% rw}\"|" /etc/default/grub
        in_target sed -i 's|^GRUB_TIMEOUT=.*|GRUB_TIMEOUT=3|' /etc/default/grub
    fi
}

install_network_extras() {
    local graphics stacks pkgs
    graphics="$(cfg .graphics open)"
    mapfile -t stacks < <(jq -r '.stacks // [] | .[]' <<<"$CONFIG")
    mapfile -t pkgs < <(network_packages "$graphics" "${stacks[@]}")
    # broadcom-wl-dkms builds the wl module for each kernel, against
    # linux-headers from the base stack. Arch dropped the prebuilt broadcom-wl.
    [[ "$(cfg .broadcom_wl false)" == true ]] && pkgs+=(broadcom-wl-dkms)
    # A kept home on btrfs or xfs: their tools, for fsck and maintenance.
    case "$HOME_FS" in btrfs) pkgs+=(btrfs-progs) ;; xfs) pkgs+=(xfsprogs) ;; esac
    step "installing drivers and optional stacks."
    if ((${#pkgs[@]} == 0)); then
        say "Nothing extra was chosen."
        return 0
    fi
    if ! network_online; then
        say "There is no network connection, so these are skipped: ${pkgs[*]}."
        say "After the first boot, connect to a network and run: sudo pacman -S ${pkgs[*]}"
        SKIPPED_PACKAGES=("${pkgs[@]}")
        return 0
    fi
    say "Downloading: ${pkgs[*]}. Large stacks can take a long time."
    in_target pacman -Syu --noconfirm --needed "${pkgs[@]}"
}

configure_graphics() {
    local graphics
    graphics="$(cfg .graphics open)"
    step "configuring $(graphics_describe "$graphics")."
    if [[ "$graphics" != open && "${#SKIPPED_PACKAGES[@]}" -gt 0 ]]; then
        say "The NVIDIA driver wasn't installed, so the open source drivers stay in use."
        say "Run sudo blinux-drivers after connecting to a network to switch."
        # Record that too: blinux-drivers and the first boot read this file.
        graphics=open
    fi
    ROOT="$MNT" apply_graphics "$graphics"
    write_file /etc/blinux/graphics <<<"$graphics"
}

finish_system() {
    step "building the startup image and enabling services."
    in_target mkinitcpio -P
    [[ "$FIRMWARE" == bios ]] && in_target grub-mkconfig -o /boot/grub/grub.cfg
    in_target systemctl enable gdm.service NetworkManager.service bluetooth.service
    if [[ "$(cfg .console_speech false)" == true ]]; then
        say "Turning on console speech."
        runcmd blinux-console-speech enable --root "$MNT" --user "$(cfg .username)"
    fi
    # Carry the live system's unmuted mixer levels over, so the first boot is never silent.
    if [[ "$DRY_RUN" != 1 ]]; then
        alsactl store >>"$LOG_FILE" 2>&1 || true
        if [[ -f /var/lib/alsa/asound.state ]]; then
            install -Dm644 /var/lib/alsa/asound.state "$MNT/var/lib/alsa/asound.state"
        fi
    else
        say "DRY-RUN: copy the ALSA mixer state"
    fi
}

setup_dotfiles() {
    step "setting up dotfiles."
    if [[ "$(cfg .dotfiles.enabled false)" != true ]]; then
        say "Skipped, as chosen."
        return 0
    fi
    if ! network_online; then
        say "There is no network, so the dotfiles weren't cloned. Run blinux-dotfiles after the first boot."
        return 0
    fi
    runcmd blinux-dotfiles --root "$MNT" --user "$(cfg .username)" --url "$(cfg .dotfiles.url https://github.com/OrghoN/.dotfiles)"
}

unmount_all() {
    step "finishing up."
    runcmd sync
    runcmd umount -R "$MNT"
    if ((HOME_MAPPED)); then
        runcmd cryptsetup close blinuxhome
    fi
    if [[ "$(cfg .encrypt false)" == true ]]; then
        runcmd cryptsetup close blinuxroot
    fi
}

install_system() {
    SKIPPED_PACKAGES=()
    resolve_firmware
    plan_layout
    say "Installing Blinux on $(cfg .disk). There are $STEPS steps."
    partition_disk
    format_and_mount
    install_base
    configure_system
    create_user
    configure_boot
    install_network_extras
    configure_graphics
    finish_system
    setup_dotfiles
    unmount_all
    say "Installation complete."
    if jq -e '.stacks // [] | index("aster")' <<<"$CONFIG" >/dev/null; then
        say "AsTeR is installed. To give it its DECtalk voice, run blinux-aster-setup after the first boot."
    fi
    if ((${#SKIPPED_PACKAGES[@]})); then
        say "Remember to install the skipped packages later: ${SKIPPED_PACKAGES[*]}"
    fi
    if [[ "$HOME_MODE" == existing && "$HOME_KEEP" == true && "$(cfg .encrypt false)" != true ]] && ((HOME_MAPPED)); then
        say "The home partition is encrypted: each time the computer starts, type its passphrase."
    fi
    if [[ -n "$EFI_PART" ]]; then
        say "Blinux starts by default, after 3 seconds in a silent boot menu."
        if ((WINDOWS)); then
            say "To start Windows once, run this in Blinux: systemctl reboot --boot-loader-entry=auto-windows"
        else
            say "To start another system once, find its name with bootctl list, then run: systemctl reboot --boot-loader-entry=NAME"
        fi
    fi
}
