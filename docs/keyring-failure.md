# Why step 1 failed: "key is unknown"

From your step 1 run on 2026-12-05, 23:06 to 23:12, at commit `2a3deb4`, and the CI runs after that commit was pushed. Your logs are now in `logs/2026-12-05-keyring/`, so the rerun doesn't overwrite them.

**Status:** all fixed and pushed. What I changed is in [keyring-fixes-log.md](keyring-fixes-log.md). What to run next is in [next-steps.md](next-steps.md).

## Summary

Step 1 built the packages and signed them correctly. Its last command, `make packages-tests`, failed (`01-packages-tests.log`):

```text
error: blinux: key "451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0" is unknown
:: Import PGP key 451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0? [Y/n] error: key "451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0" could not be looked up remotely
error: failed to synchronize all databases (invalid or corrupted database (PGP signature))
```

The package tests read your repository with your computer's own pacman keyring. That keyring trusts Arch's packagers, not the Blinux key, so pacman couldn't check the signature it found on `blinux.db`. Before step 1, the repository had no signatures, so pacman never had to check one.

The same cause had already broken CI, and would have stopped steps 2 and 3. Reading the logs also turned up two problems that hadn't shown yet. The most serious: everything was being signed with the testing subkey, not the main key. That includes what a release would have signed, and the testing subkey expires on 2027-12-05.

| # | Problem | Where it showed | Cause | Kind |
| --- | --- | --- | --- | --- |
| 1 | `make packages-tests` fails | `01-packages-tests.log` | The tests used the host's keyring | Test bug |
| 2 | CI's `packages` job and `testing-repo` fail | CI runs 47601341201 and 47601341158 | The build chroot's keyring | Build bug |
| 3 | `build-repo.sh` and `make iso` would fail on a signed repository | Nowhere yet: step 2, and step 1's rebuilds | The host's and the chroot's keyrings | Build bug |
| 4 | Offline installs would fail on Blinux packages | Nowhere yet: step 3 | The live system has no Blinux key | Build bug |
| 5 | Stale signatures after a rebuild | Nowhere yet | `repo-add` rewrites the database, the old `.sig` stays | Build bug |
| 6 | Signed with the testing subkey, not the main key | `01-sign.log` looks right; the signatures don't | `gpg -u` without `!` | Real bug |

Your key, your gpg setup and the commands you ran were all right.

## Timeline

Times are local (UTC−6).

| When | What | Result |
| --- | --- | --- |
| 20:29 | CI `testing-repo` run 47598445655 starts, from the unsigned `repo-testing` | Passes |
| 21:01 | That run publishes `repo-testing`, signed for the first time | |
| 21:04 | Push of `2a3deb4`. CI `ci` run 47601341201 and `testing-repo` run 47601341158 start from the now-signed `repo-testing` | Both fail: `key ... is unknown` |
| 23:06 | `01-repo.log`: `sudo scripts/build-repo.sh` | Passes. Builds `blinux-keyring`, `blinux-tools`, `blinux-meta` |
| 23:11 | `01-sign.log`: `scripts/sign-repo.sh` | Passes. Signed 19 packages and the databases |
| 23:11 | `01-repo-files.log` | Every package has its `.sig`; `blinux.db.sig` is there |
| 23:12 | `01-packages-tests.log`: `make packages-tests` | **Fails** at the first command, `resolve-matrix.sh` |

The first signed `repo-testing` run passed only because it started from an unsigned repository. Every run since starts from a signed one.

## 1. The package tests used the host's keyring

`tests/packages/resolve-matrix.sh` and `tests/packages/smoke.sh` each write their own `pacman.conf`, with this for the local repository:

```ini
[blinux]
SigLevel = Optional TrustAll
Server = file:///home/orgho/Documents/blinux/repo/x86_64
```

`Optional` means "a missing signature is fine". It doesn't mean "skip the check": when a signature is there, pacman checks it. `TrustAll` accepts a key you haven't marked as trusted, but the key still has to be in the keyring. These configs set no `GPGDir`, so pacman used `/etc/pacman.d/gnupg`, the keyring of your Arch machine. It holds Arch's packager keys only. The Blinux key is only ever added by `blinux-keyring`, on Blinux systems.

So pacman found `blinux.db.sig`, didn't know the key, offered to download it from a keyserver (the key isn't on any, by design), and gave up.

The prompt `Import PGP key ...? [Y/n]` is a second, smaller bug. With a terminal, as in your run, the lookup fails and the test stops. Without a terminal, I found that pacman waits for an answer that never comes.

