"""Drive Blinux in QEMU: serial console through pexpect, keys and screenshots
through QMP, and the guest's sound card recorded to a WAV file."""

from __future__ import annotations

import base64
import glob
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import time
from dataclasses import dataclass, field

import pexpect

OVMF_CANDIDATES = [
    # Arch (edk2-ovmf)
    ("/usr/share/edk2/x64/OVMF_CODE.4m.fd", "/usr/share/edk2/x64/OVMF_VARS.4m.fd"),
    # Debian/Ubuntu (ovmf)
    ("/usr/share/OVMF/OVMF_CODE_4M.fd", "/usr/share/OVMF/OVMF_VARS_4M.fd"),
    ("/usr/share/OVMF/OVMF_CODE.fd", "/usr/share/OVMF/OVMF_VARS.fd"),
]

PROMPT = "BLINUX-TEST# "
# Terminal control sequences: CSI (colours, cursor moves, line erases), and
# OSC and DCS strings, such as the "ESC ] 3008;..." context markers systemd
# prints around sudo and logins.
CSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b[\]P][^\x07\x1b]*(?:\x07|\x1b\\)")


def find_ovmf() -> tuple[str, str]:
    for code, vars_ in OVMF_CANDIDATES:
        if os.path.exists(code) and os.path.exists(vars_):
            return code, vars_
    raise RuntimeError("OVMF not found: install edk2-ovmf (Arch) or ovmf (Ubuntu)")


def extract_from_iso(iso: str, paths: list[str], dest: str) -> list[str]:
    """Copy files out of the ISO with xorriso; returns the local paths."""
    os.makedirs(dest, exist_ok=True)
    out = []
    for p in paths:
        local = os.path.join(dest, os.path.basename(p))
        subprocess.run(
            ["xorriso", "-osirrox", "on", "-indev", iso, "-extract", p, local],
            check=True,
            capture_output=True,
        )
        os.chmod(local, 0o644)
        out.append(local)
    return out


def live_kernel_cmdline(iso: str, work: str) -> str:
    """The speech boot entry's options, plus a serial console for the harness."""
    (entry,) = extract_from_iso(iso, ["/loader/entries/02-archiso-speech-linux.conf"], work)
    with open(entry) as fh:
        for line in fh:
            if line.startswith("options"):
                return line.split(None, 1)[1].strip() + " console=tty0 console=ttyS0,115200"
    raise RuntimeError("no options line in the speech boot entry")


