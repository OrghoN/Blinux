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


def test_write_file_long_and_binary(shell, tmp_path):
    content = bytes(range(256)) * 40  # several 2048-character chunks
    shell.write_file(str(tmp_path / "bin"), content)
    assert (tmp_path / "bin").read_bytes() == content


def test_control_sequences_are_dropped(shell):
    assert shell.sh(r"printf 'wayland\033[m\n\033[K'") == "wayland"


def test_systemd_context_markers_are_dropped(shell):
    marker = r"\033]3008;start=1;user=t;type=session\033\\"
    assert shell.sh(rf"printf '{marker}absent\033]3008;end=1\007\n'") == "absent"


@pytest.mark.parametrize("name,argv,hooks", [
    ("zsh", ["-f", "-i"],
     "precmd() { PROMPT='theme> ' }; p2() { PS1='theme2> '; RPROMPT=r }; precmd_functions+=(p2); "
     "zle-line-init() { PROMPT='widget> ' }; zle -N zle-line-init"),
    ("bash", ["--norc", "--noprofile", "-i"], "PROMPT_COMMAND='PS1=\"theme> \"'"),
])
def test_prompt_survives_a_theme_that_redraws_it(name, argv, hooks, tmp_path):
    """powerlevel10k resets PROMPT before every prompt; the harness must win."""
    if not shutil.which(name):
        pytest.skip(f"{name} is not installed")
    vm = VM("harness", str(tmp_path))
    vm.proc = pexpect.spawn(name, argv, timeout=10, env={"TERM": "vt220", "PATH": "/usr/bin:/bin"},
                            cwd=str(tmp_path))
    vm.proc.sendline(hooks)
    vm.set_prompt()
    assert vm.sh("echo one") == "one"
    assert vm.sh("echo two") == "two"
    vm.proc.sendline("exit")
    vm.proc.expect(pexpect.EOF)

