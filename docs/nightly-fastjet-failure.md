# The nightly build: fastjet failed every night from 24 December

Written 2026-12-31. Nightly passed from 15 to 21 December and on the 23rd. It failed on the 22nd, and every night from the 24th to the 31st. All of those runs built the same commit, `5f5a5b0`, and all the failures were in `packages`, building fastjet. There were two separate causes, neither of them in this repository.

## 1. `cannot find -lquadmath`, six nights

On 24 to 28 and 30 December, fastjet compiled, then stopped at the link of `fastjet_timing_plugins`:

```text
/usr/bin/ld: cannot find -lquadmath: No such file or directory
```

gfortran links every program with `-lquadmath`, but Arch's `gcc-fortran` package doesn't depend on `libquadmath`. Until then the clean chroot had it by accident: `base-devel` needs `make`, which needs `guile`, then `gc`, and `gc` depended on `gcc-libs`, which holds every GCC runtime library. `gc` 8.2.12-2 dropped that dependency. The package lists in the logs of the 23rd (passed) and the 24th (failed) differ only in `gc`, `glib2`, and the loss of `gcc-libs` and four libraries it brought in, `libquadmath` among them. `gcc` itself didn't change.

Arch's own Docker images show the same. In `base-devel-20261220`, `gcc a.c -lquadmath` links. In `base-devel-20261227`, with the same `gcc`, it fails with the error above.

**Fix:** `build-repo.sh` installs `gcc-libs` in the chroot by name. That's what every package was built with up to the 23rd. When Arch's `gcc-fortran` depends on `libquadmath`, it can go.

## 2. fastjet.fr doesn't answer, three nights

On 22, 29 and 31 December, the build never got that far: `curl: (28) Failed to connect to fastjet.fr:80`, four times, over nine minutes. It has happened before ([make-fixes-log.md](make-fixes-log.md), [vm-tests-log.md](vm-tests-log.md)). fastjet's only download is on that server, and nightly fetched it again every night.

**Fix,** in two parts:

- **A second source.** `packages/source-mirrors.conf` names Gentoo's mirror of the same file. Gentoo's `Manifest` gives the same SHA-512 as Arch's PKGBUILD. `build-repo.sh` tries it first, keeps the file only if that checksum matches, and otherwise leaves the download to makepkg, from fastjet.fr. When `aur.lock` moves fastjet to a new version, add a line for the new file.
- **Kept downloads.** AUR packages' downloads now go to `build/sources`, and `nightly.yml` and `release.yml` keep that folder's archives from one run to the next in GitHub's cache. makepkg checks a kept file against the PKGBUILD's checksum or signature, like a new one. GitHub drops a cache after 7 days without use, and nightly uses it every night.

The second source was added after the first test run of this fix, on 31 December, which stopped at the same `curl: (28)`.

## What was tested

- The missing library, in Arch's Docker images, before and after.
- `makepkg` in the 27 December image: it uses a kept download with no network, and rejects one whose checksum is wrong.
- The unit tests, with six new ones for these changes. One other test, on version numbers, needs pacman's `vercmp` and didn't run there; CI runs it.

Then a full nightly run on the branch `fix/nightly-fastjet`, commit `cb5976d`, on 31 December: **every job passed.** fastjet built from Gentoo's copy. All seven smoke tests, both live boots, all seven installs and the accessibility tests passed on the new ISO. That run also closed the "Nightly build is failing" issue.

**Not tested:** `release.yml`, which has never run. It got the same two cache steps as `nightly.yml`.
