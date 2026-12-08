#!/usr/bin/env bash
# Runs in the live system before the dualboot case's install: a disk laid out
# like a Windows install (EFI system partition, Microsoft reserved, NTFS) with
# 60 GiB free after it. Matches tests/fixtures/disks/dualboot.
set -euo pipefail
sfdisk -q /dev/vda <<'SFDISK'
label: gpt
size=100MiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="EFI system partition"
size=16MiB, type=E3C9E316-0B5C-4DB8-817D-F92DF00215AE, name="Microsoft reserved partition"
size=20GiB, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name="Basic data partition"
SFDISK
udevadm settle
mkfs.fat -F 32 -n SYSTEM /dev/vda1
mkfs.ntfs -Q -L Windows /dev/vda3
mkdir -p /tmp/esp /tmp/win
mount /dev/vda1 /tmp/esp
mkdir -p /tmp/esp/EFI/Microsoft/Boot
echo "stands in for Windows Boot Manager" >/tmp/esp/EFI/Microsoft/Boot/bootmgfw.efi
umount /tmp/esp
mount /dev/vda3 /tmp/win
echo "Windows files" >/tmp/win/blinux-test-marker.txt
umount /tmp/win
