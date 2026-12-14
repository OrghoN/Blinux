# Where to host the ISO

Written 2026-12-05. The ISO is 3588 MiB, mostly the offline package cache that lets a blind user install with no network. GitHub Releases takes at most 2 GiB per file. This compares where else it could go, free options first.

**Decided:** you chose **Cloudflare R2 for the ISO, with the checksums and signatures on the GitHub release**. It's set up in `scripts/publish-iso.sh` and `release.yml`, and steps 6 to 8 of [your steps to the first release](next-steps.md#your-steps-to-the-first-release) create the bucket and its keys. The comparison below is kept for reference, including the SourceForge option it recommended before you chose; switching later would change only `publish-iso.sh` and the upload step in `release.yml`.

Free tiers change. The limits below are what each service published as of my training data, not checked today: confirm them on the service's pricing page before you set one up.

## What matters here

- **Cost:** free storage for about two releases (about 7 GiB), and downloads that don't bill per download.
- **A plain download link.** A blind user, or a sighted friend helping, should get the file from one URL, with no countdown page, captcha or "virus scan" interstitial, and from `curl` or `wget` too.
- **CI can upload to it**, so `release.yml` keeps doing the release.
- **Trust doesn't depend on the host.** The ISO is signed (step 6), and the checksums and signature stay on the GitHub release. Any host will do, provided users verify the ISO.

## The options

### SourceForge

Free file hosting for open source projects, used by many Linux distributions for their ISOs.

- **Strengths:**
  - Free, with no card needed.
  - Unlimited downloads, served from a worldwide mirror network.
  - Files of several GiB are fine.
  - Direct links (`https://downloads.sourceforge.net/project/NAME/...`) redirect straight to a mirror, so `curl -L` and `wget` work.
  - Uploads by `rsync` or SFTP over SSH, which CI can do with a key stored as a secret.
- **Weaknesses:**
  - The project's download pages carry ads and a short "your download will start" page. They're cluttered with a screen reader, so the README should give the direct link.
  - It has an old reputation for bundling adware with downloads (2013–2015, under former owners; it stopped). Some people still distrust it, which the signature answers.
  - A second project page to keep up, next to GitHub.

### Internet Archive (archive.org)

- **Strengths:**
  - Free, with no practical size limit.
  - Meant to be permanent.
  - Every upload gets a torrent automatically.
  - Plain direct download URLs.
  - Uploads through its S3-like API or the `ia` command-line tool, which CI can run.
- **Weaknesses:**
  - Downloads are often slow (a few MB/s or less), so a 3.5 GiB ISO can take a long time.
  - It's an archive, not a release host. Taking an old version down is awkward, and new uploads take a while to become available.
  - It's best as a second copy, not the main download.

### Backblaze B2

S3-compatible object storage.

- **Strengths:**
  - The first 10 GB stored is free.
  - Downloads are free up to three times the average amount stored each month (about 20 GB a month for two releases). Past that they're cheap: about a cent per GB, roughly 4 cents per download.
  - Downloads served through Cloudflare's CDN have been free of that limit.
  - Plain public URLs.
  - Works with any S3 upload tool in CI.
- **Weaknesses:**
  - The free download allowance is about 5 ISO downloads a month. A popular release costs a little money, or needs Cloudflare in front, which needs a domain.
  - An account to keep.

### Cloudflare R2

S3-compatible object storage.

- **Strengths:**
  - 10 GB-month of storage free.
  - Downloads (egress) are always free, however many.
  - Fast, behind Cloudflare's CDN.
  - Works with any S3 upload tool in CI.
- **Weaknesses:**
  - Enabling R2 needs a payment card on file, even on the free tier.
  - Its free public URL (`*.r2.dev`) is rate-limited and meant for development. For real downloads Cloudflare expects a custom domain on Cloudflare, which costs about USD 10 a year.
  - 10 GB holds about two releases, so old ones must be deleted.

### GitLab (release assets or the generic package registry)

- **Strengths:** free, and files of a few GiB are accepted in the package registry.
- **Weaknesses:**
  - The free tier has a storage limit per namespace (about 10 GiB).
  - GitLab has announced data transfer limits for free accounts.
  - It means mirroring or moving the project to a second forge just for files.

### BitTorrent with a web seed

- **Strengths:**
  - Free, and downloads scale with demand.
  - The torrent checks the data itself.
  - A web seed (a plain HTTP copy, from any of the hosts above) keeps it downloadable with no peers.
