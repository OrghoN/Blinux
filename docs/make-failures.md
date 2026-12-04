# What went wrong in the first make run, and how to fix it

Written on 2026-12-04, from `docs/make.log`. That log covers steps 3 and 4 of [next-steps.md](next-steps.md): `make lint STRICT=1`, `make unit` and `make packages`. This note says what failed, why, and the plan to fix it.

**Status:** plan steps 1 to 4 and step 6's commits are done; see [make-fixes-log.md](make-fixes-log.md). Step 5 needs sudo, so it is left for you, in step 4 of [next-steps.md](next-steps.md).

**Correction to bug B:** the symptom is right, but the fix below is wrong. devtools' `arch-nspawn` reads every `file://` server in the chroot's `pacman.conf` as a path on the host, and bind-mounts it into the chroot. So `file:///srv/blinux-repo` fails inside the chroot as well ("Failed to clone /srv/blinux-repo"). The fix that went in points `[blinux]` at the host's `repo/x86_64` and doesn't copy the repository at all. See commit `1d75aaa` in the fixes log. Running the fixes in CI also turned up five more problems that this note doesn't cover; they're in the fixes log too.

## Summary

| Step | Command | Result |
| --- | --- | --- |
| 3 | `make lint STRICT=1` | **Failed** at `lint-shell`: shfmt wants to reformat 14 shell files. Make stopped there, so the other lint targets never ran. |
| 3 | `make unit` | Passed: 71 of 71 bats tests. |
| 4 | `make packages` | **Failed** at `make repo`: `scripts/build-repo.sh` never created the clean chroot, then tried to use it. |
| 4 | `make iso` | Not in the log. It needs the repository from `make packages`. |

There's a third failure the log can't show. When `lint-shell` failed, make stopped before `lint-docs`. Running that target by hand shows that markdownlint fails too, with 468 issues across `README.md` and `docs/`.

So three things break, and each one would also break CI, which runs these same targets:

1. **Shell formatting.** The scripts were written in a compact style that shfmt doesn't accept, and **applying shfmt blindly breaks two scripts**.
2. **Markdown lint.** markdownlint's defaults expect 80-column lines. These docs put each paragraph on one line.
3. **The clean chroot.** `ensure_chroot` in `scripts/build-repo.sh` has two bugs. The second would show up as soon as the first is fixed.

## The conceptual take

Each failure is the same kind of problem: **code that was written but never run against the real tools.** The build log says as much: nothing needing root, KVM or the full tool set had run. The unit tests pass because they stub every outside tool (`pacman`, `arch-chroot`, `mkarchroot`), so they test the scripts' own logic and nothing else. These failures are all at the edges, where the scripts meet a tool whose behaviour the stubs only assumed:

- **shfmt** has opinions about layout. It also has a parser quirk with associative array keys, which no stub would catch.
- **markdownlint** ships with defaults that nobody chose for this project, because there's no config file.
- **mkarchroot** refuses a directory that already exists. **pacstrap** reads its pacman config on the host, not inside the new root. The script assumed the opposite on both counts.

The fix in each case is to make the project's assumptions explicit: a formatting pass plus a `make fmt` target, a markdownlint config that states the house style, and a chroot setup that follows devtools' actual contract. Then add a test so the chroot bug can't come back.

## Failure 1: shfmt, in `make lint`

### What the log shows about shfmt

Lines 1 to 894 of `make.log` are `shfmt -d` diffs. The same 14 files appear twice, probably because two runs were appended to the log. Then:

```text
make: *** [Makefile:50: lint-shell] Error 1
```

shellcheck printed nothing, so it passed. Only shfmt failed.

### Why shfmt objects

The scripts use one-line case arms with several commands, and one-line function bodies:

```bash
--mode) MODE="$2"; shift 2 ;;
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
```

shfmt keeps a case arm on one line only if it holds a single command. It splits anything longer over several lines, and no flag changes that. With `-i 4 -ci`, as the Makefile passes them, 14 of the 26 shell files need reformatting:

```text
scripts/build-iso.sh                  tests/static/check-configs.sh
scripts/build-repo.sh                 tests/static/check-package-lists.sh
scripts/gen-meta.sh                   tests/static/check-readme-commands.sh
scripts/repo-release.sh               tools/bin/blinux-aster-setup
tests/packages/resolve-matrix.sh      tools/bin/blinux-console-speech
tests/packages/smoke.sh               tools/bin/blinux-dotfiles
                                      tools/bin/blinux-drivers
                                      tools/bin/blinux-install
```

