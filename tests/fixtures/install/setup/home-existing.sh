#!/usr/bin/env bash
# Runs in the live system before the home-existing case's install: an old
# Linux system partition, and an encrypted home kept from it, holding the
# user's files under another user number. Matches tests/fixtures/disks/home-existing.
set -euo pipefail
sfdisk -q /dev/vda <<'SFDISK'
label: gpt
size=30GiB, type=4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709, name=oldlinux
size=10GiB, type=933AC7E1-2EB4-4F13-B844-0E14E2AEF915, name=oldhome
SFDISK
udevadm settle
mkfs.ext4 -q -L oldlinux /dev/vda1
printf %s old-home-passphrase | cryptsetup luksFormat --type luks2 --batch-mode --key-file=- /dev/vda2
printf %s old-home-passphrase | cryptsetup open --key-file=- /dev/vda2 oldhome
mkfs.ext4 -q /dev/mapper/oldhome
mkdir -p /tmp/home
mount /dev/mapper/oldhome /tmp/home
mkdir /tmp/home/tester
echo kept >/tmp/home/tester/keep.txt
chown -R 1234:1234 /tmp/home/tester
umount /tmp/home
cryptsetup close oldhome
