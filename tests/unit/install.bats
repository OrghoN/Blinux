#!/usr/bin/env bats
# blinux-install in dry-run mode: every command is printed, nothing runs.

load helpers

@test "minimal UEFI install: GPT with an ESP, systemd-boot, no GRUB" {
    install_dry_run "$FIXTURES/install/minimal.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"sgdisk -n1:0:+1G -t1:ef00"* ]]
    [[ "$output" == *"mkfs.fat -F 32 -n EFI /dev/vda1"* ]]
    [[ "$output" == *"bootctl install --esp-path=/boot"* ]]
    [[ "$output" != *grub-install* ]]
    [[ "$output" == *"Installation complete."* ]]
}

@test "every step is announced as 'Step N of 11'" {
    install_dry_run "$FIXTURES/install/minimal.json"
    [ "$(grep -c '^Step [0-9]* of 11:' <<<"$output")" -eq 11 ]
}

@test "BIOS install: bios_grub partition, separate /boot, GRUB" {
    install_dry_run "$FIXTURES/install/bios.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"-t1:ef02"* ]]
    [[ "$output" == *"grub-install --target=i386-pc /dev/vda"* ]]
    [[ "$output" == *"grub-mkconfig -o /boot/grub/grub.cfg"* ]]
    [[ "$output" != *bootctl* ]]
}

@test "encrypted install formats LUKS2 and writes the encrypt hook" {
    install_dry_run "$FIXTURES/install/encrypted.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"cryptsetup luksFormat --type luks2"* ]]
    [[ "$output" == *"mkfs.ext4 -F -L blinux /dev/mapper/blinuxroot"* ]]
    [[ "$output" == *"write /mnt/etc/mkinitcpio.conf.d/10-blinux-encrypt.conf"* ]]
    [[ "$output" == *"cryptsetup close blinuxroot"* ]]
}

@test "the passphrase never appears in the output" {
    install_dry_run "$FIXTURES/install/encrypted.json"
    [[ "$output" != *blinux-test-passphrase* ]]
    [[ "$output" != *"blinux-test "* ]]
}

@test "console speech is only enabled when asked for" {
    install_dry_run "$FIXTURES/install/console-speech.json"
    [[ "$output" == *"blinux-console-speech enable --root /mnt --user tester"* ]]
    install_dry_run "$FIXTURES/install/minimal.json"
    [[ "$output" != *blinux-console-speech* ]]
}

@test "the user gets zsh, wheel, and root is locked" {
    install_dry_run "$FIXTURES/install/minimal.json"
    [[ "$output" == *"useradd -m -G wheel -s /usr/bin/zsh tester"* ]]
    [[ "$output" == *"passwd --lock root"* ]]
}

@test "GDM, NetworkManager and Bluetooth are enabled; espeakup is not" {
    install_dry_run "$FIXTURES/install/minimal.json"
    [[ "$output" == *"systemctl enable gdm.service NetworkManager.service bluetooth.service"* ]]
    [[ "$output" != *"enable espeakup"* ]]
}

@test "base install uses the ISO's offline cache when present" {
    OFFLINE_REPO="$BATS_TEST_TMPDIR/offline-repo"
    mkdir -p "$OFFLINE_REPO"
    install_dry_run "$FIXTURES/install/minimal.json"
    [[ "$output" == *"Using the packages on the install medium"* ]]
    [[ "$output" == *"pacstrap -C "*"-K /mnt pulseaudio pipewire-media-session blinux-base"* ]]
}

@test "microcode follows the config" {
    install_dry_run "$FIXTURES/install/all-stacks.json"
    [[ "$output" == *"pacstrap -K /mnt pulseaudio pipewire-media-session blinux-base intel-ucode"* ]]
    install_dry_run "$FIXTURES/install/nvidia-cuda.json"
    [[ "$output" == *"blinux-base amd-ucode"* ]]
    install_dry_run "$FIXTURES/install/minimal.json"
    [[ "$output" != *ucode* ]]
}

