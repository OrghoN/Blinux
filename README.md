# Blinux

Blinux is a Linux distribution for blind and visually impaired people, built on Arch Linux. It talks from the first boot menu to the finished desktop, so it can be installed and used without sight.

- **Desktop:** GNOME on Wayland with the Orca screen reader. XWayland runs X11-only programs.
- **Console and installer:** espeakup, the speakup screen reader with the eSpeak NG voice, the same talking console the Arch ISO uses.
- **Audio:** PulseAudio is the sound server, so espeakup, Orca (through speech-dispatcher) and Emacspeak can all speak. PipeWire runs alongside it only for screen capture and video.
- **Coding and technical reading:** Emacs with Emacspeak, and AsTeR for spoken mathematics, both built from source following T.V. Raman's [Emacspeak manual](https://tvraman.github.io/emacspeak/manual/Quick-Installation.html) and [blog](https://emacspeak.blogspot.com/2022).
- **Shell and packages:** zsh with oh-my-zsh, and the yay AUR helper ready from the first login.
- **Science stacks:** optional tools for high energy physics and machine learning.
- **Dotfiles:** it's designed to work with the [`OrghoN/.dotfiles`](https://github.com/OrghoN/.dotfiles) repository, and can set up any other.

This README is written to be read with a screen reader: every step is plain text followed by the exact commands, in order. The full design is in [docs/build-plan.md](docs/build-plan.md), and a record of how it was built is in [docs/build-log.md](docs/build-log.md).

## Project status

Blinux's first release, [v0.1.0](https://github.com/OrghoN/Blinux/releases/tag/v0.1.0), came out on 1 January 2027, with an ISO to download. It's an early version: install it on a computer whose files you've backed up. As of that release:

