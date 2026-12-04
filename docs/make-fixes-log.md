# Fixing the first make run: what was done

Written on 2026-12-04. This logs the work that followed [make-failures.md](make-failures.md), which explains why `make lint STRICT=1` and `make packages` failed the first time they ran on a real Arch machine. Each fix was tested, then committed on its own, and all of them were pushed to `origin/main` once lint and the unit tests passed.

## Summary

| Problem | Fix | Result |
| --- | --- | --- |
| shfmt rejected 14 shell files | Quoted 6 hyphenated array keys, ran `shfmt -w`, added `make fmt` | `lint-shell` passes |
| shfmt splits `[ml-cuda]=` into `[ml - cuda]=` | New unit test that fails if any key is split this way | Fails on the bug, passes on the fix |
| markdownlint failed with 468 issues | `.markdownlint-cli2.yaml` sets the house style, and `--fix` plus one manual edit fixed the rest | `lint-docs` passes, lychee included |
| The clean chroot was never created | Rewrote `ensure_chroot` in `scripts/build-repo.sh` | 6 new unit tests. 5 of them fail on the old code |
| CI's unit job failed 3 tests since the start, because it runs as root | The root checks became stubbable, and makepkg runs as `nobody` under root | 79 of 79 pass as root and as a normal user |
| The next steps didn't cover any of this | Updated next-steps.md, next-steps.sh and build-log.md | Step 4 now starts with the cleanup |

At the end, `make lint STRICT=1` passes with every tool present: shellcheck, shfmt, the package-list, config and meta checks, markdownlint and lychee (0 broken links). `make unit` passes 79 of 79 tests, both as a normal user and as root, the way CI runs them. There were 71 before.

After the first push, CI's `lint` job passed for the first time. Its `unit` job still failed 3 tests. They had failed in CI since the first push on 2026-11-25, but never locally, because CI runs as root. That's fixed in `2893036`; see below.

