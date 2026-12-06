# Log: fixing the "key is unknown" failure

What I changed after [keyring-failure.md](keyring-failure.md), which explains each problem. The numbers below match its table. Everything here ran as your user, without sudo. My logs are `logs/67-*` onwards.

## Commits

| Commit | Fixes | What |
| --- | --- | --- |
| `608e9c0` | 1 | The package tests check signatures in a scratch keyring that has the Blinux key |
| `bd60aef` | 2, 3, 4, 5 | The build chroot and the ISO build don't check the local repository's signatures; a build removes the signatures it makes stale |
| `7c996bf` | 6 | Signing uses exactly the key it's given; releases use the main key |

## 1. Package tests: a keyring of their own

New file `tests/packages/keyring.sh`. Its `scratch_keyring` makes a throwaway pacman keyring with `pacman-key --init`, then fills it with `pacman-key --populate-from`, from a folder holding Arch's keyring files and `keys/blinux.asc` with `keys/blinux-trusted`. That's how a Blinux system gets the key from `blinux-keyring`, so the tests now trust exactly what an installed system trusts.

`resolve-matrix.sh` and `smoke.sh` use it with `GPGDir =` in their own `pacman.conf`, and stop its gpg-agent on exit. Your computer's keyring isn't touched.

`[blinux]` there went from `SigLevel = Optional TrustAll` to `SigLevel = Optional`. An unsigned repository still passes, which CI needs, since it tests before it signs. A signed one has to verify against the Blinux key. A signature by any other key fails, so the tests now check signing as well as dependencies.

`resolve-matrix.sh` runs `pacman -Sy` with `--noconfirm` and no input, so an unknown key fails at once instead of waiting for an answer. `smoke.sh` uses `pacstrap`, which already does.

I didn't use the simpler fix of adding the Blinux key to your computer's keyring. It would need sudo on every machine that runs the tests, CI's containers included, and it would make your Arch install trust Blinux packages, which it has no need to.

## 2 and 3. Build chroot and ISO build: `SigLevel = Never`

`scripts/build-repo.sh` (the chroot's `pacman.conf`) and `scripts/build-iso.sh` (the ISO profile's) now add the local repository with `SigLevel = Never`. These are the packages that the same machine just built, or fetched from Blinux's own GitHub release. Checking them there would need the Blinux key in each of those keyrings, and the package tests now check the signatures anyway.

## 4. Offline installs

Fixed by the same `SigLevel = Never` in `build-iso.sh`: pacman doesn't download `.sig` files for a repository it doesn't check, so none go into the offline cache. The installer trusts that cache because it's part of the ISO, which has its own checksums and signature. That was already its design (the comment in `tools/lib/install.sh`'s `write_pacman_confs`).

Installed systems still require signatures. After the offline packages, everything from `[blinux]` (drivers, stacks, updates) goes through `/etc/pacman.d/blinux.conf`, with `SigLevel = Required` and the key from `blinux-keyring`.

## 5. Stale signatures

`build-repo.sh`'s `add_to_repo` now deletes a package's old `.sig` when it copies the new build in, and deletes `blinux.db.sig`, `blinux.files.sig` and their `.tar.zst.sig` after `repo-add`. Between the build and `sign-repo.sh`, the repository is then unsigned, not wrongly signed. `sign-repo.sh` signs everything that has no signature by its key. A build that changes nothing leaves every signature alone.

## 6. Signing with the right key

- **`scripts/sign-repo.sh`** passes `-u "$GPGKEY!"` to gpg, so it signs with exactly that key. `GPGKEY` must now be a full 40-character fingerprint; lower case, and a `!` at the end, are accepted. Before signing, it checks that this exact key's secret is in the keyring, not just a stub of it, that it can sign, and that it hasn't expired. It warns when the key has under 30 days left.
- **It keeps a signature only if that key made it.** It reads gpg's `VALIDSIG` status line, whose first field names the key or subkey that signed. A release started from packages signed by the testing subkey gets them re-signed by the main key. Its final check is the same, so `Signed ... with <fingerprint>` is now true.
- **`scripts/ci/import-key.sh`** picks the key to sign with: the main key if its secret was imported (the `release` environment's secret), otherwise the first signing subkey whose secret was (the `testing` environment's secret, which only holds the subkey). Before, it always gave the main key's fingerprint.
- **`.github/workflows/release.yml`** signs the ISO and `sha256sums` with `-u "$GPGKEY!"`.
- **`keys/README.md`** says which key signs what, and why the `!` matters.