@test "all stacks online: one pacman transaction with every meta-package" {
    install_dry_run "$FIXTURES/install/all-stacks.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"pacman -Syu --noconfirm --needed blinux-aster blinux-docs blinux-hep blinux-ml"* ]]
    [[ "$output" == *"blinux-dotfiles --root /mnt --user tester --url http://10.0.2.2:8000/dotfiles.git"* ]]
}

@test "NVIDIA + CUDA + ML installs the CUDA stack and NVIDIA config" {
    install_dry_run "$FIXTURES/install/nvidia-cuda.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"nvidia-open"*"cuda"*"cudnn"*"python-pytorch-cuda blinux-ml blinux-ml-cuda"* ]]
    [[ "$output" == *"write /mnt/etc/mkinitcpio.conf.d/20-blinux-nvidia.conf"* ]]
    [[ "$output" == *"write /mnt/etc/pacman.d/hooks/90-blinux-nvidia.hook"* ]]
}

@test "offline: proprietary drivers and stacks are skipped with the catch-up command" {
    OFFLINE=1 ONLINE=0
    install_dry_run "$FIXTURES/install/offline.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"There is no network connection, so these are skipped"* ]]
    [[ "$output" == *"sudo pacman -S nvidia-open nvidia-utils nvidia-settings blinux-hep"* ]]
    [[ "$output" != *"pacman -Syu"* ]]
    [[ "$output" == *"open source drivers stay in use"* ]]
    [[ "$output" != *20-blinux-nvidia.conf* ]]
}