@dataclass
class VM:
    name: str
    artifacts: str
    firmware: str = "uefi"  # or "bios"
    memory: str = "4G"
    cpus: int = 4
    network: bool = True
    disk: str | None = None
    iso: str | None = None
    kernel: tuple[str, str, str] | None = None  # (vmlinuz, initramfs, cmdline)
    extra: list[str] = field(default_factory=list)

    def __post_init__(self) -> None:
        os.makedirs(self.artifacts, exist_ok=True)
        self.wav = os.path.join(self.artifacts, f"{self.name}.wav")
        self.serial_log = os.path.join(self.artifacts, f"{self.name}-serial.log")
        self.qmp_path = os.path.join(self.artifacts, f"{self.name}.qmp")
        self.proc: pexpect.spawn | None = None
        self._qmp: socket.socket | None = None
        self.started = 0.0

    # ------------------------------------------------------------ lifecycle

    def command(self) -> list[str]:
        cmd = [
            "qemu-system-x86_64",
            "-enable-kvm", "-cpu", "host", "-machine", "q35",
            "-m", self.memory, "-smp", str(self.cpus),
            "-display", "none", "-vga", "virtio",
            "-serial", "stdio", "-monitor", "none",
            "-qmp", f"unix:{self.qmp_path},server=on,wait=off",
            "-audiodev", f"wav,id=snd0,path={self.wav},out.frequency=16000,"
                         "out.channels=1,out.format=s16",
            "-device", "intel-hda", "-device", "hda-duplex,audiodev=snd0",
            "-device", "virtio-rng-pci",
        ]
        if self.network:
            cmd += ["-nic", "user,model=virtio-net-pci"]
        else:
            cmd += ["-nic", "none"]
        if self.firmware == "uefi":
            code, vars_template = find_ovmf()
            vars_copy = os.path.join(self.artifacts, f"{self.name}-OVMF_VARS.fd")
            if not os.path.exists(vars_copy):
                shutil.copy(vars_template, vars_copy)
            cmd += [
                "-drive", f"if=pflash,format=raw,readonly=on,file={code}",
                "-drive", f"if=pflash,format=raw,file={vars_copy}",
            ]
        if self.disk:
            cmd += ["-drive", f"file={self.disk},if=virtio,format=qcow2"]
        if self.iso:
            cmd += ["-drive", f"file={self.iso},media=cdrom,readonly=on"]
            cmd += ["-boot", "order=dc" if self.kernel is None else "order=c"]
        if self.kernel:
            vmlinuz, initrd, append = self.kernel
            cmd += ["-kernel", vmlinuz, "-initrd", initrd, "-append", append]
        return cmd + self.extra

    def start(self) -> "VM":
        cmd = self.command()
        with open(os.path.join(self.artifacts, f"{self.name}-qemu.cmd"), "w") as fh:
            fh.write(shlex.join(cmd) + "\n")
        log = open(self.serial_log, "wb")
        self.proc = pexpect.spawn(cmd[0], cmd[1:], timeout=60, logfile=log)
        self.started = time.monotonic()
        return self

    def stop(self) -> None:
        if self.proc and self.proc.isalive():
            try:
                self.qmp("quit")
            except OSError:
                pass
            self.proc.expect(pexpect.EOF, timeout=30)
        if self._qmp:
            self._qmp.close()

    def __enter__(self) -> "VM":
        return self.start()

    def __exit__(self, *exc) -> None:
        if exc[0] is not None:
            try:
                self.screenshot("failure")
            except Exception:
                pass
        self.stop()

    def elapsed(self) -> float:
        return time.monotonic() - self.started

    # ------------------------------------------------------------ QMP

    def qmp(self, command: str, **arguments) -> dict:
        if self._qmp is None:
            deadline = time.monotonic() + 30
            while True:
                try:
                    s = socket.socket(socket.AF_UNIX)
                    s.connect(self.qmp_path)
                    break
                except OSError:
                    if time.monotonic() > deadline:
                        raise
                    time.sleep(0.5)
            self._qmp = s
            self._qmp_file = s.makefile("rw")
            json.loads(self._qmp_file.readline())  # greeting
            self._qmp_send("qmp_capabilities")
        return self._qmp_send(command, **arguments)

    def _qmp_send(self, command: str, **arguments) -> dict:
        msg = {"execute": command}
        if arguments:
            msg["arguments"] = arguments
        self._qmp_file.write(json.dumps(msg) + "\n")
        self._qmp_file.flush()
        while True:
            reply = json.loads(self._qmp_file.readline())
            if "return" in reply or "error" in reply:
                return reply

    def send_keys(self, *keys: str) -> None:
        """send_keys("ctrl", "alt", "f3") presses them together."""
        self.qmp("send-key", keys=[{"type": "qcode", "data": k} for k in keys])

    def screenshot(self, label: str) -> str:
        path = os.path.join(self.artifacts, f"{self.name}-{label}.ppm")
        self.qmp("screendump", filename=path)
        return path

    # ------------------------------------------------------------ serial

    def expect(self, pattern: str, timeout: int = 60) -> str:
        self.proc.expect(pattern, timeout=timeout)
        return self.proc.before.decode(errors="replace")

    def login(self, user: str = "root", password: str = "", timeout: int = 600) -> None:
        """Log in on the serial console and set a prompt we can match."""
        self.expect("login:", timeout=timeout)
        self.proc.sendline(user)
        if password:
            self.expect("Password:")
            self.proc.sendline(password)
        time.sleep(2)
        self.set_prompt()

    def set_prompt(self) -> None:
        """Set PROMPT as the shell's prompt and wait for it.

        zsh's line editor and bash's readline echo what is typed even after
        `stty -echo`, so the prompt is written split in two quoted halves:
        the echo of this line must not match PROMPT, only the prompt itself.
        The serial console is a terminal, so systemd's tools would page and
        colour their output: both are turned off.
        A shell that is still starting (zsh with oh-my-zsh, on a first boot)
        can drop the line, so it is sent again until the prompt appears.
        Themes that redraw the prompt before each command, such as
        powerlevel10k (zsh's precmd hooks and line-editor widgets) or bash's
        PROMPT_COMMAND, would put theirs back, so those hooks are removed."""
        head, tail = PROMPT[:3], PROMPT[3:]
        line = ("precmd_functions=(); unset -f precmd 2>/dev/null; unset PROMPT_COMMAND; "
                "zle -D zle-line-init zle-line-finish zle-keymap-select 2>/dev/null; "
                f"PS1='{head}''{tail}'; PROMPT=\"$PS1\"; unset RPROMPT; stty -echo cols 250; "
                "export SYSTEMD_PAGER=cat PAGER=cat SYSTEMD_COLORS=0 NO_COLOR=1")
        for attempt in range(6):
            self.proc.sendline(line)
            try:
                self.expect(PROMPT, timeout=20)
                return
            except pexpect.TIMEOUT:
                if attempt == 5:
                    raise

    def sh(self, command: str, timeout: int = 120, check: bool = True) -> str:
        """Run a shell command on the serial console; return its output.

        The output is what the command printed between two markers, without
        terminal control sequences (sudo drops the variables that turn them off). Each
        marker is typed with '' inside it, so the echo of the typed line
        never matches. A command of several lines (a heredoc, say) is sent
        base64-encoded and run with eval, because the end marker would
        otherwise land on the heredoc's last line and the shell would wait
        for more input."""
        token, shown = str(int(time.time() * 1000)), command
        if "\n" in command:
            encoded = base64.b64encode(command.encode()).decode()
            command = f'eval "$(printf %s {encoded} | base64 -d)"'
        self.proc.sendline(f"echo __BEGIN_''{token}__; {command}; echo __RC_''{token}__$?")
        self.proc.expect(rf"__BEGIN_{token}__\r*\n", timeout=60)
        self.proc.expect(rf"__RC_{token}__(\d+)", timeout=timeout)
        out = CSI.sub("", self.proc.before.decode(errors="replace")).replace("\r", "")
        rc = int(self.proc.match.group(1))
        # After `systemctl poweroff` the guest may go before printing a prompt.
        self.proc.expect([PROMPT, pexpect.EOF], timeout=30)
        if check and rc != 0:
            raise AssertionError(f"`{shown}` exited {rc}:\n{out}")
        return out.strip()

    def write_file(self, path: str, content: str | bytes) -> None:
        """Write CONTENT to PATH in the guest: base64, in lines short enough
        for the line editor and the serial port."""
        data = content.encode() if isinstance(content, str) else content
        encoded = base64.b64encode(data).decode()
        q, tmp = shlex.quote(path), shlex.quote(path + ".b64")
        self.sh(f"mkdir -p {shlex.quote(os.path.dirname(path))} && : > {tmp}")
        for i in range(0, len(encoded), 2048):
            self.sh(f"printf %s {encoded[i:i + 2048]} >> {tmp}")
        self.sh(f"base64 -d {tmp} > {q} && rm {tmp}")


def make_disk(path: str, size: str = "40G") -> str:
    subprocess.run(["qemu-img", "create", "-f", "qcow2", path, size], check=True, capture_output=True)
    return path


def newest_iso(out_dir: str = "out") -> str | None:
    isos = sorted(glob.glob(os.path.join(out_dir, "blinux-*.iso")), key=os.path.getmtime)
    return isos[-1] if isos else None