- **Works and is tested automatically:** every package builds and passes its smoke test, and the ISO builds, locally and in CI. In QEMU, the live system speaks, and every install case passes on both UEFI and BIOS: minimal, encrypted, offline, console speech, all optional stacks, and NVIDIA with CUDA. Orca, AT-SPI and Emacspeak pass their tests in the installed desktop.
- **Tested on a real computer:** v0.1.0 has been tried on one, and everything tried there worked, speech included.
- **Not yet done:** building DECtalk for AsTeR. The [release notes](https://github.com/OrghoN/Blinux/releases/tag/v0.1.0) list the known issues.
- **The stable `[blinux]` repository is online.** The installer downloads the optional stacks from it, and installed systems get their Blinux updates there (see [Releases and package repositories](#releases-and-package-repositories)).

The detailed state is in [docs/repo-state.md](docs/repo-state.md), and the remaining steps in [docs/next-steps.md](docs/next-steps.md).

## Quickstart

You don't need to build anything: [download the v0.1.0 ISO](#downloading-a-release), [write it to a USB stick](#writing-the-usb-stick), then carry on below from booting the computer.

To build your own instead, you need an Arch Linux machine with about 30 gigabytes free and sudo. Build the packages and the ISO. The first build takes hours, mostly compiling AUR packages:

```sh
sudo pacman -S --needed archiso devtools arch-install-scripts git rsync
git clone https://github.com/OrghoN/Blinux.git
cd Blinux
make repo
make iso
```

Find the USB stick's name with `lsblk`, then write the ISO to it. Everything on the stick is erased. Replace `sdX` with the stick's name:

```sh
lsblk -d -o NAME,SIZE,MODEL,TRAN
sudo dd if="$(ls -t out/blinux-*.iso | head -n 1)" of=/dev/sdX bs=4M status=progress oflag=sync
```

Boot the computer from the stick and wait: after a beep, the speech entry starts by itself after 5 seconds, and you hear a welcome message. For Wi-Fi, connect with `iwctl`; Ethernet connects by itself, and the base system installs without any network. Then start the installer, answer its spoken questions, and type install when it reads back the summary:

```sh
blinux-install
```

Remove the stick and reboot. Orca speaks at the login screen. The sections below explain each step in more detail.

## Who Blinux is for

Blinux is opinionated: it's one blind developer's working setup, made installable. It suits you well if you:

- **Are blind or visually impaired and want a system that talks from the very first boot,** with no sighted help needed to install it, including disk encryption and graphics drivers.
- **Are comfortable on the command line.** The installer, the setup helpers, and most troubleshooting are text commands spoken by espeakup.
- **Want Arch Linux:** a rolling release, current packages, the AUR through yay, and the Arch Wiki as documentation.
- **Write code or read technical material,** especially in Emacs: Emacspeak and AsTeR are first-class here, not afterthoughts, and spoken LaTeX math works out of the box.
- **Work in high energy physics or machine learning,** and want ROOT, Pythia8, FastJet, PyTorch and Jupyter one package away.
- **Prefer GNOME with Orca** as the graphical desktop.

It is not a good fit if you:

- **Want a beginner's distribution, or one you never have to maintain.** Arch updates constantly, and an update can occasionally need manual attention. Fedora, Ubuntu, or a distribution focused on ease of use will ask less of you.
- **Need long-term stability,** for example a machine that must keep working unchanged for years, or one run by an organisation with change control.
- **Prefer another desktop or screen reader setup,** such as KDE with Orca, MATE, or the Fenrir console screen reader. Blinux is built and tested around GNOME, Orca, espeakup and Emacspeak only.
- **Need PipeWire as the sound server.** Blinux deliberately keeps PulseAudio, and installing `pipewire-pulse` breaks its speech setup.
- **Use a braille display as your main output.** liblouis comes with the documents stack, but braille displays aren't configured or tested.
- **Need a voice other than eSpeak NG out of the box.** Other speech-dispatcher voices can be installed, but aren't set up or tested. DECtalk is only for AsTeR, and only if you're entitled to use it.
- **Use a computer that isn't x86_64,** such as ARM or Apple Silicon. Only x86_64 is built.

## What Blinux is

Blinux talks from the moment it boots, and nothing on the way to a working desktop needs sight:

- **Boot menu:** the speech entry is the default on every boot loader, with a 5 second timeout, so you can just wait.
- **Live system and installer:** espeakup, the speakup console screen reader with the eSpeak NG voice, reads everything. The installer, `blinux-install`, asks one question at a time and reads every option with its number.
- **Desktop:** GNOME on Wayland, with Orca speaking at the login screen and after you log in. X11-only programs still work through XWayland.
- **Audio:** PulseAudio is the sound server. PipeWire runs alongside it only for screen capture and video. `pipewire-pulse` is never installed, so the two never fight over the sound card. Orca speaks through speech-dispatcher, which uses eSpeak NG and PulseAudio.
- **Console speech after install:** off by default, as on the author's machine. One command turns it on, and then espeakup speaks on the text consoles, whether anyone is logged in or not.
- **Editor:** Emacs with Emacspeak in `/opt/emacspeak`, using the same eSpeak NG voice. Emacspeak's math server (MathJax with the Speech Rule Engine) reads LaTeX formulas.
- **AsTeR:** spoken math for whole LaTeX documents, in `/opt/emacspeak/aster-math`, speaking with Software DECtalk. It's an optional stack. DECtalk itself is proprietary, so Blinux doesn't distribute it: `blinux-aster-setup` builds it on your own computer if you're entitled to use it.
- **Shell and packages:** zsh with oh-my-zsh and a plain prompt that reads cleanly. yay is ready to use for AUR packages.
- **Dotfiles:** the installer can clone a dotfiles repository and link it into place, the way `OrghoN/.dotfiles` expects.

What gets installed comes in two layers.

- **Base stack:** always installed, and carried on the ISO so it installs without a network. It covers the system, audio and speech, GNOME, zsh, Emacs with Emacspeak, yay and core development tools.
- **Optional stacks:** chosen in the installer, and installable at any time later:
  - `blinux-aster`: AsTeR spoken math (its DECtalk voice is built locally by `blinux-aster-setup`)
  - `blinux-docs`: TeX Live, pandoc and liblouis braille translation
  - `blinux-hep`: ROOT, Pythia8, FastJet, HepMC3 and Apptainer. Geant4, LHAPDF and FastJet contrib are left out: Geant4 takes hours to build, and the other two download from HepForge, which blocks unattended downloads. Install them yourself with `yay -S geant4 lhapdf fastjet-contrib` if you need them. For uproot, awkward and hist, use `uv pip install uproot awkward hist` in each project
  - `blinux-ml`: PyTorch, scikit-learn, pandas, Jupyter
  - `blinux-ml-cuda`: the same with GPU PyTorch
- **Graphics drivers:** an install-time choice. Open source drivers are the default; NVIDIA proprietary, or NVIDIA with CUDA, are downloaded during installation. They're never on the ISO.

## Building the ISO

You need an Arch Linux machine with about 30 gigabytes free, and sudo. Building takes a long time the first time, mostly to compile the AUR packages.

Install the build tools, get the source, build the package repository, then build the ISO:

```sh
sudo pacman -S --needed archiso devtools arch-install-scripts git rsync
git clone https://github.com/OrghoN/Blinux.git
cd Blinux
make repo
make iso
```

`make repo` runs `scripts/build-repo.sh`, which builds every Blinux package in a clean chroot and writes them to `repo/x86_64`. Packages already built and unchanged are skipped, so later builds take minutes. `make iso` runs `scripts/build-iso.sh`, which writes the ISO and its checksums to `out/`. It doesn't check the local repository's signatures, so an unsigned repository is fine for building your own ISO.

Installed systems only accept signed `[blinux]` packages, so a repository meant to be served to installed systems must be signed. `build-repo.sh` runs as root and doesn't sign: `scripts/sign-repo.sh` does, run as the key's owner after giving the repository back to yourself. `GPGKEY` is the full fingerprint of the exact key to sign with; `keys/README.md` explains the keys.

```sh
sudo chown -R "$USER" repo/x86_64
export GPG_TTY=$(tty)
GPGKEY=$(cut -d: -f1 keys/blinux-trusted) scripts/sign-repo.sh
```

## Downloading a release

The newest release is [v0.1.0](https://github.com/OrghoN/Blinux/releases/tag/v0.1.0). The ISO is about 3.5 GiB, over GitHub's 2 GiB limit for one file, so it's hosted on Cloudflare R2. Each [GitHub release](https://github.com/OrghoN/Blinux/releases) links to its ISO, and carries the files that prove the download genuine: `sha256sums`, and the signatures `blinux-*.iso.sig` and `sha256sums.sig`. The ISO's link is in the release notes.

Put the ISO and those three files in one folder, import the signing key once, then check both:

```sh
curl -fsSL https://raw.githubusercontent.com/OrghoN/Blinux/main/keys/blinux.asc | gpg --import
gpg --verify blinux-*.iso.sig
gpg --verify sha256sums.sig && sha256sum -c sha256sums
```

Both `gpg` lines must say `Good signature`, and `sha256sum` must say `OK`. The signatures and checksums come from GitHub, not from the ISO's host, so a tampered ISO fails them. Only the two newest releases' ISOs are kept for download.

The next section's command names an ISO you built, in the `out/` folder. For a downloaded one, leave out `out/`, and run it in the folder that holds the ISO.

## Writing the USB stick

First find the USB stick's device name. `lsblk` lists the disks with their sizes; the stick is usually the one with a size matching it, often `/dev/sdb`. Everything on the device you name is erased, so check twice.

```sh
lsblk -d -o NAME,SIZE,MODEL,TRAN
sudo dd if=out/blinux-YYYY.MM.DD-x86_64.iso of=/dev/sdX bs=4M status=progress oflag=sync
```

Replace `YYYY.MM.DD` with the date in your ISO's file name, and `sdX` with the stick's name.

## Booting and installing

Boot from the stick and wait. After a short beep, the boot menu starts the speech entry on its own after 5 seconds, and once the system is up you hear a welcome message.

For Wi-Fi, connect first with `iwctl`. Ethernet connects by itself. Without any network, the base system still installs from the stick, and drivers and optional stacks can be added later.

Start the installer:

```sh
blinux-install
```

It asks these questions, one at a time:

1. Where to install Blinux: on a whole disk, next to another system in free space, or in place of one partition. See [Dual boot and a separate home](#dual-boot-and-a-separate-home). Then which disk, free space or partition. Each is read out with its size, and disks with their model and connection. Before anything is erased, you type the word erase twice to confirm.
2. Whether to encrypt, and if so, a passphrase, typed twice.
3. Where to keep home folders: on the system partition, on a new partition of their own, or on a partition that already exists.
4. Whether to turn on speech on the text consoles too.
5. Your user name, then your password, typed twice.
6. The computer's name and your time zone, for example America/Toronto.
7. Whether to install microcode updates for your processor.
8. Graphics drivers: open source, NVIDIA proprietary, or NVIDIA with CUDA. The installer reads out the graphics cards it found and suggests one.
9. The optional stacks, one yes or no question each: AsTeR, documents, high energy physics, machine learning.
10. Whether to set up dotfiles from a git repository. The default is `https://github.com/OrghoN/.dotfiles`.

Then it reads back a summary, and nothing changes until you type install. While it works it says which of the 11 steps it is on, and says "Still working" every minute during long downloads. The detailed log is in `/var/log/blinux-install.log`. When it's done, remove the stick and reboot.

To practise or to install unattended, answers can be saved to a file and replayed:

```sh
blinux-install --save-config answers.json
blinux-install --dry-run --config answers.json
blinux-install --config answers.json
```

### Dual boot and a separate home

The installer can keep what's already on a computer. It never shrinks or moves a partition: it uses free space, or one partition you give up.

- **Next to another system, in free space.** Nothing is erased. The installer reads out each free space of more than 20 gigabytes, and the partitions that stay. To make room next to Windows, shrink its partition first in Windows' Disk Management (right-click Start, Disk Management, then Shrink Volume on the C: drive), then start the installer.
- **In place of one partition,** such as an old Linux system. Only that partition is erased, after you type erase twice. The EFI system partition can't be chosen.

Both need the install medium started in UEFI mode, and a disk with a GPT partition table, which every UEFI Windows uses. Blinux shares the disk's EFI system partition, mounted at `/efi`, and adds a 1 gigabyte boot partition of its own for its kernels, so a small Windows EFI partition never fills up. Blinux's boot menu starts Blinux after 3 seconds, and lists Windows too, but it's silent. To start Windows once, run this in Blinux, and the computer restarts into Windows:

```sh
systemctl reboot --boot-loader-entry=auto-windows
```

`bootctl list` reads out every entry in the boot menu, with the name to give `--boot-loader-entry`. Before installing next to Windows:

- Turn off Fast Startup in Windows (Control Panel, Power Options, "Choose what the power buttons do"), so Windows really shuts down and its partitions are safe.
- Have your BitLocker recovery key at hand: Windows may ask for it once after the boot menu changes.
- Windows keeps the hardware clock in local time and Blinux in UTC, so one of them shows the wrong time. The usual fix is on the Windows side, setting the registry value `RealTimeIsUniversal`.

**Home folders** can go on a partition of their own:

- **A new partition.** You choose the system partition's size, 100 gigabytes by default, or half the space if there's less than 150, and home gets the rest. With encryption it's encrypted too, and unlocked by a key file inside the encrypted system, so you still type one passphrase at boot.
- **A partition that already exists,** for example one kept from an earlier install. It can be ext4, btrfs or xfs, or encrypted with LUKS holding one of those; a btrfs `@home` or `home` subvolume is used if there is one. You can keep its files, or erase it and start empty. A folder already named after your new user is kept and given to that user, and Blinux's own files are added where missing. If it's encrypted, the installer asks for its passphrase and checks it before changing anything. With the system encrypted too, one passphrase at boot unlocks both; otherwise you type the home's passphrase at each boot.

## After the first boot

Orca speaks at the login screen. After logging in, these commands add the things you didn't choose during installation:

```sh
sudo blinux-console-speech enable
sudo blinux-drivers
sudo pacman -S blinux-hep blinux-ml
sudo pacman -S blinux-aster blinux-docs
blinux-aster-setup
blinux-dotfiles --url https://github.com/OrghoN/.dotfiles
```

- `blinux-console-speech enable` turns on espeakup on the text consoles. It speaks whether anyone is logged in or not, without taking the sound card from the desktop. `disable` turns it off and `status` tells you which it is.
- `blinux-aster-setup` builds AsTeR's DECtalk voice on your computer, after explaining DECtalk's licence and asking first.
- `blinux-drivers` switches between open source, NVIDIA and NVIDIA with CUDA graphics, without reinstalling.
- `blinux-dotfiles` clones the repository into `~/.dotfiles` and links it into place, moving any file it replaces aside as `NAME.blinux-backup`.
- yay works straight away, for example `yay -S some-aur-package`.

## Using Emacspeak and AsTeR

Emacspeak starts with Emacs for every user. If your own `init.el` already loads `emacspeak-setup.el`, as `OrghoN/.dotfiles` does, it isn't loaded twice. To start Emacs without Emacspeak, set `BLINUX_NO_EMACSPEAK=1`.

So that Orca doesn't talk over Emacspeak, Orca is in sleep mode in Emacs windows, including the frames `emacsclient` opens. Orca still speaks everywhere else, and comes back as soon as you leave Emacs. To hear Orca in Emacs for a while, press Ctrl+Alt+Shift+Q there; press it again to go back to sleep mode. To change the list of apps for good, open Orca's preferences (Orca+Space) and go to its Sleep Mode page. Emacs in a terminal is read by Orca as part of the terminal, so it isn't covered: start Emacs in its own window for Emacspeak.

To use AsTeR, install the `blinux-aster` stack, then give it its voice. Software DECtalk is proprietary: its licence allows use and copying only with a licence from Fonix, so Blinux never builds or distributes it. If you're entitled to use it, this builds DECtalk and Emacspeak's DECtalk server on your own computer, following Raman's notes:

```sh
sudo pacman -S blinux-aster
blinux-aster-setup
```

Then in Emacs run `M-x load-library RET aster` followed by `M-x aster`. Its commands are on the `C-; SPC` and `C-' a` prefixes, and `M-x describe-function RET aster` shows its help.

### Building Emacspeak and AsTeR by hand

On a system that isn't Blinux, these are Raman's steps, which the Blinux packages follow. Emacspeak, from the [manual](https://tvraman.github.io/emacspeak/manual/Quick-Installation.html):

```sh
git clone https://github.com/tvraman/emacspeak
cd emacspeak
make config
make
cd servers/native-espeak
make
export DTK_PROGRAM=espeak
```

Then add `(load-file "<emacspeak-dir>/lisp/emacspeak-setup.el")` at the top of your Emacs init file. For spoken math, run `npm install` in `emacspeak/js/node`.

AsTeR, from the [blog post](https://emacspeak.blogspot.com/2022) of 21 December 2022. It needs Emacspeak 57 or later, slime and auctex in Emacs, flex, SBCL, and [Software DECtalk](https://github.com/dectalk/dectalk):

```sh
cd emacspeak
git clone https://github.com/tvraman/aster-math
cd aster-math/lisp
make
```

Then add `aster-math/ui/` to your Emacs `load-path`. With GCC 15 or newer, build AsTeR's lexer with `make -C lexer CFLAGS="-O2 -std=gnu17"`, because its C predates the C23 default.

## Running the tests

Tests come in layers, and every one runs with the same command locally and in CI:

```sh
make lint
make unit
make packages
make test-harness
make test-iso
make test-a11y
make ci
```

- `make lint`: static checks. It checks the package lists, including that `pipewire-pulse` never appears and that NVIDIA and CUDA never land in the base stack. It also checks the configs, that every boot loader defaults to speech, and that the commands in this README are real.
- `make unit`: about 140 bats tests of the installer, the helpers and the build and signing scripts, run without touching the system. Hardware detection is checked against recorded output from real machines.
- `make packages`: builds the package repository, checks that every combination of drivers and stacks resolves (48 of them), checks the signatures if the repository is signed, and installs each package into a fresh chroot to check that it works. Needs sudo. `make packages-tests` runs only the checks, on the repository already built.
- `make test-harness`: self-tests of the QEMU test harness, without an ISO or a virtual machine.
- `make test-iso`: boots the ISO in QEMU with KVM, records what it says, checks it with offline speech-to-text, and installs and boots every test case. Choose cases with `CASES="minimal encrypted"` and firmware with `FIRMWARE=uefi`. It needs QEMU, OVMF, xorriso and the Python packages in `tests/integration/requirements.txt`. Set `BLINUX_TEST_REPO=repo/x86_64` to have the cases that install optional stacks use the packages you built, not the published `[blinux]`.
- `make test-a11y`: checks Orca, AT-SPI and Emacspeak inside the installed desktop.
- `make ci`: what every pull request runs, lint and unit.

Before committing, `make fmt` formats the shell scripts with shfmt and fixes what markdownlint can fix by itself. In shell scripts, quote associative array keys that contain `-`, as in `["ml-cuda"]=`: shfmt otherwise reads the key as arithmetic and rewrites it as `ml - cuda`.

When a QEMU test fails, its serial log, recorded audio and screenshots are in `tests/integration/artifacts/`, and CI keeps the same files as a downloadable artifact. Before each release, the manual checklist in `tests/manual/release-checklist.md` is worked through with the screen off.

## Releases and package repositories

- **Releases:** pushing a version tag builds and signs everything, tests the exact ISO, uploads it to Cloudflare R2 (`scripts/publish-iso.sh`), and creates a draft GitHub release with the checksums, signatures and the ISO's link. The draft is published once the manual checklist passes.
- **Stable repository:** `[blinux]` is served from GitHub Releases. Installed systems already have it in `/etc/pacman.d/blinux.conf`.
- **Testing repository:** every change to `main` that touches the packages is published to the `repo-testing` release. It holds the same packages as `[blinux]`, built from the newest code, so it takes the place of the stable repository instead of being added next to it.

To try the testing packages on an installed system, point `[blinux]` at them and update. The double `y` matters: it makes pacman download the package list again, even when the one you have is newer.

```sh
sudo sed -i 's|/download/repo$|/download/repo-testing|' /etc/pacman.d/blinux.conf
sudo pacman -Syyu
```

To go back to the stable packages, point it at the stable repository again. The double `u` also replaces any package that is newer than the stable one:

```sh
sudo sed -i 's|/download/repo-testing$|/download/repo|' /etc/pacman.d/blinux.conf
sudo pacman -Syyuu
```

## Troubleshooting audio

If something stops talking, these show what each part of the audio stack is doing:

```sh
pactl info
systemctl --user status pulseaudio speech-dispatcher
systemctl status espeakup
blinux-console-speech status
alsamixer
```

- `pactl info` should say `Server Name: pulseaudio`. If it names PipeWire, `pipewire-pulse` has been installed; remove it with `sudo pacman -R pipewire-pulse`, then log out and back in.
- PipeWire running is normal: it handles screen capture and video only.
- In `alsamixer`, M unmutes the selected channel and the arrow keys change the volume. `sudo alsactl store` keeps the setting.
- If Orca is silent, Super+Alt+S turns it off and on again.
- On laptops with Intel audio, `sof-firmware` must be installed; Blinux installs it in the base stack.
