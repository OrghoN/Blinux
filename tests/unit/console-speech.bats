#!/usr/bin/env bats
# blinux-console-speech against a temporary root.

load helpers

setup() {
    R="$BATS_TEST_TMPDIR/root"
    mkdir -p "$R/etc"
    echo 'tester:x:1000:1000::/home/tester:/usr/bin/zsh' >"$R/etc/passwd"
    setup_stubs systemctl usermod gpasswd
}

@test "enable points espeakup at the user's own PulseAudio and enables it" {
    run "$TOOLS/blinux-console-speech" enable --root "$R" --user tester
    [ "$status" -eq 0 ]
    dropin="$R/etc/systemd/system/espeakup.service.d/10-blinux-pulse.conf"
    grep -qx 'Environment=PULSE_SERVER=unix:/run/user/1000/pulse/native' "$dropin"
    grep -qx 'Environment=PULSE_COOKIE=/home/tester/.config/pulse/cookie' "$dropin"
    # the cookie is made by tester, before espeakup (root) would make it
    grep -q '^ExecStartPre=-/usr/bin/runuser -u tester -- ' "$dropin"
    grep -q "systemctl --root=$R enable espeakup.service" "$STUB_LOG"
}

@test "enable puts the user in the audio group, so their PulseAudio keeps the card on a console" {
    run "$TOOLS/blinux-console-speech" enable --root "$R" --user tester
    [ "$status" -eq 0 ]
    grep -q "usermod --root $R -aG audio tester" "$STUB_LOG"
}

@test "no shared socket in /etc/pulse: GDM's PulseAudio would take it first" {
    mkdir -p "$R/etc/pulse/default.pa.d"
    echo old >"$R/etc/pulse/default.pa.d/10-blinux-espeakup.pa"
    "$TOOLS/blinux-console-speech" enable --root "$R" --user tester
    [ ! -e "$R/etc/pulse/default.pa.d/10-blinux-espeakup.pa" ]
}

@test "enable needs a user that exists" {
    run env -u SUDO_USER "$TOOLS/blinux-console-speech" enable --root "$R"
    [ "$status" -ne 0 ]
    [[ "$output" == *"--user NAME"* ]]
    run "$TOOLS/blinux-console-speech" enable --root "$R" --user nobody-here
    [ "$status" -ne 0 ]
    [[ "$output" == *"no user nobody-here"* ]]
}

@test "status reports on and off" {
    run "$TOOLS/blinux-console-speech" status --root "$R"
    [ "$output" = "Console speech is off." ]
    "$TOOLS/blinux-console-speech" enable --root "$R" --user tester
    run "$TOOLS/blinux-console-speech" status --root "$R"
    [ "$output" = "Console speech is on." ]
}

@test "enable is idempotent and disable removes everything" {
    "$TOOLS/blinux-console-speech" enable --root "$R" --user tester
    "$TOOLS/blinux-console-speech" enable --root "$R" --user tester
    run "$TOOLS/blinux-console-speech" disable --root "$R" --user tester
    [ "$status" -eq 0 ]
    [ ! -e "$R/etc/systemd/system/espeakup.service.d/10-blinux-pulse.conf" ]
    grep -q "disable espeakup.service" "$STUB_LOG"
    grep -q "gpasswd --root $R -d tester audio" "$STUB_LOG"
}

@test "on a running system it reloads systemd and restarts espeakup" {
    run env DRY_RUN=1 "$TOOLS/blinux-console-speech" enable --user nobody
    [ "$status" -eq 0 ]
    [[ "$output" == *"systemctl daemon-reload"* ]]
    [[ "$output" == *"systemctl enable espeakup.service"* ]]
    [[ "$output" == *"systemctl restart espeakup.service"* ]]
}
