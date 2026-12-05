#!/usr/bin/env bats
# blinux-espeakup-router --route: where console speech goes, for each state of
# the seat. loginctl and getent are stubbed; the user runtime folder is a
# temporary one.

load helpers

setup() {
    setup_stubs
    RT="$BATS_TEST_TMPDIR/run-user"
    HOMES="$BATS_TEST_TMPDIR/home"
    export BLINUX_USER_RUNTIME="$RT"
    mkdir -p "$RT" "$HOMES/tester/.config/pulse"
    # ACTIVE is the seat's active session; TYPE that session's type (user 1000).
    cat >"$STUBS/loginctl" <<EOF
#!/bin/sh
case "\$1" in
    show-seat) echo "\${ACTIVE:-}" ;;
    show-session) printf 'Type=%s\nUser=1000\n' "\${TYPE:-wayland}" ;;
esac
EOF
    printf '#!/bin/sh\necho "tester:x:1000:1000::%s/tester:/usr/bin/zsh"\n' "$HOMES" >"$STUBS/getent"
    chmod +x "$STUBS/loginctl" "$STUBS/getent"
}

pulse_running() {
    mkdir -p "$RT/1000/pulse"
    python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$RT/1000/pulse/native"
    head -c 256 /dev/urandom >"$HOMES/tester/.config/pulse/cookie"
}

@test "nobody in front (a console's login prompt): straight to the card" {
    run env ACTIVE= "$TOOLS/blinux-espeakup-router" --route
    [ "$output" = alsa ]
}

@test "a desktop with its PulseAudio running: through that PulseAudio" {
    pulse_running
    run env ACTIVE=2 TYPE=wayland "$TOOLS/blinux-espeakup-router" --route
    [ "$output" = "pulse 1000 $HOMES/tester/.config/pulse/cookie wayland" ]
}

@test "a desktop whose PulseAudio hasn't started: espeakup stopped, so it can take the card" {
    run env ACTIVE=2 TYPE=wayland "$TOOLS/blinux-espeakup-router" --route
    [ "$output" = off ]
    # the socket alone isn't enough: without a cookie, espeakup can't connect
    mkdir -p "$RT/1000/pulse"
    python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$RT/1000/pulse/native"
    run env ACTIVE=2 TYPE=wayland "$TOOLS/blinux-espeakup-router" --route
    [ "$output" = off ]
}

@test "a console session: through the user's PulseAudio if it runs, else the card" {
    run env ACTIVE=3 TYPE=tty "$TOOLS/blinux-espeakup-router" --route
    [ "$output" = alsa ]
    pulse_running
    run env ACTIVE=3 TYPE=tty "$TOOLS/blinux-espeakup-router" --route
    [[ "$output" == "pulse 1000 "*" tty" ]]
}