**Why it wasn't caught before:** the runbook signed the repository and then tested it, which CI never does. CI tests first and signs after, so its tests had only ever seen unsigned repositories until `repo-testing` became signed (problem 2).

## 2. CI: the build chroot's keyring

Both failing CI runs stopped in the same place: `scripts/build-repo.sh`, while it updates its build chroot.

```text
error: blinux: key "451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0" is unknown
error: key "451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0" could not be looked up remotely
error: failed to synchronize all databases (invalid or corrupted database (PGP signature))
```

CI starts each build from the current `repo-testing`, so that only changed packages rebuild. `build-repo.sh` adds that repository to the chroot's `pacman.conf`, again with `SigLevel = Optional TrustAll`, and runs `pacman -Syu` inside. The chroot is a fresh Arch system: its keyring has no Blinux key either.

## 3. Your next build and step 2 would have failed the same way

Both are the same mistake as 1 and 2, in places that hadn't run yet against a signed repository:

- **`build-repo.sh` locally.** Step 1 built into a repository that had never been signed, so the chroot's `pacman -Syu` had nothing to check. Any later run, after `sign-repo.sh`, would have failed like CI.
- **`make iso` (step 2).** `build-iso.sh` adds the repository to the ISO profile's `pacman.conf`, also `Optional TrustAll`. Both the offline cache download (`pacman -Syw`) and `mkarchiso` check signatures with your computer's keyring.

## 4. Offline installs couldn't have checked Blinux packages

This one is a consequence of fixing 3 the obvious way. Had the ISO build trusted the Blinux key, `pacman -Syw` would have downloaded each package's `.sig` into the ISO's offline cache. The installer installs from that cache with `SigLevel = Optional TrustAll`, using the live system's keyring, and the live system doesn't have `blinux-keyring`. Every offline install would have stopped at `blinux-base`.

## 5. Stale signatures after a rebuild

`build-repo.sh` adds each new package with `repo-add`, which rewrites `blinux.db`. The old `blinux.db.sig` stayed, now signing a file that no longer exists. A rebuild of a package under the same file name (`--force`) left its old `.sig` the same way. Until `sign-repo.sh` ran again, pacman would reject the repository as corrupted, not as unsigned.

Nothing had hit this, because the package tests never checked signatures. Once they do (the fix for 1), CI, which builds, then tests, then signs, would have failed on every run that rebuilt anything.

## 6. Everything was signed with the testing subkey

Your key has two parts (`gpg --list-keys --with-subkey-fingerprints`):

```text
pub   ed25519 2026-12-05 [SC] [expires: 2029-12-04]
      C5B752656457DCABB5645E14FF32AE999CDAA004
sub   ed25519 2026-12-05 [S] [expires: 2027-12-05]
      451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0
```

The plan in `keys/README.md` is that releases are signed by the main key, `C5B7…`, and `[blinux-testing]` by the testing subkey, `451C…`. But the key in the error above is `451C…`, and your runbook signed with `GPGKEY=C5B7…`. I checked the signatures:

```text
blinux-keyring-1.3-1-any.pkg.tar.zst signed by 451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0
blinux.db signed by 451C3EB48C2E8B77AE7AB34F290F3AA0314CB3F0
```

This is gpg's documented behaviour: `-u <primary fingerprint>` means "this key, or its newest subkey that can sign". To force one exact key, the fingerprint needs a `!` after it. `sign-repo.sh` didn't add one, and `01-sign.log`'s `Signed ... with C5B7…` only repeated what it was given.

Locally that's harmless. In a release it isn't. `release.yml` imports the full secret key and signs with `-u "$GPGKEY"`, so v0.1.0's packages, databases and ISO would all have been signed by the testing subkey. On 2027-12-05 the subkey expires, pacman rejects signatures by an expired key, and every installed system would stop updating from `[blinux]` until a new release was signed.

`sign-repo.sh` also kept any package whose signature verified at all, whoever made it. A release that started from packages signed by the testing subkey would have kept those signatures.

## What was fine

- **The build.** `01-repo.log` built `blinux-keyring`, `blinux-tools` and `blinux-meta`, and ended `Repository ready`. The two `libfakeroot internal error: payload not recognized!` lines in it are harmless noise from fakeroot inside the clean chroot. The packages built and went into the repository.
- **The signatures themselves.** All 19 packages and both databases have good signatures, by a subkey of the Blinux key. `keys/blinux.asc` contains that subkey, so an installed Blinux system trusts them. With the fixed tests, your current repository resolves: 48 of 48 combinations (`logs/68-resolve-matrix-userns.log`).
- **`blinux-base-0.1.0.4-3`**, `blinux-keyring-1.3` and a `.sig` beside every package, as the runbook expected.
