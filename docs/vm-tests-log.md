# Log: getting the QEMU tests to pass

2026-12-04 to 12-05. You asked me to run whatever doesn't need sudo, commit and push as needed, and get the virtual machine tests passing, and to stop for anything that needs sudo or your keys. This is what I did, in order. The logs named here are in `logs/` (`20-` onwards are mine). The earlier rounds are in [iso-fixes-log.md](iso-fixes-log.md). The state afterwards is in [repo-state.md](repo-state.md), and what you do next is in [next-steps.md](next-steps.md).

## Where it started

Your `logs/05-test-iso-minimal.log`, at `268ae5e`, after the harness fixes: `17 passed, 1 error`. The error was the install itself, at step 3 of 11, installing the base system: `That step failed. The last lines of the log say:` and then nothing, and `The full log is in /dev/null.`

## How I tested without rebuilding the ISO

Building an ISO needs sudo (mkarchiso). But almost everything that failed was in the installer, and the installer is just files in the live system. So I added `BLINUX_TEST_OVERLAY=1` to the harness: before installing, it copies this checkout's `tools/` and `packages/` into the live system, where the `blinux-tools` package puts them. That let me test each installer fix against your existing ISO in a few minutes. The installed system still gets the `blinux-tools` package on the ISO, so a rebuilt ISO is still needed to ship the fixes; CI builds one on every push.

For the problems inside the installed system I booted the test's own disk images in QEMU with a copy-on-write overlay and ran commands on the serial console, with short Python scripts using the harness. All of it ran as your user, with KVM. Nothing needed sudo.

## 1. The installer logged to /dev/null (`8c4eabf`)

`blinux-install` sets `LOG_FILE="${LOG_FILE:-/var/log/blinux-install.log}"`, but only after sourcing `common.sh`, which sets `LOG_FILE=/dev/null` for the other tools. So every real install logged nothing, and a failed step had nothing to read out. The installer now reads `LOG_FILE` before sourcing anything. A unit test runs the top of the script and checks the default; it fails on the old code.

## 2. pipewire-pulse against pulseaudio (`8c4eabf`)

With the log back, step 3's error was:

```text
:: pipewire-pulse-1:1.6.12-1 and pulseaudio-17.0+r134+g77d25a1e6-2 are in conflict
```

Arch now has real packages named after two virtual dependencies, each pulling in Arch's default sound stack: `pulse-native-provider` (depends on `pipewire-pulse`) and `pipewire-session-manager` (depends on `wireplumber`). When pacman resolves a dependency, it takes a package with that exact name over one that only provides it, unless a provider is already in the transaction. `gnome-settings-daemon` asks for `pulse-native-provider`, and pacman reaches it through `gdm` long before `blinux-base`'s own `pulseaudio`. So the base install pulled in both sound servers and stopped. The same happened with `wireplumber` against `pipewire-media-session`.

**Fix:** `packages/providers.txt` lists `pulseaudio` and `pipewire-media-session`, and everything that installs the base system names them first: the installer (`base_targets` in `tools/lib/packages.sh`), the ISO's offline cache (`build-iso.sh`), and the resolution matrix. Resolved against your ISO's offline repository, that removes `pipewire-pulse`, `pulse-native-provider`, `pipewire-session-manager` and `wireplumber`. A lint rule checks that every name in `providers.txt` is in `base.txt`.

**Why the tests passed it:** `resolve-matrix.sh` said it "catches conflicts", but `pacman -Sp` never checks them. It now checks each resolved set: two packages where one conflicts with the other's name or with something it provides. With the old order it fails all 48 combinations, on exactly these two pairs (`logs/20-resolve-matrix-old-order.log`). With the new order, 48 of 48 pass (`logs/20-resolve-matrix.log`). I ran it in a user namespace, without sudo.

The live ISO itself was fine: it doesn't install GNOME. Only the install was affected.

## 3. Terminal codes in command output (`d101f08`)

With the base system installing, the minimal install completed and its first boot got as far as checking the session type, which came back as `wayland` followed by escape codes. The serial console is a terminal, so systemd's tools colour and page their output, and systemd also prints `ESC ] 3008;...` markers around `sudo`. The harness now turns paging and colours off when it sets the prompt, and strips CSI, OSC and DCS sequences from every command's output, since `sudo` drops the variables that turn them off.

At that point the minimal case passed: all 24 tests (`logs/25-overlay-test-iso-minimal.log`). I committed and pushed `8c4eabf` and `d101f08`.

