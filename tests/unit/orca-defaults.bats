#!/usr/bin/env bats
# orca-defaults.py: Emacs in Orca's sleep mode from the first login, so Orca
# doesn't talk over Emacspeak. Runs in a private D-Bus session and dconf
# database: never the machine's own settings.

load helpers

setup() {
    for tool in dconf dbus-run-session glib-compile-schemas python3; do
        command -v "$tool" >/dev/null || skip "$tool is not installed"
    done
    python3 -c 'from gi.repository import Gio' 2>/dev/null || skip "python-gobject is not installed"
    T="$BATS_TEST_TMPDIR"
    mkdir -p "$T/schemas" "$T/run" "$T/home"
    chmod 700 "$T/run"
    cp "$FIXTURES/orca-schema/"*.xml "$T/schemas/"
    glib-compile-schemas "$T/schemas"
    dconf compile "$T/local" "$REPO/config/etc/dconf/db/local.d"
    printf 'user-db:user\nfile-db:%s/local\n' "$T" >"$T/profile"
}

# in_session CMD: run CMD in the private session, as a user with an empty
# home. Its output goes to a file, then into $lines: dbus-daemon's own log
# lines would mix into what run captures.
in_session() {
    run env -u DBUS_SESSION_BUS_ADDRESS HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" \
        XDG_STATE_HOME="$T/home/.local/state" XDG_RUNTIME_DIR="$T/run" DCONF_PROFILE="$T/profile" \
        GSETTINGS_SCHEMA_DIR="$T/schemas" PATH="$REPO/config/usr/lib/blinux:$PATH" \
        dbus-run-session -- bash -c "set -e; { $1; } >'$T/out'"
    mapfile -t lines <"$T/out"
}

USER_APPS='python3 -c "from gi.repository import Gio; v = Gio.Settings.new_with_path(\"org.gnome.Orca.SleepMode\", \"/org/gnome/orca/default/sleep-mode/\").get_user_value(\"apps\"); print(list(v) if v is not None else None)"'

@test "the dconf default puts emacs, and so emacsclient frames, in sleep mode" {
    grep -q "^apps=\['emacs'\]" "$REPO/config/etc/dconf/db/local.d/00-blinux"
}

@test "first login: the default reaches the user's own settings, where Orca reads it" {
    in_session "$USER_APPS; orca-defaults.py; $USER_APPS"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = None ]
    [ "${lines[1]}" = "['emacs']" ]
}

@test "later logins leave the user's own choice alone" {
    in_session "orca-defaults.py; dconf write /org/gnome/orca/default/sleep-mode/apps \"['Firefox']\"; orca-defaults.py; $USER_APPS"
    [ "$status" -eq 0 ]
    [ "${lines[-1]}" = "['Firefox']" ]
}

@test "an existing list is kept, and emacs added to it; --force does it again" {
    in_session "dconf write /org/gnome/orca/default/sleep-mode/apps \"['Firefox']\"; orca-defaults.py; $USER_APPS
        dconf write /org/gnome/orca/default/sleep-mode/apps \"['gedit']\"; orca-defaults.py --force; $USER_APPS"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "['Firefox', 'emacs']" ]
    [ "${lines[1]}" = "['gedit', 'emacs']" ]
}

@test "it runs at login in GNOME" {
    f="$REPO/config/etc/xdg/autostart/blinux-orca-defaults.desktop"
    grep -qx 'Exec=/usr/lib/blinux/orca-defaults.py' "$f"
    [ -x "$REPO/config/usr/lib/blinux/orca-defaults.py" ]
}
