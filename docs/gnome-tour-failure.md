# GNOME Tour at first login: why it appeared

## What happened

On the first hardware test (next steps, step 4), the ISO was written to a USB stick and installed on a test machine. The install worked, and Orca started by itself. But at the first desktop login, GNOME Tour opened (the "Welcome to Arch Linux" tour). It can't be used from the keyboard or with Orca, so it couldn't be dismissed without sight.

## Why

GNOME Shell opens the tour itself, at login. In `js/ui/main.js` (gnome-shell 51):

```js
const WELCOME_DIALOG_LAST_TOUR_CHANGE = '40.beta';

function _handleShowWelcomeScreen() {
    const lastShownVersion = global.settings.get_string(WELCOME_DIALOG_LAST_SHOWN_VERSION);
    if (Util.GNOMEversionCompare(WELCOME_DIALOG_LAST_TOUR_CHANGE, lastShownVersion) > 0) {
        openWelcomeDialog();
        ...
```

`org.gnome.shell welcome-dialog-last-shown-version` is empty for a new user, so the tour opens on every account's first login. `gnome-tour` is installed by `blinux-meta` (and the `gnome` group), and nothing in `config/etc/dconf/db/local.d/00-blinux` changed this key, so every new Blinux user got the tour.

The QEMU tests didn't catch it: `test_a11y.py` checks that Orca speaks and reads settings, but never checked what windows opened at login.
