#!/usr/bin/env python3
"""Copy Blinux's Orca defaults into the user's own settings, once.

Orca 51 reads its list of apps that start in sleep mode only from the
user's own dconf database: a default in /etc/dconf/db/local.d/00-blinux is
ignored. So at the first login (from /etc/xdg/autostart), this adds the
administrator's default apps, emacs among them, to the user's list.

It runs once per user, recorded in ~/.local/state/blinux/orca-defaults. The
user's own list is kept, and the defaults are only added to it, so a user
can take an app out later and it stays out. --force runs it again.
"""

import os
import sys

from gi.repository import Gio

SCHEMA = "org.gnome.Orca.SleepMode"
PATH = "/org/gnome/orca/default/sleep-mode/"


def main() -> int:
    state = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "blinux")
    stamp = os.path.join(state, "orca-defaults")
    if "--force" not in sys.argv[1:] and os.path.exists(stamp):
        return 0
    source = Gio.SettingsSchemaSource.get_default()
    if source is None or source.lookup(SCHEMA, True) is None:
        return 0  # an Orca without sleep mode: nothing to do
    settings = Gio.Settings.new_with_path(SCHEMA, PATH)
    defaults = list(settings.get_default_value("apps") or [])
    user = settings.get_user_value("apps")
    apps = list(user) if user is not None else []
    apps += [app for app in defaults if app not in apps]
    if apps:
        settings.set_strv("apps", apps)
        Gio.Settings.sync()
    os.makedirs(state, exist_ok=True)
    with open(stamp, "w") as fh:
        fh.write("sleep-mode apps: " + ", ".join(apps) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