@test "invalid configs are rejected before anything happens" {
    local f
    for f in "$FIXTURES"/install/invalid/*.json; do
        install_dry_run "$f"
        [ "$status" -ne 0 ]
        [[ "$output" != *"Step 1"* ]]
    done
}

@test "interactive: answers become the same config" {
    local cfg="$BATS_TEST_TMPDIR/cfg.json"
    run bash -c "printf '%s\n' 1 2 erase erase no 1 '' tester pw pw '' '' yes 3 no no yes yes no | \
        EFI_DIR='$BATS_TEST_TMPDIR' BLINUX_ONLINE=1 LSBLK_FILE='$FIXTURES/hw/lsblk.json' LIVE_DEVICE=/dev/sda \
        LSPCI_FILE='$FIXTURES/hw/lspci-hybrid-intel-nvidia.txt' CPUINFO_FILE='$FIXTURES/hw/cpuinfo-intel.txt' \
        '$TOOLS/blinux-install' --dry-run --save-config '$cfg'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Option 1 of 2: /dev/nvme0n1, 1.0 terabytes"* ]]
    [[ "$output" == *"The suggestion is option 2."* ]]
    [ "$(jq -r .disk "$cfg")" = /dev/sdb ]
    [ "$(jq -r .graphics "$cfg")" = nvidia-cuda ]
    [ "$(jq -r .microcode "$cfg")" = intel ]
    [ "$(jq -c .stacks "$cfg")" = '["hep","ml"]' ]
    [ "$(jq -r .username "$cfg")" = tester ]
    [ "$(stat -c %a "$cfg")" = 600 ]
}

@test "interactive: not typing 'erase' twice stops with nothing changed" {
    run bash -c "printf '%s\n' 1 erase nope | EFI_DIR=/nonexistent LSBLK_FILE='$FIXTURES/hw/lsblk.json' LIVE_DEVICE=/dev/sda \
        BLINUX_ONLINE=1 '$TOOLS/blinux-install' --dry-run"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Not confirmed. Nothing was changed."* ]]
    [[ "$output" != *"Step 1"* ]]
}

@test "interactive: a bad user name is explained and asked again" {
    local cfg="$BATS_TEST_TMPDIR/cfg.json"
    run bash -c "printf '%s\n' 1 erase erase no '' no Root tester pw pw '' '' yes 1 no no no no no | \
        EFI_DIR=/nonexistent BLINUX_ONLINE=1 LSBLK_FILE='$FIXTURES/hw/lsblk.json' LIVE_DEVICE=/dev/sda \
        LSPCI_FILE='$FIXTURES/hw/lspci-amd.txt' CPUINFO_FILE='$FIXTURES/hw/cpuinfo-amd.txt' \
        '$TOOLS/blinux-install' --dry-run --save-config '$cfg'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"That user name can't be used."* ]]
    [ "$(jq -r .username "$cfg")" = tester ]
    [ "$(jq -r .graphics "$cfg")" = open ]
}

@test "a Broadcom card gets broadcom-wl-dkms, which Arch still ships" {
    # Arch dropped the prebuilt broadcom-wl; asking for it failed the install.
    jq '.broadcom_wl = true' "$FIXTURES/install/minimal.json" >"$BATS_TEST_TMPDIR/broadcom.json"
    install_dry_run "$BATS_TEST_TMPDIR/broadcom.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"pacman -Syu --noconfirm --needed broadcom-wl-dkms"* ]]
    [[ "$output" != *"broadcom-wl "* ]]
    install_dry_run "$FIXTURES/install/minimal.json"
    [[ "$output" != *"broadcom"* ]]
}

@test "the base system names Blinux's sound packages before blinux-base" {
    install_dry_run "$FIXTURES/install/minimal.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"pacstrap -K /mnt pulseaudio pipewire-media-session blinux-base"* ]]
}

@test "a real install logs to /var/log/blinux-install.log unless LOG_FILE is set" {
    # Cut a copy of blinux-install off just after it sets LOG_FILE.
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    sed '/^LOG_FILE=/q' "$TOOLS/blinux-install" >"$BATS_TEST_TMPDIR/bin/blinux-install"
    echo 'echo "$LOG_FILE"' >>"$BATS_TEST_TMPDIR/bin/blinux-install"
    ln -s "$TOOLS/../lib" "$BATS_TEST_TMPDIR/lib"
    run env -u LOG_FILE bash "$BATS_TEST_TMPDIR/bin/blinux-install"
    [ "$status" -eq 0 ]
    [ "$output" = /var/log/blinux-install.log ]
    run env LOG_FILE=/tmp/x.log bash "$BATS_TEST_TMPDIR/bin/blinux-install"
    [ "$output" = /tmp/x.log ]
}

@test "the live system's keyring is filled from the install medium before pacstrap" {
    install_dry_run "$FIXTURES/install/offline.json"
    [ "$status" -eq 0 ]
    init="$(grep -n 'pacman-key --init' <<<"$output" | cut -d: -f1)"
    populate="$(grep -n 'pacman-key --populate$' <<<"$output" | cut -d: -f1)"
    pacstrap="$(grep -n 'pacstrap ' <<<"$output" | head -n 1 | cut -d: -f1)"
    [ -n "$init" ] && [ -n "$populate" ] && [ -n "$pacstrap" ]
    ((init < populate && populate < pacstrap))
    [[ "$output" != *"--gpgdir"* ]]
}

@test "the new system trusts the Blinux key before [blinux] is added" {
    # [blinux] is SigLevel = Required: without the key, installing the
    # drivers and stacks from it fails with "unknown trust".
    local f
    for f in offline.json minimal.json; do
        install_dry_run "$FIXTURES/install/$f"
        [ "$status" -eq 0 ]
        pacstrap="$(grep -n 'pacstrap ' <<<"$output" | head -n 1 | cut -d: -f1)"
        populate="$(grep -n 'arch-chroot /mnt pacman-key --populate blinux$' <<<"$output" | cut -d: -f1)"
        added="$(grep -n 'blinux.conf' <<<"$output" | head -n 1 | cut -d: -f1)"
        [ -n "$pacstrap" ] && [ -n "$populate" ] && [ -n "$added" ]
        ((pacstrap < populate && populate < added))
    done
}

@test "base packages include the keyring, and [blinux] requires signatures" {
    grep -qx 'blinux-keyring *#.*' "$REPO/packages/base.txt"
    grep -qx 'SigLevel = Required' "$REPO/tools/lib/install.sh"
}

@test "NVIDIA chosen with no network: the open drivers are set up and recorded" {
    ONLINE=0 OFFLINE=1 install_dry_run "$FIXTURES/install/offline.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"the open source drivers stay in use"* ]]
    [[ "$output" == *"write /mnt/etc/blinux/graphics"* ]]
}

# ---------------------------------------------------------------- dual boot and home

@test "dual boot in free space: nothing is erased, and Windows' ESP is shared" {
    install_dry_run "$FIXTURES/install/dualboot.json"
    [ "$status" -eq 0 ]
    [[ "$output" != *"sgdisk --zap-all"* ]]
    [[ "$output" != *"wipefs --all --force /dev/vda "* && "$output" != *"wipefs --all --force /dev/vda"$'\n'* ]]
    [[ "$output" != *"sgdisk -d"* ]]
    # New partitions take the free numbers, inside the free space only.
    [[ "$output" == *"sgdisk -n 4:42182656:44279807 -t 4:ea00 -c 4:blinux-boot -n 5:44279808:107194367 -t 5:8304 -c 5:blinux -n 6:107194368:167772126 -t 6:8302 -c 6:blinux-home /dev/vda"* ]]
    [[ "$output" != *"mkfs.fat -F 32 -n EFI /dev/vda1"* ]]
    [[ "$output" != *"/dev/vda3"* ]]
    [[ "$output" == *"mount --mkdir /dev/vda1 /mnt/efi"* ]]
    [[ "$output" == *"bootctl install --esp-path=/efi --boot-path=/boot"* ]]
    [[ "$output" == *"write /mnt/efi/loader/loader.conf"* ]]
    [[ "$output" == *"write /mnt/boot/loader/entries/blinux.conf"* ]]
}

@test "a new encrypted home is unlocked by a key file in the encrypted root" {
    install_dry_run "$FIXTURES/install/dualboot.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"cryptsetup luksFormat --type luks2 --batch-mode --key-file=- /dev/vda6"* ]]
    [[ "$output" == *"luksAddKey --key-file=- /dev/vda6 /mnt/etc/cryptsetup-keys.d/blinuxhome.key"* ]]
    [[ "$output" == *"mkfs.ext4 -F -L home /dev/mapper/blinuxhome"* ]]
    [[ "$output" == *"mount --mkdir /dev/mapper/blinuxhome /mnt/home"* ]]
    [[ "$output" == *"write /mnt/etc/crypttab"* ]]
    [[ "$output" == *"cryptsetup close blinuxhome"* ]]
    [[ "$output" != *blinux-test-passphrase* ]]
    # Or systemd unlocks it a second time, as "home", asking for a passphrase.
    [[ "$output" == *"ln -sf /dev/null /etc/systemd/system-generators/systemd-gpt-auto-generator"* ]]
}

@test "replacing a partition deletes only it, and reuses its number" {
    install_dry_run "$FIXTURES/install/home-existing.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"wipefs --all --force /dev/vda1"* ]]
    [[ "$output" == *"sgdisk -d 1 /dev/vda"* ]]
    [[ "$output" == *"sgdisk -n 1:2048:2099199 -t 1:ef00 -c 1:EFI -n 3:2099200:62916607 -t 3:8304 -c 3:blinux /dev/vda"* ]]
    [[ "$output" != *"sgdisk -d 2"* ]]
    [[ "$output" == *"bootctl install --esp-path=/boot"* ]]
}

@test "a kept encrypted home is unlocked before anything changes, never formatted" {
    install_dry_run "$FIXTURES/install/home-existing.json"
    [ "$status" -eq 0 ]
    open="$(grep -n 'cryptsetup open --key-file=- /dev/vda2 blinuxhome' <<<"$output" | cut -d: -f1)"
    step1="$(grep -n '^Step 1 of' <<<"$output" | cut -d: -f1)"
    [ -n "$open" ] && ((open < step1))
    [[ "$output" != *"luksFormat"* ]]
    [[ "$output" != *"mkfs.ext4 -F -L home"* ]]
    [[ "$output" == *"mount --mkdir /dev/mapper/blinuxhome /mnt/home"* ]]
    [[ "$output" == *"type its passphrase"* ]]
    [[ "$output" != *old-home-passphrase* ]]
}

@test "a kept home folder is given to the new user, with Blinux's missing files added" {
    MNT="$BATS_TEST_TMPDIR/mnt"
    mkdir -p "$MNT/home/tester"
    install_dry_run "$FIXTURES/install/home-existing.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Keeping the files already in /home/tester."* ]]
    [[ "$output" == *"useradd -M -G wheel -s /usr/bin/zsh tester"* ]]
    [[ "$output" == *"cp -a --update=none /etc/skel/. /home/tester/"* ]]
    [[ "$output" == *"chown -R tester: /home/tester"* ]]
}

@test "with root encrypted, a kept encrypted home gets a key file too" {
    jq '.encrypt = true | .passphrase = "root-pass"' "$FIXTURES/install/home-existing.json" >"$BATS_TEST_TMPDIR/home-existing.json"
    install_dry_run "$BATS_TEST_TMPDIR/home-existing.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"luksAddKey --key-file=- /dev/vda2 /mnt/etc/cryptsetup-keys.d/blinuxhome.key"* ]]
    [[ "$output" != *"luksFormat --type luks2 --batch-mode --key-file=- /dev/vda2"* ]]
    [[ "$output" != *"type its passphrase"* ]]
}

@test "home on a new partition of a whole disk: root gets its size, home the rest" {
    jq '.home = {mode: "new", root_size_gib: 25}' "$FIXTURES/install/minimal.json" >"$BATS_TEST_TMPDIR/home-new.json"
    install_dry_run "$BATS_TEST_TMPDIR/home-new.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"sgdisk -n1:0:+1G -t1:ef00 -c1:EFI -n2:0:+25G -t2:8304 -c2:blinux -n3:0:0 -t3:8302 -c3:blinux-home /dev/vda"* ]]
    [[ "$output" == *"mkfs.ext4 -F -L home /dev/vda3"* ]]
    [[ "$output" != *crypttab* ]]
    [[ "$output" == *"systemd-gpt-auto-generator"* ]]
    install_dry_run "$FIXTURES/install/minimal.json"
    [[ "$output" != *"systemd-gpt-auto-generator"* ]]
    jq '.home = {mode: "new", root_size_gib: 25}' "$FIXTURES/install/bios.json" >"$BATS_TEST_TMPDIR/home-new-bios.json"
    install_dry_run "$BATS_TEST_TMPDIR/home-new-bios.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"-n3:0:+25G -t3:8304 -c3:blinux -n4:0:0 -t4:8302 -c4:blinux-home /dev/vda"* ]]
}

@test "without a size, the system partition gets half of a small disk" {
    jq '.home = {mode: "new"}' "$FIXTURES/install/minimal.json" >"$BATS_TEST_TMPDIR/home-new.json"
    install_dry_run "$BATS_TEST_TMPDIR/home-new.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"-n2:0:+20G"* ]]
}

@test "plans that can't work stop before anything changes" {
    local bad
    # Too big a system partition for the free space.
    jq '.home.root_size_gib = 57' "$FIXTURES/install/dualboot.json" >"$BATS_TEST_TMPDIR/a.json"
    # The EFI system partition can't be replaced.
    jq '.partition = "/dev/vda1" | .layout = "partition"' "$FIXTURES/install/dualboot.json" >"$BATS_TEST_TMPDIR/b.json"
    # A Windows partition can't be kept as home.
    jq '.home = {mode: "existing", partition: "/dev/vda3"}' "$FIXTURES/install/dualboot.json" >"$BATS_TEST_TMPDIR/c.json"
    # An empty disk has no free space to install in.
    jq '.layout = "free-space"' "$FIXTURES/install/minimal.json" >"$BATS_TEST_TMPDIR/d.json"
    for bad in a b c d; do
        DISKS=dualboot
        [ "$bad" = d ] && DISKS=blank
        install_dry_run "$BATS_TEST_TMPDIR/$bad.json"
        [ "$status" -ne 0 ]
        [[ "$output" != *"Step 1"* ]]
        [[ "$output" != *"DRY-RUN: sgdisk"* ]]
    done
}

@test "a home partition on the disk being erased is refused" {
    jq '.home = {mode: "existing", partition: "/dev/vda2", keep: false}' "$FIXTURES/install/minimal.json" >"$BATS_TEST_TMPDIR/h.json"
    DISKS=home-existing install_dry_run "$BATS_TEST_TMPDIR/h.json"
    [ "$status" -ne 0 ]
    [[ "$output" == *"would be erased"* ]]
}

@test "interactive: dual boot in free space with a new home partition" {
    local cfg="$BATS_TEST_TMPDIR/cfg.json" d="$FIXTURES/disks/dualboot"
    run bash -c "printf '%s\n' 2 1 no 2 30 '' tester pw pw '' '' 1 no no no no no | \
        EFI_DIR='$BATS_TEST_TMPDIR' BLINUX_ONLINE=1 LSBLK_FILE='$d/disks.json' \
        LSBLK_PARTS_FILE='$d/lsblk.json' SFDISK_DIR='$d' \
        LSPCI_FILE='$FIXTURES/hw/lspci-amd.txt' CPUINFO_FILE='$FIXTURES/hw/cpuinfo-other.txt' \
        '$TOOLS/blinux-install' --dry-run --save-config '$cfg'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Option 1 of 1: 64 gigabytes free on /dev/vda"* ]]
    [[ "$output" == *"/dev/vda3, 21 gigabytes, Windows file system, named Windows"* ]]
    [[ "$output" == *"The system gets 30 gigabytes, and home 28."* ]]
    [ "$(jq -r .layout "$cfg")" = free-space ]
    [ "$(jq -r .free_start "$cfg")" = 42182656 ]
    [ "$(jq -c .home "$cfg")" = '{"mode":"new","root_size_gib":30}' ]
}

@test "interactive: replace a partition, and keep an encrypted home" {
    local cfg="$BATS_TEST_TMPDIR/cfg.json" d="$FIXTURES/disks/home-existing"
    run bash -c "printf '%s\n' 3 1 1 erase erase no 3 1 yes secret '' tester pw pw '' '' 1 no no no no no | \
        EFI_DIR='$BATS_TEST_TMPDIR' BLINUX_ONLINE=1 LSBLK_FILE='$d/disks.json' \
        LSBLK_PARTS_FILE='$d/lsblk.json' SFDISK_DIR='$d' \
        LSPCI_FILE='$FIXTURES/hw/lspci-amd.txt' CPUINFO_FILE='$FIXTURES/hw/cpuinfo-other.txt' \
        '$TOOLS/blinux-install' --dry-run --save-config '$cfg'"
    [ "$status" -eq 0 ]
    [ "$(jq -r .layout "$cfg")" = partition ]
    [ "$(jq -r .partition "$cfg")" = /dev/vda1 ]
    [ "$(jq -c .home "$cfg")" = '{"mode":"existing","partition":"/dev/vda2","keep":true,"passphrase":"secret"}' ]
}

@test "interactive: BIOS installs go straight to a whole disk" {
    run bash -c "printf '%s\n' 1 erase nope | EFI_DIR=/nonexistent LSBLK_FILE='$FIXTURES/hw/lsblk.json' \
        LIVE_DEVICE=/dev/sda BLINUX_ONLINE=1 '$TOOLS/blinux-install' --dry-run"
    [[ "$output" == *"started the installer in BIOS mode"* ]]
    [[ "$output" != *"Where should Blinux be installed?"* ]]
}