Also in `d101f08`: a failed install now shows the last 60 lines of `/var/log/blinux-install.log`, and `write_file` sends files in 2048-character lines.

## 4. Offline installs: an empty keyring

The `offline` case (no network) stopped at step 3 again, this time with `required key missing from keyring`. Two findings:

- **The live system's keyring was empty.** Arch's releng profile, which Blinux's `profile/` copies, enables `systemd-time-wait-sync.service`, so `time-sync.target` waits until the clock is synced over the network. `pacman-init.service`, which fills the keyring, waits for `time-sync.target`. Offline, it never runs. `systemctl list-jobs` showed it waiting.
- **pacstrap checks signatures against the live system's keyring, not the new system's.** pacman's `--root` moves the database into the new root, but not `GPGDir`. So `pacstrap -K` (a fresh keyring in the target) didn't help, and online installs had only worked because `pacman-init` had run.

**Fix:** before pacstrap, the installer fills the live system's keyring with `pacman-key --init` and `--populate` when it holds no keys. The keys come from `archlinux-keyring`, which is on the medium. I tested that by hand in an offline live VM first: pacstrap then worked, and the new system got its 183 keys too, from `archlinux-keyring`'s install hook. (My first attempt filled the new system's keyring instead. It made no difference, which is how I found the `GPGDir` behaviour.)

## 5. Offline installs: no record of the graphics driver

With that, the offline install completed, but the installed system had no `/etc/blinux/graphics`. The case asks for NVIDIA with no network; the installer correctly skipped the driver and said the open drivers stay in use, but then returned before setting them up and writing the file that `blinux-drivers` and the first boot read. It now falls through to the open drivers and records `open`. A unit test checks this and fails on the old code.

## 6. Console speech didn't work, in three ways

The `console-speech` case checks the TTY hand-off: from the desktop, Ctrl+Alt+F3 must speak (espeakup), and Ctrl+Alt+F1 must bring desktop speech back. [build-plan.md](build-plan.md) said the design was "to try out, not something already shown to work". It didn't work. I booted the installed disk and tried each path, measuring speech in the recording:

| Design | Desktop | tty3 | Desktop again |
| --- | --- | --- | --- |
| As built: espeakup through a shared socket `/tmp/blinux-pulse.sock`, opened by a drop-in in `/etc/pulse/default.pa.d/` | speaks | **silent** | — |
| espeakup straight to the sound card (ALSA), no PulseAudio | speaks | speaks (5.6 s) | **silent**: espeakup holds the card |
| Shared socket, user in the `audio` group | speaks | speaks (5.9 s), when the user's PulseAudio got the socket | speaks |
| **Chosen:** espeakup to the user's own socket, `/run/user/UID/pulse/native`, with the user's cookie; user in `audio` | speaks | speaks (5.9 s) | speaks (1.2 s) |

What was wrong with the original:

- **No `audio` group.** On a text console, the desktop session is no longer the active session on the seat, and logind takes its access to `/dev/snd` away. The user's PulseAudio then can't play, so neither can espeakup through it. In the `audio` group, it keeps the access.
- **The shared socket went to the wrong PulseAudio.** Every PulseAudio on the system loads `/etc/pulse/default.pa.d/`, GDM's greeter included. The greeter starts first and takes `/tmp/blinux-pulse.sock`; the user's PulseAudio can't. `ls -la` showed the socket owned by `gdm-greeter`.
- **The cookie was created by root.** With the chosen design, espeakup starts at boot, before the user has ever logged in, and PulseAudio's library, running as root, created `~/.config/pulse/cookie`, and the folder, owned by root. The user's own PulseAudio then couldn't start (`Permission denied`). An `ExecStartPre` in the drop-in now creates the cookie as the user, first.

**Fix:** `blinux-console-speech enable --user NAME` writes one espeakup drop-in for that user, adds them to `audio`, removes the old `/etc/pulse` drop-in if present, and enables espeakup. `disable` undoes it, including the group. The installer passes the user it creates; on a running system `SUDO_USER` is the default. The two template files in `config/usr/share/blinux/console-speech/` are gone. Seven unit tests cover it. The design notes in [build-plan.md](build-plan.md#5-audio-and-speech) are updated.

**A limit this left:** with nobody logged in, console speech had nothing to speak through. You asked for speech then too: [section 12](#12-console-speech-with-nobody-logged-in) replaces this design.

## 7. The GDM greeter check was too tight

With console speech fixed, the `console-speech` case failed its first check: `the GDM greeter is silent`, with 0.85 s of speech where it wanted more than 1 s. The greeter says one thing, the selected user's name, and I measured 0.85 to 1.1 s of it across runs. It had passed before because the old design's espeakup spoke through the greeter's PulseAudio at boot, and that counted too. The check now uses the 0.5 s bar the test's other speech checks use, which still fails on a silent greeter.

## 8. A dropped prompt

Once, the harness's prompt line was typed before the installed system's zsh, with oh-my-zsh on a first boot, was ready, and was lost. `set_prompt` now sends it again, up to 6 times, until the prompt appears.

## 9. The accessibility tests

`make test-a11y` (`logs/38-overlay-a11y.log`) failed 2 of 4, on three faults in the tests, none in Blinux:

- **The wrong environment.** The serial shell copied its session variables from gnome-shell's process, which doesn't have `WAYLAND_DISPLAY`, since gnome-shell creates it. Apps started from the test couldn't open a display (`Unsupported or missing session type 'tty'`), and Orca couldn't reach the desktop. The variables now come from the user's systemd manager, which has them all.
- **Files has another name.** GTK apps can register on AT-SPI under their application ID: Files is `org.gnome.Nautilus`, not `nautilus`. The check accepts either.
- **The overview was already open.** GNOME opens the Activities overview at login. The test pressed Super to open it, which closed it, so "console" was typed into nothing. Screenshots showed this. The test now presses Escape first.
- **Orca is a systemd user service, with `Restart=always`.** The test started its own Orca with a debug log; the service's Orca replaced it within seconds, so the log ended at startup. A drop-in under `/run` now gives the service's Orca the debug file, until the next reboot.

Then all 4 passed (`logs/41-overlay-a11y.log`), committed as `1cd36e4`.

## 10. The optional stacks, before the signed repository exists

The `all-stacks` and `nvidia-cuda` cases install optional stacks from `[blinux]`, which is the GitHub release `repo`. That release doesn't exist until step 6's signing key lets `testing-repo` publish it. So I added `BLINUX_TEST_REPO=DIR` to the harness: it serves a built repository, here your `repo/x86_64`, to the VM, and the installer uses it as `[blinux]`. `release.yml`'s test job now does the same with the release's own packages, which before were only published after the tests passed: its first release would have failed.

With that, `all-stacks` installed, but its first boot never got a prompt (`logs/44-overlay-localrepo-stacks.log`), for two reasons:

- **powerlevel10k's configuration wizard.** The dotfiles fixture chose the p10k theme but never loaded `~/.p10k.zsh`, so p10k started its interactive wizard at login, and the harness's keystrokes answered its questions in a loop. Your real dotfiles load it. The fixture now does too.
- **p10k redraws the prompt.** Even past the wizard, p10k resets `PROMPT` before each prompt, so the harness never saw its own. `set_prompt` now also clears zsh's prompt hooks and bash's `PROMPT_COMMAND`. A new self-test, with a zsh and a bash that redraw their prompt, fails on the old code and passes now.

I checked both fixes on the installed `all-stacks` disk: no wizard, and the harness's prompt held. Committed as `79554e2`.

## 11. Hosting the ISO

You chose Cloudflare R2 for the ISO, with the checksums and signatures on the GitHub release. `release.yml` now uploads the signed ISO with the new `scripts/publish-iso.sh` (5 unit tests), checks that the public copy is the right size, and keeps the two newest releases in the bucket, inside R2's free 10 GB. The draft release links to the ISO and carries `sha256sums`, `b2sums`, the two signatures and the checklist. The 2 GiB size check is now a 4.5 GiB one, and the README explains downloading and verifying. Setting up the bucket and credentials is [step 10](next-steps.md#10-set-up-iso-hosting-on-cloudflare-r2).

## 12. Console speech with nobody logged in

You asked for console speech with nobody logged in. Section 6's design couldn't do that: espeakup spoke only through the user's PulseAudio. Speaking straight to the card works with nobody logged in, but espeakup holding the card had silenced the desktop. So `blinux-espeakup-router.service` now switches espeakup to whoever has the card, following the session in front on seat0:

- the PulseAudio of the session in front, when it's running
- straight to the card when no session is in front, or a console session has no PulseAudio
- stopped on a desktop or login screen whose PulseAudio is about to start

The user is no longer added to `audio`: their PulseAudio must let go of the card when their session leaves the screen.

Three more problems came up in QEMU on the way, on a copy of the `console-speech` install:

- **espeakup was silent on the card.** With `pulseaudio-alsa` installed, ALSA's default device is PulseAudio. On this route there's none, so espeakup's `HOME` there holds an `.asoundrc` that makes `default` the card's own device. Typed letters were then spoken (0.45 s, 0.30 s).
- **The switch to a console wasn't announced.** speakup announces it straight away, before the router has restarted espeakup. The router now reads out the console's current line, the login prompt for example, through speakup's `synth_direct`.
- **The router could hang for 90 seconds.** espeakup connected to a PulseAudio whose session had just left the screen sometimes ignored SIGTERM, and `systemctl restart` waited out systemd's default stop timeout. The drop-in now sets `TimeoutStopSec=2`.

Then every state, in one run (the numbers from a second run, which added the Tab presses, are within 0.05 s of the first):

| State | Speech |
| --- | --- |
| tty3, nobody logged in since boot | 1.40 s |
| Back on the login screen, after pressing Tab | 1.15 s |
| The desktop | 1.15 s |
| tty3, while logged in | 1.35 s |
| Back on the desktop | 1.50 s, then 1.15 s from `spd-say` |
| tty3, after logging out | 1.40 s |
| Back on the login screen, after pressing Tab | 1.20 s |
| The desktop, after logging in again | 1.15 s |

The full output is in `logs/51-console-speech-states.log`. Orca on the login screen says nothing when you switch back to it, but speaks at the next focus change. Whether the earlier designs differed here wasn't measured.

The `console-speech` QEMU case now also logs out and checks tty3, and checks that the router, not espeakup, is enabled. Ten unit tests cover `blinux-console-speech` and the router's choice in each state.


## 13. NVIDIA on UEFI stopped the install

The first `nvidia-cuda` run (`logs/44-overlay-localrepo-stacks.log`) downloaded CUDA for 23 minutes, then stopped at step 8 of 11 with `grub-mkconfig: /boot/grub/grub.cfg.new: No such file or directory`. UEFI installs boot with systemd-boot, but the `grub` package is installed too, so `/etc/default/grub` exists. The NVIDIA setup added `nvidia_drm.modeset=1` there and then rebuilt GRUB's config, though GRUB was never set up as the boot loader. It would have stopped every real UEFI install that chose NVIDIA, and `blinux-drivers` on such a system too. It now rebuilds GRUB's config only when `/boot/grub` exists. A unit test fails on the old code. Committed as `acbdc85`. With that and the p10k fix, both cases passed (`logs/50-overlay-localrepo-stacks.log`: 2 passed, in 38 minutes).

## CI

- `268ae5e` (your push): `packages` and `iso` passed; `integration-smoke` failed on the step-3 conflict, as locally.
- `d101f08` (my push): `packages` failed downloading `fastjet-3.5.1.tar.gz`: `fastjet.fr` didn't answer GitHub's runner for 9 minutes. It answers from here, and earlier runs built fastjet, so it was the server, not the repository.
- `99822df` (my push): **everything passed, `integration-smoke` included.** That's the first fully green `ci` run: CI built an ISO with the fixed installer, installed the `minimal` case from it, and booted it, with no overlay.

## Results

| Run | Result | Log |
| --- | --- | --- |
| `minimal`, `encrypted`, `bios`, `console-speech`, `offline`, with the live tests, on UEFI and BIOS | 30 passed | `logs/34-overlay-all-offline-cases.log` |
| Accessibility tests | 4 passed | `logs/41-overlay-a11y.log` |
| `all-stacks`, `nvidia-cuda`, from your local repository | First run: `all-stacks` failed on the p10k fixture, `nvidia-cuda` on the GRUB bug (section 13). After both fixes: **2 passed** | `logs/44-overlay-localrepo-stacks.log`, then `logs/50-overlay-localrepo-stacks.log` |
| Lint, unit tests, harness self-tests | Pass | `logs/46-lint.log`, `logs/36-unit*.log`, `logs/45-harness.log` (23 tests) |
| CI at `99822df` | All passed | — |

All of these ran against your 2026-12-04 ISO with `BLINUX_TEST_OVERLAY=1`, and `all-stacks` and `nvidia-cuda` with `BLINUX_TEST_REPO=repo/x86_64` too. So every install case has now passed once. [Step 5](next-steps.md#5-qemu-tests-on-the-new-iso) runs them all again on a rebuilt ISO, without it.
