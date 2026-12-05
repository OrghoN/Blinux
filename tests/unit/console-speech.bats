#!/usr/bin/env bats
# blinux-console-speech against a temporary root.

load helpers

setup() {
    R="$BATS_TEST_TMPDIR/root"
    mkdir -p "$R/etc"
    setup_stubs systemctl usermod gpasswd
}

@test "enable points espeakup at the router's choice, and enables the router, not espeakup" {
    run "$TOOLS/blinux-console-speech" enable --root "$R"
    [ "$status" -eq 0 ]
    dropin="$R/etc/systemd/system/espeakup.service.d/10-blinux-pulse.conf"
    grep -qx 'EnvironmentFile=-/run/blinux/espeakup.env' "$dropin"
    # the router restarts it on every switch: a stuck stop must not take 90 s
    grep -qx 'TimeoutStopSec=2' "$dropin"
    grep -q "systemctl --root=$R enable blinux-espeakup-router.service" "$STUB_LOG"
    # espeakup must not start at boot by itself: on the card, it would keep
    # it from the login screen's PulseAudio
    grep -q "systemctl --root=$R disable espeakup.service" "$STUB_LOG"
    ! grep -q "enable espeakup.service" "$STUB_LOG"
}

@test "enable needs no user, and leaves groups alone" {
    run env -u SUDO_USER "$TOOLS/blinux-console-speech" enable --root "$R"
    [ "$status" -eq 0 ]
    # --user is still accepted: the installer of an older ISO passes it
    run "$TOOLS/blinux-console-speech" enable --root "$R" --user tester
    [ "$status" -eq 0 ]
    ! grep -q "usermod\|gpasswd" "$STUB_LOG"
}

@test "no shared socket in /etc/pulse: GDM's PulseAudio would take it first" {
    mkdir -p "$R/etc/pulse/default.pa.d"
    echo old >"$R/etc/pulse/default.pa.d/10-blinux-espeakup.pa"
    "$TOOLS/blinux-console-speech" enable --root "$R"
    [ ! -e "$R/etc/pulse/default.pa.d/10-blinux-espeakup.pa" ]
}

@test "status reports on and off" {
    run "$TOOLS/blinux-console-speech" status --root "$R"
    [ "$output" = "Console speech is off." ]
    "$TOOLS/blinux-console-speech" enable --root "$R"
    run "$TOOLS/blinux-console-speech" status --root "$R"
    [ "$output" = "Console speech is on." ]
}

@test "enable is idempotent and disable removes everything" {
    "$TOOLS/blinux-console-speech" enable --root "$R"
    "$TOOLS/blinux-console-speech" enable --root "$R"
    run "$TOOLS/blinux-console-speech" disable --root "$R"
    [ "$status" -eq 0 ]
    [ ! -e "$R/etc/systemd/system/espeakup.service.d/10-blinux-pulse.conf" ]
    grep -q "disable blinux-espeakup-router.service" "$STUB_LOG"
    grep -q "disable espeakup.service" "$STUB_LOG"
}

@test "on a running system it reloads systemd and restarts the router" {
    run env DRY_RUN=1 "$TOOLS/blinux-console-speech" enable
    [ "$status" -eq 0 ]
    [[ "$output" == *"systemctl daemon-reload"* ]]
    [[ "$output" == *"systemctl enable blinux-espeakup-router.service"* ]]
    [[ "$output" == *"systemctl restart blinux-espeakup-router.service"* ]]
}
