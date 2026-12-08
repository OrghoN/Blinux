"""Install a fixture case into a fresh disk image and boot the result."""

from __future__ import annotations

import contextlib
import io
import json
import os
import tarfile
import threading
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

from .vm import VM, make_disk

TEST_PASSWORD = "blinux-test"
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# Cases that start from a disk with other systems on it: the live system runs
# tests/fixtures/install/setup/CASE.sh before the install, on a disk this big.
SETUP_DIR = os.path.join(REPO, "tests", "fixtures", "install", "setup")
DISK_SIZES = {"dualboot": "80G", "home-existing": "60G"}


def overlay_tools(vm: VM) -> None:
    """Put this checkout's installer over the ISO's copy in the live system,
    where blinux-tools installs it. Only with BLINUX_TEST_OVERLAY=1: it tests
    an installer change against an existing ISO, without rebuilding it. The
    installed system still gets the blinux-tools package on the ISO."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for d, dest, suffix in (("tools/bin", "usr/bin", ""), ("tools/lib", "usr/lib/blinux", ".sh"),
                                ("packages", "usr/share/blinux/packages", ".txt")):
            for f in sorted(os.listdir(os.path.join(REPO, d))):
                if f.endswith(suffix):
                    tar.add(os.path.join(REPO, d, f), arcname=f"{dest}/{f}")
        tar.add(os.path.join(REPO, "tools/share/install-config.schema.json"),
                arcname="usr/share/blinux/install-config.schema.json")
    vm.write_file("/root/overlay.tar.gz", buf.getvalue())
    vm.sh("tar -xzf /root/overlay.tar.gz -C / --no-same-owner")


@contextlib.contextmanager
def local_repo():
    """With BLINUX_TEST_REPO=DIR (a built repo, such as repo/x86_64), serve DIR
    to the VM and yield the installer's environment to use it as [blinux]: the
    optional stacks then come from it, not from the GitHub release that only
    exists once packages are signed. Without it, yield nothing."""
    path = os.environ.get("BLINUX_TEST_REPO")
    if not path:
        yield ""
        return
    path = os.path.abspath(path)
    if not os.path.isfile(os.path.join(path, "blinux.db")):
        raise FileNotFoundError(f"BLINUX_TEST_REPO={path} has no blinux.db")

    class Quiet(SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass

    # 10.0.2.2 is the host as seen from QEMU's user-mode network.
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Quiet, directory=path))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        yield f"BLINUX_SERVER=http://10.0.2.2:{server.server_address[1]} "
    finally:
        server.shutdown()


def install_case(name: str, case: dict, iso: str, live_kernel, artifacts: str,
                 dotfiles_url: str | None = None) -> str:
    """Run blinux-install --config for CASE on a new disk; return the disk path."""
    disk = make_disk(os.path.join(artifacts, f"{name}.qcow2"), DISK_SIZES.get(name, "40G"))
    online = name != "offline"
    case = dict(case)
    if dotfiles_url and case.get("dotfiles", {}).get("enabled"):
        case["dotfiles"]["url"] = dotfiles_url
    with VM(f"{name}-install", artifacts, firmware=case.get("firmware", "uefi"),
            network=online, disk=disk, iso=iso, kernel=live_kernel) as vm:
        vm.login("root", timeout=600)
        if os.environ.get("BLINUX_TEST_OVERLAY") == "1":
            overlay_tools(vm)
        setup = os.path.join(SETUP_DIR, f"{name}.sh")
        if os.path.exists(setup):
            with open(setup) as fh:
                vm.write_file("/root/setup.sh", fh.read())
            vm.sh("bash /root/setup.sh >/root/setup.out 2>&1 || { tail -n 20 /root/setup.out; false; }",
                  timeout=600)
        vm.write_file("/root/case.json", json.dumps(case, indent=2))
        # Success is judged by the installer's last line: tee's exit status hides its own.
        with local_repo() as env:
            out = vm.sh(f"{env}blinux-install --config /root/case.json 2>&1 | tee /root/install.out",
                        timeout=3 * 3600, check=False)
        if "Installation complete." not in out:
            log = vm.sh("tail -n 60 /var/log/blinux-install.log", check=False)
            raise AssertionError(f"the install failed:\n{out[-2000:]}\n"
                                 f"--- last 60 lines of /var/log/blinux-install.log:\n{log}")
        prepare_first_boot(vm, case)
        vm.sh("systemctl poweroff", check=False, timeout=30)
    return disk


def prepare_first_boot(vm: VM, case: dict) -> None:
    """Test-only changes to the installed system: a serial console so the
    harness can log in, and nothing else."""
    # By label, not number: installs next to other systems take whatever
    # numbers are free. Boot entries live on blinux-boot when Blinux shares
    # another system's EFI partition, else on its own EFI or boot partition.
    root_part = "/dev/disk/by-partlabel/blinux"
    boot_part = vm.sh("for l in blinux-boot EFI boot; do "
                      "[ -e /dev/disk/by-partlabel/$l ] && { echo /dev/disk/by-partlabel/$l; break; }; done")
    if case.get("encrypt"):
        vm.sh(f"printf %s {json.dumps(case['passphrase'])} | "
              f"cryptsetup open --key-file=- {root_part} blinuxroot")
        root_part = "/dev/mapper/blinuxroot"
    vm.sh(f"mount {root_part} /mnt && mount {boot_part} /mnt/boot")
    if case.get("firmware", "uefi") == "uefi":
        vm.sh("sed -i 's/^options .*/& console=tty0 console=ttyS0,115200/' "
              "/mnt/boot/loader/entries/blinux.conf")
    else:
        vm.sh("sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=\"/&console=tty0 console=ttyS0,115200 /' "
              "/mnt/etc/default/grub && arch-chroot /mnt grub-mkconfig -o /boot/grub/grub.cfg")
    vm.sh("umount -R /mnt")
    if case.get("encrypt"):
        vm.sh("cryptsetup close blinuxroot")


def boot_installed(name: str, case: dict, disk: str, artifacts: str, label: str = "boot",
                   network: bool = True) -> VM:
    vm = VM(f"{name}-{label}", artifacts, firmware=case.get("firmware", "uefi"),
            network=network, disk=disk)
    vm.start()
    if case.get("encrypt"):
        vm.expect("passphrase", timeout=300)
        vm.proc.sendline(case["passphrase"])
    elif home_passphrase_at_boot(case):
        # systemd asks for a kept encrypted home's passphrase, on the console.
        vm.expect("passphrase", timeout=300)
        vm.proc.sendline(case["home"]["passphrase"])
    return vm


def home_passphrase_at_boot(case: dict) -> bool:
    home = case.get("home", {})
    return (home.get("mode") == "existing" and home.get("keep", True)
            and bool(home.get("passphrase")) and not case.get("encrypt"))
