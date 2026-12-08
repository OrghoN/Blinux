# GNOME Tour at first login: fixes log

The diagnosis is in [gnome-tour-failure.md](gnome-tour-failure.md).

## Fix

- **`config/etc/dconf/db/local.d/00-blinux`:** sets `org.gnome.shell welcome-dialog-last-shown-version='4294967295'` as a system default. The key's own description says a huge number disables the welcome dialog. GNOME Shell sees the tour as already shown and doesn't open it. It's a default, not a lock: anyone can still open GNOME Tour from the app list.
- **`tests/a11y/test_a11y.py`:** `test_screen_reader_setting` now also checks that the key has this value in the installed desktop, and that no `gnome-tour` process is running.

`gnome-tour` stays installed, for sighted helpers who want it.

## Checked

- `tests/static/check-configs.sh`: `configs OK`.
- The `local.d` database compiled with `dconf compile`, read through `gsettings` with a profile that uses it, gives `'4294967295'`.

## Getting it onto the test machine

`blinux-config` is versioned by commit count, so this commit gives it a new version. Once CI has published `repo-testing`, on the test machine:

```sh
sudo pacman -Syu
```

Its install script runs `dconf update`. The account you already logged in with won't show the tour again anyway: GNOME Shell recorded that it showed it. To check the fix, make a new account and log in to it:

```sh
sudo useradd -m tourtest
sudo passwd tourtest
```

Log out, log in as `tourtest`: Orca should speak the desktop, with no tour. Then, as `tourtest`, `gsettings get org.gnome.shell welcome-dialog-last-shown-version` should say `'4294967295'`. Remove the account afterwards with `sudo userdel -r tourtest`.

A newly built ISO (`make repo`, then `make iso`) includes the fix too.
