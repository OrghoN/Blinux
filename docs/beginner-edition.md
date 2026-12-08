# A beginner-friendly Blinux: recommendations

Blinux today suits blind users who are comfortable on the command line and with Arch Linux. This document recommends how to make a version that a blind beginner can install, use and keep working without help: someone coming from Windows with NVDA or JAWS, or from an iPhone, who has never used Linux.

The short version: keep one project and one codebase, and add a **beginner edition** that changes four things. Updates are tested before users get them. The system can always go back to yesterday. The installer asks less. And there is a talking way to do every routine job, so nobody needs a terminal.

## What makes Blinux hard for beginners today

These are the obstacles, in order of how often they would hurt:

1. **Arch updates arrive untested.** Arch is a rolling release. Most updates are fine, but now and then one needs manual steps that are announced on the Arch news page, which a beginner won't read. On a talking system, a broken update can mean no speech at all, and then the user can't even hear what went wrong.
2. **There is no undo.** If an update or a setting breaks speech, the only fix is a command typed blind on a console, or a reinstall.
3. **Routine jobs are terminal commands.** Updating, installing apps, switching drivers and turning on console speech are all commands, as are the tools Blinux adds (`blinux-drivers`, `blinux-console-speech`). They're well spoken, but a beginner doesn't know they exist.
4. **The AUR is one command away.** yay makes it easy to install packages nobody has checked. They break more often, and they're a security risk for someone who can't judge them.
5. **The installer asks expert questions,** such as microcode, graphics drivers, partition layouts and dotfiles repositories.
6. **The first login teaches nothing.** GNOME's own tour couldn't be used with Orca at all (see [gnome-tour-failure.md](gnome-tour-failure.md)), and nothing replaces it.
7. **Help is in English web pages,** the Arch Wiki and this README, written for people who already know Linux.

## Recommendation 1: tested, dated updates

This is the most important change, and Blinux already has most of what it needs.

The beginner edition shouldn't take packages from the live Arch mirrors. It should take them from a **dated snapshot** in the [Arch Linux Archive](https://archive.archlinux.org/), which keeps every day's repositories, for example `https://archive.archlinux.org/repos/2026/12/01/`. The installed system's mirror list points at one date, and only moves forward when Blinux says so.

How a new date gets released:

1. Once a month, or sooner for security fixes, CI picks a new archive date.
2. It builds the ISO from that date and runs the full QEMU test suite: every install case, Orca at GDM and in the session, espeakup, PulseAudio, Emacspeak. These tests already exist (`make test-iso`, `make test-a11y`).
3. If everything passes, the new date is published as a small signed file in `[blinux]`, for example `blinux-snapshot`, holding the date.
4. Installed systems pick up that file on their next update and move to the new date.

Users get Arch's current software a few weeks late, and never an update that silences the screen reader in QEMU. The expert edition keeps today's live mirrors.

Security fixes for the browser and the kernel shouldn't wait a month. Release a new date for them as soon as the tests pass, which takes a few hours.

## Recommendation 2: undo, with btrfs snapshots

Install the beginner edition on btrfs instead of ext4, and take a snapshot before every update, with `snapper` and `snap-pac`. Then add one talking command, for example `blinux-undo`. It reads out the last few snapshots with their dates and what changed, and puts the system back to the one chosen.

The important case is when speech is already broken. Two ways back that need no speech:

- **From the boot menu.** Add a boot entry, "Blinux, as before the last update", that starts the newest snapshot. The installed system's boot menu is silent today, unlike the install stick's, which beeps. Make it beep when it appears (systemd-boot's `beep` setting in `loader.conf`, or GRUB's `play` command), so a fixed key sequence works blind: for example, "right after the beep, press the down arrow once, then Enter". Test it in QEMU like everything else.
- **From the install stick.** The live system already talks. Add a "repair" choice to it that finds the installed Blinux and restores the snapshot from before the last update, without reinstalling.

## Recommendation 3: an express installer

Keep today's installer as it is, and add an **express** path that asks only what a beginner can answer:

1. "Install Blinux on this computer, and erase it?" If the computer has Windows on it, offer "next to Windows" instead. That already works (see the README's "Dual boot and a separate home").
2. Your name, a password, and whether to encrypt, explained in one sentence: "Encryption protects your files if the computer is stolen. You will type a passphrase every time it starts."
3. Wi-Fi, if there's no connection: read out the networks and ask for the password. This replaces `iwctl`, which a beginner can't use.

Everything else is decided automatically, with today's suggestions: microcode, graphics drivers (suggested_graphics already picks the right one), time zone from the network, home on the system partition, console speech on. The summary reads it all back before anything is erased, as now.

This is a few dozen lines in `blinux-install`: one question, "Express or custom install?", with express filling in the config that custom asks for. The config format, the dry-run tests and the QEMU cases stay as they are; add an `express` install case.

## Recommendation 4: a talking control centre

Give every routine job a place in one talking menu, `blinux-help`, started from a desktop shortcut such as Super+F1, and also from a text console. It reads out numbered choices, like the installer:

1. Check for updates, and install them. This runs the update, says "Still working" every minute, takes the snapshot first, and handles `.pacnew` files itself.
2. Install an app, from a short list of apps known to work well with Orca: Firefox, Thunderbird, LibreOffice, a podcast player, an audio editor.
3. Undo the last update (Recommendation 2).
4. Speech settings: voice, speed, and console speech on or off.
5. Graphics drivers (`blinux-drivers`).
6. Get help: collect the logs a helper needs into one file, and say where it is.
7. Learn the keys: a spoken lesson on Orca and GNOME's keys.

All of this already exists as separate commands; this is one front door to them. GNOME Software isn't a good substitute, because it works poorly with Orca.

## Recommendation 5: a first-login welcome that talks

Replace GNOME Tour, which can't be used with Orca, with a short spoken welcome at the first login. It's a terminal window or a GTK dialog tested with Orca. It says:

- How to stop and start Orca (Super+Alt+S), and how to make it read faster or slower.
- The five keys that matter most: Super to search for apps, Alt+Tab, Alt+F4, and two that Blinux would add, since GNOME has neither: Ctrl+Alt+T for a terminal, and Super+F1 for `blinux-help`.
- That `blinux-help` exists, and what it does.

Then it offers a two-minute practice that asks for each key and says whether it was pressed.

## Recommendation 6: no AUR by default

In the beginner edition, don't install yay, and don't enable the AUR. Everything Blinux needs from the AUR is already built into `[blinux]`, Emacspeak and AsTeR included. Users who want the AUR later can turn it on with one documented command, which also explains the risk.

## Recommendation 7: support and documentation for beginners

- **A beginners' guide,** written for screen readers. It goes in order: install, the first day, email, the web, documents, updates, getting help. Use short sections with headings, no images and no tables, as the README does.
- **Audio tutorials,** recorded with Orca speaking. Many blind users learn new systems from podcasts; a short series about installing and the first day goes a long way.
- **One place to ask for help,** such as a mailing list or forum that works well with screen readers, with a few experienced volunteers. Collecting the logs (Recommendation 4) makes their job possible.
- **A hardware list.** A list of laptops tested by ear, including the sound card working at the login screen, saves beginners from the hardest problems.

## What not to change

- **One codebase.** The beginner edition is a set of choices in the same repository: an `edition` field in the install config, a meta-package (`blinux-easy`) that pulls in the extra tools, and a snapshot mirror list. Its tests run in the same CI. Two separate distributions would halve the testing and the maintainers.
- **Arch underneath.** Moving to Debian or Fedora would give stability, but it means redoing the packages, the ISO and every test, and losing what makes Blinux different. Dated snapshots give most of the stability for a fraction of the work.
- **The audio stack, Orca and the talking ISO.** They are already the strongest part of Blinux, and beginners need them most.

## Suggested order of work

1. Ship v0.1.0 with a downloadable ISO. Beginners can't build their own.
2. Express installer with Wi-Fi setup: small, and removes the first wall.
3. Dated snapshot updates: the largest safety gain, mostly CI work on the existing tests.
4. btrfs, snapshots and `blinux-undo`, then the boot-menu and install-stick recovery paths.
5. `blinux-help` and the first-login welcome.
6. Beginners' guide, audio tutorials, support channel and hardware list, alongside the rest.

Each step is useful on its own, and the first three would already make Blinux safe for a beginner who has someone to ask.
