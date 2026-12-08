# Disk fixtures

What the installer sees of the disks, for the dry-run unit tests: `lsblk.json` is `lsblk -J -b -o NAME,PATH,SIZE,FSTYPE,LABEL,PARTLABEL,PARTTYPE,TYPE`, `vda.json` is `sfdisk --json /dev/vda`, and `disks.json`, the disk list the installer reads out, is `lsblk -J -d -b -o NAME,PATH,SIZE,MODEL,TYPE,TRAN,RM,RO`.

- `blank`: an empty 40 GiB disk, as in every QEMU install case without a setup script.
- `dualboot` and `home-existing`: the disk as `tests/fixtures/install/setup/CASE.sh` leaves it, for the install cases of the same names. The `vda.json` files came from running the same `sfdisk` commands on sparse image files.