So releases are signed by `C5B7…`, which expires 2029-12-04, and `[blinux-testing]` by `451C…`, which expires 2027-12-05, as planned.

Changing `keys/README.md` counts as a change to `blinux-keyring`'s sources, so it gets a new version on the next build. Its contents don't change.

## Tests added

- `tests/unit/build-repo.bats`: the chroot's `[blinux]` is `SigLevel = Never`; a build removes the databases' signatures and the rebuilt package's, and keeps the other packages'.
- `tests/unit/sign-repo.bats`: signs with the main key when given it, even with a newer subkey present, and with the subkey when given that; replaces signatures by another key; rejects a short key ID, accepts lower case and `!`; `import-key.sh` picks the main key from a full secret and the subkey from a subkey-only secret.

## Checks

| Log | What | Result |
| --- | --- | --- |
| `67-lint.log` | `make lint` (shellcheck, shfmt, markdownlint, links) | Passed |
| `67-unit.log` | `make unit` | 139 of 139 passed |
| `68-resolve-matrix-userns.log` | `resolve-matrix.sh` against your signed `repo/x86_64` | 48/48 combinations resolve |
| `68-resolve-matrix-stranger-key.log` | The same, with `blinux.db` re-signed by a throwaway key | Fails: `key ... is unknown`, at once |

The last two ran inside `unshare -r`, a user namespace where my user counts as root without sudo, so `pacman-key` and `pacman -Sy` could run. The second shows the tests now really check signatures: before this change, a repository signed by anyone was checked only against your computer's keyring.

`smoke.sh` couldn't run that way: `pacstrap` mounts `/sys`, which a user namespace isn't allowed to. It's the same keyring code, and I checked in `/usr/bin/pacstrap` that it passes the `pacman.conf` through with its `GPGDir` untouched. Your rerun of step 1 is its real test.

I couldn't run `sign-repo.sh` with your key: it needs your passphrase. The unit tests cover the same paths with a throwaway key.

## CI after the push

Pushed `7c996bf` to `main`. Both runs it started passed, the first green ones since `repo-testing` was signed.

**`testing-repo`, run 47613755460: passed.** This is the job that tests fixes 1, 2 and 6 together, because it starts from the signed `repo-testing`:

```text
==> Building blinux-keyring
==> Repository ready in /src/repo/x86_64
resolution matrix: 48/48 combinations resolve
smoke tests passed: yay blinux-tools blinux-config emacspeak aster-math
==> Packages: signed 3, kept 16 already signed
==> Signed /home/runner/work/Blinux/Blinux/repo/x86_64 with 451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0
```

- The build chroot read the signed repository without `key ... is unknown` (fix 2).
- The matrix and the smoke tests checked the 16 packages already signed, against the Blinux key in their scratch keyring (fix 1). That includes `smoke.sh` with `pacstrap`, which I couldn't run here.
- `import-key.sh` picked the testing subkey from the subkey-only `testing` secret. `sign-repo.sh` kept the 16 signatures that subkey had made, and signed the 3 new builds, `blinux-keyring` 1.4 and the two `-git` AUR packages, which always rebuild (fix 6).
- `repo-testing` is published again with `blinux-keyring` 1.4.

**`ci`, run 47613755485: passed.** `lint`, `unit`, `packages` (`48/48`, `smoke tests passed`), `iso` (`Offline cache: 1.9G`, `Built .../blinux-2026.12.06-x86_64.iso (3585 MiB)`, from the signed `repo-testing`, so fix 3 holds in CI), and `integration-smoke` (`17 passed, 9 skipped`: the `minimal` UEFI case, with the cases CI can't run skipped). The `error: command failed to execute correctly` lines in its log are a pacman hook failing inside the Docker container. They were in the last green run too, 6 times.

## What still needs you, and sudo

- Step 1 of [next-steps.md](next-steps.md): rebuild, which tests fix 2 locally, re-sign with the main key, which tests fix 6, and the package tests, fix 1. The commands are the same as before; what they should print has changed.
- Step 2 builds the ISO, which tests fixes 3 and 4.
