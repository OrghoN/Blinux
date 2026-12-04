# Why the blinux-tools smoke test failed

From `logs/03-packages-tests.log`, run on 2026-12-04 at commit `675810e`, and CI's run of the same commit.

**Status:** fixed in the commit that adds this file. See [What was changed](#what-was-changed). CI also failed a second check, `yay`, for a different reason. That's covered in [The yay failure in CI](#the-yay-failure-in-ci).

## Summary

The package build and the resolution matrix both passed (`48/48 combinations resolve`). Four of the five smoke tests passed. Only `blinux-tools` failed:

```text
==> blinux-tools
FAIL: blinux-tools installed but its check failed
==> WARNING: /tmp/tmp.ArVuNHk6sY/root-blinux-tools is not a mountpoint. This may have undesirable side effects.
```

The package is fine. The test is wrong. Its check pipes the installer's output into `grep -q`, and under `pipefail` that pipeline fails even when grep finds what it's looking for. The fix is a one-line change to `tests/packages/smoke.sh`.

## The idea

`grep -q` stops reading as soon as it finds a match, then exits. That's what `-q` is for. If the program writing into the pipe has more to say after that line, its next write goes to a pipe with no reader. The kernel answers with `SIGPIPE`, which kills the writer, and its exit status becomes 141.

Normally that doesn't matter, because a pipeline's status is the status of its last command, grep, which succeeded. But the smoke checks run with `bash -euo pipefail`, and `pipefail` makes the pipeline fail if any command in it failed. So the match is found, the writer is killed for writing after it, and the check reports failure.

That's why the log shows nothing useful. No command printed an error: the installer was killed by a signal, silently. The only line left was arch-chroot's mountpoint warning, which is harmless. arch-chroot prints it whenever the root it enters isn't a mount point, and the other four checks get it too.

## The details

The check for `blinux-tools` (`tests/packages/smoke.sh`, line 33 onward) is:

```sh
blinux-install --help >/dev/null &&
    blinux-install --dry-run --config /usr/share/blinux/smoke.json | grep -q "Installation complete" &&
    blinux-drivers --status
```

`blinux-install` doesn't stop at "Installation complete." `install_system` in `tools/lib/install.sh` prints it, then runs `jq` to decide whether to mention AsTeR, and then the main script prints one more line:

```text
Installation complete.
Remove the install medium, then type reboot and press Enter.
```

The `jq` call starts a separate process, which gives grep plenty of time to match and exit first. So the last `say` always hits a closed pipe. That makes the failure consistent rather than a race: it failed in every one of the five runs below.

Reproduced outside the chroot, from the repository, without root (`--dry-run` only prints commands):

| Command | Exit status |
| --- | --- |
| `tools/bin/blinux-install --help >/dev/null` | 0 |
| `tools/bin/blinux-install --dry-run --config tests/fixtures/install/minimal.json` | 0, and the output includes `Installation complete.` |
| the same, piped into `grep -q "Installation complete"`, under `bash -euo pipefail` | 141, five times out of five |
| `${PIPESTATUS[*]}` for that pipeline | `141 0`: the installer was killed, grep succeeded |
| `tools/bin/blinux-drivers --status` | 0, `This system uses open source drivers.` |

So the first and third commands of the check are fine, and the middle one fails only because of how it's tested.

## Why it showed up only now

This is the first time the smoke tests have run at all. The check has been in `smoke.sh` since `92fe236`, but CI's `packages` job never got past building the packages, and the earlier local runs stopped at the build too (`target not found: blinux-base`, then hepmc). The unit tests don't run `smoke.sh`, since it needs root, pacstrap and a built repository.

## How to fix it

Make grep read all of its input, so the installer can finish writing. Either of these works:

1. **Capture the output first, then search it.** This is the clearest, and it keeps the installer's own exit status:

   ```sh
   out="$(blinux-install --dry-run --config /usr/share/blinux/smoke.json)" &&
       grep -q "Installation complete" <<<"$out"
   ```

   Inside the `CHECK` string, which is single-quoted, the `$` needs no escaping.

2. **Drop `-q` and discard grep's output:** `| grep "Installation complete" >/dev/null`. Without `-q`, GNU grep reads to the end. This is shorter, but the reason for it is easy to lose in a later edit.

Option 1 is the better choice.

Two smaller changes would make the next failure easier to read:

- **Print the exit status in the FAIL line.** `FAIL: blinux-tools installed but its check failed (exit 141)` would have pointed straight at SIGPIPE.
- **Trace the check.** Run it with `bash -x -euo pipefail` so the check's log shows the last command that ran. The trace goes to stderr, which already goes to `$work/$pkg.check`, and the last 10 lines of that are printed on failure.

### The same pattern elsewhere

The `aster-math` check also pipes into `grep -q`: `printf "\$x^2\$" | .../lispify | grep -q inline-math`. It passed, presumably because `lispify` writes all of its short output in one go before grep exits. It could fail the same way if `lispify`'s output grows. It's worth changing to the same form while fixing `blinux-tools`.

`tests/static/check-package-lists.sh` line 72 uses `printf ... | grep -qxF`. With `pipefail` on, it carries the same risk on long lists, though it passes today.

## The yay failure in CI

CI's `packages` job for `675810e` was the first to build every package. It then failed the same `blinux-tools` check, and also `yay`, which passed locally:

```text
FAIL: yay installed but its check failed
 -> exit status 1
error: config file /etc/pacman.conf could not be read: No such file or directory
```

CI runs in the `archlinux:base-devel` Docker image. That image's `/etc/pacman.conf` ends with `NoExtract` lines, which keep man pages, docs and most locales out of the container. They also include `NoExtract = etc/pacman.conf etc/pacman.d/mirrorlist`, so that package upgrades never replace the image's own config ([archlinux-docker, `pacman-conf.d-noextract.conf`](https://gitlab.archlinux.org/archlinux/archlinux-docker/-/blob/master/pacman-conf.d-noextract.conf)).

`smoke.sh` built its config by copying the host's `/etc/pacman.conf` and adding `[blinux]`. In CI, that copy brought the `NoExtract` lines along, so pacstrap installed every test root without `/etc/pacman.conf`. `yay --version` reads that file, and stopped. On your machine the host config has no such lines, so the test passed.

`resolve-matrix.sh` had the same problem earlier, for other reasons, and already writes a config of its own.

## What was changed

- **`tests/packages/smoke.sh`:**
  - The `blinux-tools` and `aster-math` checks save the output first, then grep it.
  - Each check runs under `bash -x`, so its log shows the last command that ran.
  - The FAIL line gives the exit status, for example `(exit 141)`.
  - The script writes its own pacman.conf, the same as `resolve-matrix.sh`, instead of copying the host's.
- **`tests/static/check-package-lists.sh`:** the two `| grep -q` pipelines became a process substitution and a plain loop.
- **`tests/unit/smoke-checks.bats`**, three new tests:
  - No smoke check pipes into `grep -q`.
  - The `blinux-tools` check passes when run, under `pipefail`, against the repository's own `tools/bin`, with `blinux-drivers` stubbed.
  - Neither package test copies the host's pacman.conf.

  All three fail on the old `smoke.sh`.

`make lint STRICT=1` passes, and 102 of 102 unit tests pass as your user and as root. `smoke.sh` itself needs root, so it hasn't been run with these changes yet.

### Checking the fix

After the change, run only the blinux-tools smoke test, logged, then the whole layer:

```sh
logged 03-smoke-tools.log sudo tests/packages/smoke.sh blinux-tools
logged 03-packages-tests.log make packages-tests
```

The first should end with `smoke tests passed: blinux-tools` and `# exit status: 0`. The second should show `ok:` for all five packages. A unit test for the pattern could also catch it without root: run the `CHECK` string for `blinux-tools` against the repository's `tools/bin`, under `bash -euo pipefail`, and expect exit status 0.