**Not done:** plan step 5. Removing the root-owned `build/chroot` and running `make packages` again both need sudo, and this session had no password. Those commands are now at the top of step 4 in [next-steps.md](next-steps.md#4-build-the-packages-and-the-iso-locally).

## The conceptual take

The three failures came from one gap: the unit tests stand in stubs for every outside tool, and nothing checked those stubs against the real tools. So the fixes do two things. They change the code to match how shfmt, markdownlint and devtools really behave. And they write that behaviour into the tests or the config, where it'll be checked again:

- shfmt's quirk with array keys is now caught by a unit test, and the README explains it.
- The markdown house style now lives in a config file, so markdownlint no longer falls back to defaults nobody chose.
- The new `mkarchroot` stub in `tests/unit/build-repo.bats` behaves like devtools': it refuses a directory that exists, and the config it's given becomes the chroot's `pacman.conf`. The old code fails against it, in the same way it failed for real.

## Technical details, commit by commit

### `7653223` Docs: next steps, and what failed in the first make run

This commits `docs/next-steps.md`, `docs/next-steps.sh` and `docs/make-failures.md`, which had been untracked. `docs/make.log` stays uncommitted on purpose: it's a raw log with machine paths in it, and the next run overwrites it.

### `d01a147` Format the shell scripts with shfmt, and add make fmt

1. Quoted the hyphenated keys in associative array literals: `["ml-cuda"]=` in `scripts/gen-meta.sh`, and `["blinux-tools"]=`, `["blinux-config"]=`, `["aster-math"]=`, `["blinux-hep"]=` and `["blinux-ml"]=` in `tests/packages/smoke.sh`.
2. Ran `shfmt -w -i 4 -ci` on the Makefile's `SHELL_FILES`. 14 files changed, all whitespace and line breaks: multi-command case arms and one-line function bodies are now split over several lines.
3. Added a `make fmt` target. It runs shfmt, then `markdownlint-cli2 --fix` if that's installed. The Makefile has a comment on the key-quoting rule, and so does the README's "Running the tests" section.

Checked with `shfmt -d`, `shellcheck -x`, `gen-meta.sh --check`, the package-list, config and README checks, `bash -n tests/packages/smoke.sh`, and all 71 unit tests.

There was one slip on the way. The first `make fmt` ran markdownlint's `--fix` before its config existed, which changed `docs/`. I reverted that with `git checkout -- docs` before committing. The README diff held only the intended paragraph.

### `950c763` Test that no array key has been split by shfmt

There's a new test in `tests/unit/build-scripts.bats`. It greps every tracked script for `[a - b]=`. To check that it works, I put `[ml - cuda]=` back into `gen-meta.sh`: the test failed, and it passed again after `git checkout`.

### `035c242` markdownlint: house style config, and the fixes it asks for

1. Added `.markdownlint-cli2.yaml`. It turns off MD013 (line length) and MD060 (table pipe spacing), because the docs deliberately put one paragraph per line and write tables compactly. It also lets MD010 accept tabs in `make` code blocks.
2. `markdownlint-cli2 --fix` made 21 fixes in `docs/build-log.md` and `docs/build-plan.md`: blank lines around lists and code blocks, including one inside a blockquote.
3. By hand: gave the repository-tree code block in `docs/build-plan.md` the language `text`.

`make lint-docs STRICT=1` now passes, and lychee ran for the first time.

### `50c0037` build-repo.sh: create the clean chroot the way devtools expects

`ensure_chroot` now:

- Treats `build/chroot/root/.arch-chroot` as the sign of a finished chroot, rather than the bare directory. If `root/` exists without that file, it's left over from a failed run, and the script removes it with `rm -rf --one-file-system` before calling `mkarchroot`.
- Calls `mkarchroot -C <plain Arch config>`, with no `[blinux]` section. `pacstrap` reads that config on the host, where `file:///srv/blinux-repo` doesn't exist.
- Appends `[blinux]` to the chroot's own `etc/pacman.conf`, only if it isn't there already. `sync_chroot_repo` then copies the repository to `srv/blinux-repo` inside the chroot and runs `pacman -Syu`, as before.
- No longer writes `build/chroot-pacman.conf`.

The root checks in the script now go through `is_root()`, which asks `id -u` instead of reading `$EUID`, so a test can stub `id`. `as_user` and `build_dir` use it too, so the script behaves the same for real.

The new `tests/unit/build-repo.bats` runs the script with `--only nothing-matches`. It stubs `id`, `repo-add`, `rsync`, `arch-nspawn` and a realistic `mkarchroot`, and checks that:

1. `mkarchroot` creates the chroot, into a directory that doesn't exist yet.
2. The config `mkarchroot` is given has no `[blinux]`.
3. `[blinux]` is in the chroot's `pacman.conf` exactly once after two runs, and `mkarchroot` ran only once.
4. A half-made `root/` with only `srv/blinux-repo/` in it, exactly what the failed run left on this machine, gets removed and rebuilt.
5. The repository is rsynced into the chroot, and `pacman -Syu` runs inside it.
6. Without root, the script refuses to run and never calls `mkarchroot`.

Against the old `ensure_chroot` (with only its root check changed to `id -u`), tests 1 to 5 fail and test 6 passes. Against the new one, all six pass. The README's unit test count went from "about 70" to "about 80".

### `a12269c` Docs: make fixes log, and next steps after the fixes

- This file.
- [next-steps.md](next-steps.md) has a status note at the top. Step 3 records that lint and unit pass, and mentions `make fmt`. Step 4 now starts by removing the half-made chroot, then runs a quick chroot check with `--force --only blinux-tools blinux-config` and a `grep` for `[blinux]`, then the full build. Each log is written with `tee`, not `tee -a`. [next-steps.sh](next-steps.sh) has the same commands.
- [make-failures.md](make-failures.md) has a status line pointing here.
- Open item 1 in [build-log.md](build-log.md#open-items) links to both notes.

### `2893036` Unit tests pass as root, the way CI runs them

Pushing `a12269c` started `ci.yml`. `lint` passed. `unit` failed on 3 tests: the two `blinux-aster-setup` tests and the `.SRCINFO` test. The run for `5382a25` on 2026-11-25 had failed on the same three, so this was older than this session's changes. The new chroot and split-key tests passed in CI.

The cause is that CI's `unit` job runs as root, in an `archlinux:base-devel` container:

- `blinux-aster-setup` refuses root, so both tests stopped at that check.
- `makepkg` refuses root before it even reads `--printsrcinfo`, so every package came out as stale. aster-math was reported only because it's first.

I reproduced exactly those 3 failures locally, without sudo, by running the suite as root in a user namespace: `unshare --map-root-user --map-auto bats -r tests/unit`. The fixes:

- `blinux-aster-setup` checks for root with `id -u`. A new `stub_uid` helper in `tests/unit/helpers.bash` writes a stub `id` that reports a given UID. The two tests use `stub_uid 1000`, and a new test uses `stub_uid 0` to check that the script refuses root before asking anything. That test fails on the old script. `tests/unit/build-repo.bats` uses the helper too, instead of its own stub.
- As root, the `.SRCINFO` test copies each package directory to a `mktemp -d` directory owned by `nobody`, and runs `makepkg` there as `nobody` with `runuser`. Running it in place didn't work: `nobody` can't enter the checkout (here, `/home/orgho` is private) or write `BUILDDIR` there. To check that the test still catches a stale `.SRCINFO` as root, I appended a line to a PKGBUILD: the test failed.

79 of 79 pass in the namespace as root, and 79 of 79 pass as a normal user. `make lint STRICT=1` passes.

## What's next

Step 4 of [next-steps.md](next-steps.md#4-build-the-packages-and-the-iso-locally), run with sudo. The chroot setup is now tested only against stubs, so the first real run is still what proves it. If it fails, the log line to look for is `==> Creating clean chroot in .../build/chroot/root`, and whatever `mkarchroot` prints after it. CI's `packages` job runs the same script in a fresh container, so a push tests it there too, once `lint` and `unit` pass: `gh run list` and `gh run view --log-failed`, as in step 2. To check locally whether a test passes as root, the way CI runs it, use `unshare --map-root-user --map-auto bats -r tests/unit`.