### The trap: `shfmt -w` on its own breaks two scripts

The obvious fix is `shfmt -w`. I tried that on a scratch copy of the repository, and one unit test then failed:

```text
not ok 6 blinux-meta matches packages/*.txt
scripts/gen-meta.sh: line 53: DESC[$s]: unbound variable
```

shfmt reads an array key like `[ml-cuda]` as arithmetic, `ml - cuda`, and rewrites it with spaces. In an associative array, that changes the key:

```diff
-    [ml-cuda]="Blinux optional stack: machine learning with CUDA (python-pytorch-cuda)"
+    [ml - cuda]="Blinux optional stack: machine learning with CUDA (python-pytorch-cuda)"
```

The same thing happens to five keys in `tests/packages/smoke.sh`: `blinux-tools`, `blinux-config`, `aster-math`, `blinux-hep` and `blinux-ml`. No unit test covers `smoke.sh`, so those smoke tests would have silently stopped matching their packages.

Quoting the keys avoids this: shfmt leaves `["ml-cuda"]=` alone. With the keys quoted first, the scratch copy passes `shfmt -d`, `shellcheck -x`, all 71 unit tests, `gen-meta.sh --check`, `check-package-lists.sh` and `check-configs.sh`. The diff is 14 files, 185 lines added and 52 removed, all whitespace and line breaks apart from the quotes.

## Failure 2: markdownlint, in `make lint` (not in the log)

### What happens when it runs

Running the lint targets that make skipped (`make -k lint-lists lint-configs lint-meta lint-docs STRICT=1`):

- `check-package-lists.sh`, `check-configs.sh`, `gen-meta.sh --check` and `check-readme-commands.sh` all pass.
- `markdownlint-cli2` fails with 468 issues in 4 files: 388 × MD013 (line length), 58 × MD060 (table pipe spacing), 17 × MD032 (no blank line around a list), 4 × MD031 (no blank line around a code block) and 1 × MD040 (code block without a language).
- `lychee` never ran: it's in the same target, after markdownlint.

### Why markdownlint objects

There's no `.markdownlint-cli2.yaml` in the repository, so every default rule applies. The docs deliberately put one paragraph per line. MD013 rejects that, and MD060 rejects tables written as `|---|---|`.

### The fix

Add a config that states the house style. The other rules point at real problems, so leave them on and fix those issues:

```yaml
# .markdownlint-cli2.yaml
config:
  MD013: false   # one paragraph per line, on purpose
  MD060: false   # tables are written compactly
  MD010:
    ignore_code_languages: [make]   # Makefile snippets need real tabs
```

With that config, `markdownlint-cli2 --fix` fixes all MD031 and MD032 issues by itself (21 fixes in 2 files, tested on a copy). One issue is left to fix by hand: the code block at `docs/build-plan.md:72` needs a language, such as `text`.

## Failure 3: the clean chroot, in `make packages`

### What the log shows about the chroot

```text
sudo scripts/build-repo.sh
error: config file /home/orgho/Documents/blinux/build/chroot/root/etc/pacman.conf could not be read: No such file or directory
==> ERROR: '/home/orgho/Documents/blinux/build/chroot/root' does not appear to be an Arch chroot.
make: *** [Makefile:72: repo] Error 255
```

On disk, `build/chroot/root` is a root-owned directory created at 05:47 that holds only `srv/blinux-repo/`, a copy of the repository. There's no `etc/`, no `usr/` and no `.arch-chroot`. `build/chroot-pacman.conf` was rewritten at 06:28. So the script ran at least twice, and the log only has the second run.

### Bug A: the directory is created before `mkarchroot`, which refuses one that exists

From `ensure_chroot`:

```bash
if [[ ! -d "$CHROOT_DIR/root" ]]; then
    mkdir -p "$CHROOT_DIR/root/srv/blinux-repo"        # creates root/
    cp -a "$REPO_DIR/." "$CHROOT_DIR/root/srv/blinux-repo/"
    mkarchroot -C "$conf" "$CHROOT_DIR/root" base-devel # then this
fi
sync_chroot_repo                                        # arch-nspawn into root/
```

devtools 1.5.3's `/usr/bin/mkarchroot`, line 73:

```bash
[[ -e $working_dir ]] && die "Working directory '%s' already exists" "$working_dir"
```

Here is what happened:

1. **First run:** `mkdir -p` creates `root/`, and `mkarchroot` dies with "Working directory already exists". Nothing gets installed.
2. **Every later run:** `root/` exists, so the `if` skips `mkarchroot`. `sync_chroot_repo` then runs `arch-nspawn` into an empty directory. That's the error in the log.

The check `-d root` can't tell a real chroot from a half-made one, so the script never recovers by itself. The same thing happens in CI: every run starts with an empty `build/`, so the `packages` job fails at step 1.

### Bug B: the `[blinux]` repository is read on the host, where it doesn't exist

The config passed to `mkarchroot -C` adds:

```ini
[blinux]
SigLevel = Optional TrustAll
Server = file:///srv/blinux-repo
```

`mkarchroot` passes `-C` to `pacstrap`, and `pacstrap` runs the **host's** pacman with `--root` set to the new directory. A `file://` server is therefore read from the host's filesystem. There's no `/srv/blinux-repo` on this machine (I checked). So once bug A is fixed, `pacman -Sy` inside `pacstrap` will fail to fetch `blinux.db`, and `mkarchroot` will die with "Failed to install all packages". The path is only correct inside the finished chroot, where `sync_chroot_repo` puts the files.

`base-devel` doesn't need anything from `[blinux]`, so the chroot can be created without it. The section gets added afterwards, to the chroot's own `etc/pacman.conf`.

## The plan

Each step ends with a check. Steps 1 to 3 need no root.

### 1. Quote hyphenated associative array keys, then format

```sh
FILES=$(git ls-files 'scripts/*.sh' 'tools/bin/*' 'tools/lib/*.sh' 'tests/static/*.sh' 'tests/packages/*.sh' 'config/usr/lib/blinux/*.sh')
# shows the 6 keys: 1 in gen-meta.sh, 5 in smoke.sh
bash -c 'grep -nE "^[[:space:]]*\[[A-Za-z0-9_]+(-[A-Za-z0-9_]+)+\]=" $0 "$@"' $FILES
bash -c 'sed -i -E "s/^([[:space:]]*)\[([A-Za-z0-9_]+(-[A-Za-z0-9_]+)+)\]=/\1[\"\2\"]=/" $0 "$@"' $FILES
bash -c 'shfmt -w -i 4 -ci $0 "$@"' $FILES
git diff --stat   # expect 14 files changed
```

The `bash -c` wrappers are there because zsh doesn't split `$FILES` into words.

Then add a target to the Makefile so this stays one command (the recipe lines start with a tab):

```make
fmt:
	shfmt -w -i 4 -ci $(SHELL_FILES)
	markdownlint-cli2 --fix README.md 'docs/**/*.md' || true
```

Add `fmt` to `.PHONY` and to the help comment at the top. Add a line to the README's "Running the tests" section, too: "Quote associative array keys that contain `-`; shfmt otherwise rewrites them as arithmetic."

**Check:** `make lint-shell STRICT=1 && make unit && scripts/gen-meta.sh --check` all pass, and `bash -n tests/packages/smoke.sh` parses.

### 2. Add the markdownlint config and fix the rest

Create `.markdownlint-cli2.yaml` as shown under Failure 2. Run `markdownlint-cli2 --fix README.md 'docs/**/*.md'`, then add `text` to the code block at `docs/build-plan.md:72`.

**Check:** `make lint STRICT=1` passes, lychee included. lychee checks links over the network, so a dead outside link may turn up here for the first time.

### 3. Rewrite `ensure_chroot` in `scripts/build-repo.sh`

The rewrite:

- Uses `.arch-chroot` as the marker for a finished chroot, not the bare directory. `mkarchroot` writes that file after `pacstrap` succeeds.
- Removes a half-made `root/` before building. `--one-file-system` keeps `rm` from crossing into anything mounted inside it.
- Creates the chroot from the plain Arch config, then appends `[blinux]` to the chroot's own `pacman.conf`, once.
- Doesn't need `build/chroot-pacman.conf` any more.

