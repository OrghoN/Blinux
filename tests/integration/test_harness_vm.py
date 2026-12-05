"""Fast checks of the serial-console helpers (no VM needed).

A local zsh and bash stand in for the guest's login shell: both echo the typed
line from their own line editor, as the live ISO's zsh did on the serial
console, which is what broke the first QEMU run."""

import shutil

import pexpect
import pytest

from harness.vm import PROMPT, VM


@pytest.fixture(params=["zsh", "bash"])
def shell(request, tmp_path):
    if not shutil.which(request.param):
        pytest.skip(f"{request.param} is not installed")
    argv = ["-f", "-i"] if request.param == "zsh" else ["--norc", "--noprofile", "-i"]
    vm = VM("harness", str(tmp_path))
    vm.proc = pexpect.spawn(request.param, argv, timeout=10, env={"TERM": "vt220", "PATH": "/usr/bin:/bin"},
                            cwd=str(tmp_path))
    vm.set_prompt()
    yield vm
    vm.proc.sendline("exit")
    vm.proc.expect(pexpect.EOF)


def test_first_output_is_only_the_command_output(shell):
    assert shell.sh("echo hello") == "hello"
    assert shell.sh("printf 'a\\nb\\n'") == "a\nb"


def test_prompt_text_in_output_is_kept(shell):
    assert shell.sh(f"echo '{PROMPT.strip()}'") == PROMPT.strip()


def test_exit_status(shell):
    assert shell.sh("false", check=False) == ""
    with pytest.raises(AssertionError, match="exited 3"):
        shell.sh("(exit 3)")


def test_heredoc(shell):
    assert shell.sh("cat <<'EOF'\none $HOME\ntwo\nEOF") == "one $HOME\ntwo"


def test_write_file(shell, tmp_path):
    content = 'line "one" $HOME `x`\nBLINUX_EOF\n\'quoted\'\n'
    shell.write_file(str(tmp_path / "sub" / "f.txt"), content)
    assert (tmp_path / "sub" / "f.txt").read_text() == content