- **Weaknesses:**
  - Torrent clients are another tool to learn by ear.
  - It's a complement, never the only way to download.
  - Archive.org makes a torrent for free.

### Consumer cloud drives (Google Drive, Dropbox, MEGA, OneDrive)

- **Strengths:** free storage, often 15 GB or more.
- **Weaknesses:**
  - Large public downloads hit a "can't scan for viruses" page or daily download quotas.
  - MEGA needs its own downloader for large files.
  - Links aren't stable, and the pages are hard to use with a screen reader.
  - They're not meant for distributing software, and accounts get limited when a file is popular.
  - **Not recommended.**

### Mirrors run by universities and open source hosts

For example, the Oregon State University Open Source Lab (OSUOSL), or a mirror at your own institution.

- **Strengths:** free, fast and reliable, made for distributing open source releases.
- **Weaknesses:**
  - You have to apply, and a new project with no users yet may not be accepted.
  - Uploads go through their process.
  - An institutional mirror may end when your affiliation does.
  - Worth asking once Blinux has users, not something to wait on for v0.1.0.

### A server of your own (a VPS)

- **Strengths:** full control.
- **Weaknesses:**
  - Not free: from a few dollars a month.
  - Bandwidth limits.
  - One more machine to keep patched.
  - **Not recommended** while free options exist.

### Stay on GitHub: split the ISO, or make it smaller

Covered in [repo-state.md](repo-state.md#the-iso-is-over-githubs-2-gib-limit).

- **Splitting:** free, but users must join the parts before writing the USB stick, an awkward extra step by ear.
- **No offline cache:** a 1 GiB ISO, but installs then need a network from the first minute, and Wi-Fi setup is the hardest part to do by ear.
- **Trimming the base stack** helps, but doesn't get under 2 GiB.

## Side by side

| Option | Free storage | Free downloads | Card needed | Plain link, by ear | CI upload |
| --- | --- | --- | --- | --- | --- |
| SourceForge | Yes, no fixed limit for projects | Unlimited | No | Yes, with the direct link | rsync or SFTP |
| Internet Archive | Yes | Unlimited, slow | No | Yes | `ia` tool, S3-like API |
| Backblaze B2 | 10 GB | About 3× stored per month | No | Yes | S3 |
| Cloudflare R2 | 10 GB | Unlimited | Yes | Yes, with a domain | S3 |
| GitLab | About 10 GiB per namespace | Limited | No | Yes | API |
| Torrent + web seed | Needs another host for the seed | Unlimited | No | Needs a client | Any |
| Cloud drives | 15 GB or more | Quotas | No | No | Awkward |
| Split on GitHub | Yes | Unlimited | No | No: parts to join | Already there |

## Recommendation

**SourceForge as the main download, the Internet Archive as a second copy, and the GitHub release for the checksums and signature.**

- **It's completely free, with no card and no limit on downloads.** That's what you asked to prioritize, and it's the only main-download option where a popular release costs nothing and needs nothing more.
- **It keeps the offline install,** the property that matters most for a talking installer.
- **The direct link works without the download page,** so the README and the release notes give that link. A screen reader user never has to get past ads or a countdown.
- **The Internet Archive copy** costs nothing more. It keeps old releases and gives a torrent.
- **The signature keeps the host out of the trust question.** Users check the ISO against the GitHub release's `sha256sums` and signature, whichever copy they downloaded.

**If you'd rather not use SourceForge** because of its ads or its past, use Cloudflare R2 behind a domain of your own. Downloads stay free however popular the ISO gets, and the pages are clean. The cost is a card on file and about USD 10 a year for the domain. Backblaze B2 needs neither, but its free download allowance is about 5 ISOs a month.

### What it takes

1. Create a SourceForge project, named `blinux` if it's free. Add an SSH key for uploads, then store the private key as a secret in the `release` environment.
2. Change `release.yml`:
   - Upload the ISO to SourceForge with `rsync` over SSH, and to the Internet Archive with the `ia` tool, using an archive.org key in the same environment.
   - Attach only the checksums, the signature and a link to the GitHub release.
   - Keep the size check, now as a check that the ISO went elsewhere.
3. In the README and the release notes, give the direct download link and the commands to verify the signature.

Claude can make the `release.yml`, `publish-iso.sh` and README changes once you've created the accounts, in place of the R2 setup in steps 6 to 8 of [next-steps.md](next-steps.md).