```bash
ensure_chroot() {
    [[ $EUID -eq 0 ]] || die "chroot mode needs root (run with sudo)"
    command -v mkarchroot >/dev/null || die "install devtools: pacman -S devtools"
    local base_conf=/usr/share/devtools/pacman.conf.d/extra.conf
    [[ -f "$base_conf" ]] || base_conf=/etc/pacman.conf
    local root="$CHROOT_DIR/root"
    mkdir -p "$CHROOT_DIR"

    # mkarchroot refuses an existing directory and writes .arch-chroot only
    # once pacstrap has succeeded: without that file, root/ is a leftover.
    if [[ ! -f "$root/.arch-chroot" ]]; then
        if [[ -e "$root" ]]; then
            log "Removing incomplete chroot $root"
            rm -rf --one-file-system "$root"
        fi
        log "Creating clean chroot in $root"
        mkarchroot -C "$base_conf" "$root" base-devel
    fi

    # [blinux] is added only now. pacstrap reads its config on the host, where
    # file:///srv/blinux-repo doesn't exist; sync_chroot_repo fills it in here.
    if ! grep -qx "\[$REPO_NAME\]" "$root/etc/pacman.conf"; then
        printf '\n[%s]\nSigLevel = Optional TrustAll\nServer = file:///srv/blinux-repo\n' \
            "$REPO_NAME" >>"$root/etc/pacman.conf"
    fi
    sync_chroot_repo
}
```

`sync_chroot_repo` stays as it is: it already creates `srv/blinux-repo`, rsyncs the repository into it and runs `pacman -Syu` inside the chroot. `makechrootpkg -c` clones `root/` for each build, so every build sees `[blinux]` and the packages built before it.

`build/` is on ext4 here, not btrfs, so a plain `rm` is enough. On btrfs, `mkarchroot` makes `root/` a subvolume, which needs `btrfs subvolume delete`.

**Check:** `shellcheck -x scripts/build-repo.sh`, `make lint-shell STRICT=1`.

### 4. Add a unit test for the chroot setup

Add to `tests/unit/build-scripts.bats`. Use the existing `setup_stubs` helper to stub `mkarchroot` so it behaves like the real one: it fails if the target exists, otherwise it creates `etc/pacman.conf` and `.arch-chroot`. Also stub `arch-nspawn`, `rsync`, `repo-add` and `makepkg`. Then check:

- With a leftover `build/chroot/root/srv/` and no `.arch-chroot`, the script removes it and calls `mkarchroot`.
- The `-C` config given to `mkarchroot` has no `[blinux]` section.
- `root/etc/pacman.conf` ends up with exactly one `[blinux]` section, even after two runs.

The root check (`$EUID -eq 0`) is in the way. Change it to `[[ $(id -u) -eq 0 ]]` so a stub `id` can return 0, or move it into a `require_root` function that the test overrides.

**Check:** `make unit` reports 72 or more tests, all passing.

### 5. Clean up the broken chroot and rerun

The leftover directory belongs to root. The new `ensure_chroot` removes it by itself, but delete it by hand once anyway, so the first run starts clean:

```sh
sudo rm -rf --one-file-system build/chroot build/chroot-pacman.conf
make packages 2>&1 | tee docs/make.log
```

Write the log with `tee`, not `tee -a`, so a run doesn't append to the last one.

**Check:** `build/chroot/root/.arch-chroot` exists, `grep -A2 '^\[blinux\]' build/chroot/root/etc/pacman.conf` shows the section once, and the log reaches `==> Repository ready in .../repo/x86_64`.

### 6. Commit, push and confirm CI

Make one commit per failure (formatting, markdownlint, chroot), so each can be reverted on its own. Then push, and run step 2 of next-steps.md: `gh run list` and `gh run view --log-failed`. The `lint` job should pass, and the `packages` job should now get past creating the chroot.

## What to expect after this

`make packages` hasn't got past setup yet, so its later stages are still untested. Some likely trouble spots:

- **AUR builds.** `stage_aur` clones every package pinned in `packages/aur.lock` at a fixed commit. A rewritten AUR history or a moved source URL stops the build at that package. `--only PKG` rebuilds just that one.
- **Time and disk.** geant4 alone takes hours. Run it under `tmux`, or start with `sudo scripts/build-repo.sh --only blinux-config blinux-tools`.
- **`packages-tests`.** `smoke.sh` runs next. It's the script whose keys shfmt would have mangled, so a smoke test reporting "no test for package" points back to step 1.
- **`make iso`.** It hasn't run yet either. Check the ISO size against GitHub Releases' 2 GiB limit, as next-steps.md says.

Add what each of these turns up to [build-log.md](build-log.md#open-items).
