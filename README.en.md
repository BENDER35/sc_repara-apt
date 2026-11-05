# repara apt's 4000

[English](README.en.md) · [Español](README.es.md) · [Didactic guide](docs/didactic-guide.en.md)

**APT and Ubuntu repository error detector and repairer.**

`repara-apt.sh` is a Bash script that diagnoses why `apt-get update` or
`apt install` is failing and applies safe, reversible repairs. It is built for
the moment Ubuntu stops updating because of a missing GPG key, a third-party
repository that changed its codename, corrupted package lists or an interrupted
`dpkg` transaction.

> **Warning:** the script modifies `/etc/apt` and the `dpkg` state and, if you
> ask it to, disables repositories. It creates a backup in
> `/var/backups/repara-apt/` before touching anything. Read it, run it with
> `--dry-run` first and review what it proposes.

---

## Table of contents

- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Options](#options)
- [Examples](#examples)
- [How it works](#how-it-works)
- [Errors it repairs](#errors-it-repairs)
- [GPG keys, keyrings and Signed-By](#gpg-keys-keyrings-and-signed-by)
- [Safety, backups and rollback](#safety-backups-and-rollback)
- [Exit codes](#exit-codes)
- [Logging and diagnostics](#logging-and-diagnostics)
- [FAQ](#faq)
- [Documentation](#documentation)
- [Contributing](#contributing)
- [License](#license)

---

## Features

- **Side-effect-free diagnosis** with `--dry-run`: runs an isolated
  `apt-get update` using temporary lists and cache, leaving the system's own
  data untouched.
- **Locks and transactions**: detects running APT/dpkg processes, stale locks,
  a pending `dpkg --configure -a` and half-configured packages.
- **Broken dependencies**: uses `apt-get check`, `dpkg --audit` and
  `apt-get --fix-broken install` when needed.
- **Lists and cache**: cleans corrupted indexes, `Hash Sum mismatch`,
  `Unable to parse package file` and partial download leftovers.
- **Malformed sources**: fixes CRLF, UTF-8 BOM, a missing final newline,
  wrong permissions and invalid lines.
- **Duplicates**: finds the same entry repeated across files and comments out
  or disables only the redundant copy (never the last active one).
- **Outdated suites**: finds repositories still pointing at an old codename
  (`questing`, `noble`, …) that already publish the current suite and offers to
  migrate them.
- **GPG keys**: repairs `NO_PUBKEY`, `EXPKEYSIG`, `BADSIG` and `KEYEXPIRED` by
  fetching the key from the vendor, Launchpad or `keyserver.ubuntu.com`.
- **Modern keyrings**: installs keys in `/etc/apt/keyrings` and adds a
  per-repository `Signed-By`; merges missing keys into existing keyrings
  instead of replacing them.
- **Broken `Signed-By` paths**: detects missing paths, unreadable files and
  expired inline keys.
- **Environment checks**: clock, DNS, connectivity, TLS certificates, proxy,
  disk space and foreign architectures (`i386`).
- **No heavy dependencies**: only Bash, APT and standard Ubuntu utilities;
  `curl` and `gpg` are optional but recommended.
- **Full log** of everything detected and applied.

## Requirements

- Ubuntu (or an APT-based derivative). Tested on Ubuntu 26.04 "resolute" with
  APT 3.2.
- Bash 4.3 or newer.
- `sudo` or direct root access to repair. `--dry-run` works without root,
  although some checks are skipped.
- Recommended: `curl`, `gpg`, `ca-certificates`.
- Optional: `shellcheck` for development.

## Installation

There is nothing to install: it is a single file.

```bash
git clone https://github.com/BENDER35/sc_repara-apt.git
cd sc_repara-apt
chmod +x repara-apt.sh
```

You can also download the release ZIP and extract it.

To keep it available system-wide:

```bash
sudo install -m 755 repara-apt.sh /usr/local/sbin/repara-apt
sudo repara-apt --dry-run
```

## Quick start

```bash
# 1. Diagnosis: changes nothing
sudo ./repara-apt.sh --dry-run

# 2. Interactive repair (asks before each risky change)
sudo ./repara-apt.sh

# 3. Unattended repair, accepting the prompts
sudo ./repara-apt.sh --yes

# 4. Also migrate third-party repositories to the current suite
sudo ./repara-apt.sh --yes --fix-suites

# 5. Create official sources if none exist
sudo ./repara-apt.sh --yes --add-ubuntu-sources
```

The script lists every issue, proposes a repair and, at the end, runs
`apt-get update` again to verify that no critical errors remain.

## Options

| Option | Description |
| --- | --- |
| `-n`, `--dry-run`, `--check` | Diagnose only; do not modify the system. |
| `-y`, `--yes` | Answer "yes" to every question (non-interactive). |
| `-f`, `--force` | Force risky repairs and allow disabling repositories that remain broken. |
| `--fix-suites` | Migrate third-party repositories to the current Ubuntu suite/codename if the repo publishes it. |
| `--fix-arch` | Add `arch=amd64` to repositories that do not support `i386`. |
| `--add-ubuntu-sources` | Create `/etc/apt/sources.list.d/ubuntu.sources` when no official source exists. |
| `--wait[=SECONDS]` | Wait for `apt`/`dpkg` to finish (120 s by default). |
| `--offline` | Skip HTTP checks and key downloads. |
| `--no-backup` | Do not create a backup (not recommended). |
| `-v`, `--verbose` | Show more detail and the full APT output. |
| `-q`, `--quiet` | Reduce output to a minimum. |
| `-h`, `--help` | Show help. |
| `-V`, `--version` | Show the version. |

`--dry-run` and `--yes` can be combined: the former takes priority and nothing
is modified. `--offline` is useful when you suspect the network is the problem.

## Examples

**I just want to know what is broken**

```bash
sudo ./repara-apt.sh --dry-run --verbose
```

**`apt update` fails because of a GPG key**

```bash
sudo ./repara-apt.sh --dry-run
# Look for the "GPG key ... required by ..." lines
sudo ./repara-apt.sh
```

**An old PPA still points at `questing` while I am on `resolute`**

```bash
sudo ./repara-apt.sh --dry-run --fix-suites
sudo ./repara-apt.sh --fix-suites
```

**I suspect DNS or the clock is the problem**

```bash
sudo ./repara-apt.sh --dry-run --offline
timedatectl status
getent hosts archive.ubuntu.com
```

**Disable a broken repo without prompts**

```bash
sudo ./repara-apt.sh --yes --force
```

> `--force` never disables official Ubuntu repositories. For those it only
> warns and lets you review the URL.

## How it works

1. **Initialisation**: creates a private temporary directory, opens the log,
   detects the system and checks whether another APT/dpkg process is running.
2. **Backup**: saves sources, keyrings, preferences, `apt.conf.d` and the
   `dpkg` state in `/var/backups/repara-apt/<date-time>/`.
3. **Local diagnosis**: validates source files, duplicates, `Signed-By` paths,
   keys, suites, dependencies, permissions, disk space, clock, DNS and TLS.
4. **Real APT diagnosis**: runs `apt-get update` with temporary
   `Dir::State::Lists` and `Dir::Cache`. It sees the same errors you would,
   without polluting the system's lists.
5. **Analysis**: classifies errors (`NO_PUBKEY`, `404`, `Hash Sum mismatch`,
   `Release expired`, unsupported architecture, etc.) and finds the
   responsible repository entry.
6. **Repair**: applies only what is needed, asking for confirmation when the
   change is risky or affects a third party.
7. **Final verification**: runs `apt-get update`, `apt-get check` and
   `dpkg --audit` again, then summarises issues, repairs and warnings.

## Errors it repairs

| Symptom | Usual cause | Script action |
| --- | --- | --- |
| `NO_PUBKEY` | Repository public key is missing | Downloads the key and installs it with `Signed-By` |
| `EXPKEYSIG` / `KEYEXPIRED` | Expired key | Refreshes the key; warns if the vendor has not renewed it |
| `BADSIG` | Wrong or corrupted key | Replaces the affected keyring |
| `404 Not Found` | Wrong URL or suite | Tries the current suite; with `--force` may disable the repo |
| `does not have a Release file` | Misconfigured repo | Attempts a suite migration or disables with confirmation |
| `Release file expired` | Wrong clock or abandoned repo | Checks the clock and warns |
| `Hash Sum mismatch` | Corrupted indexes or proxy | Cleans lists and cache |
| `Unable to parse package file` | Damaged list file | Cleans corrupted indexes |
| `doesn't support architecture 'i386'` | amd64-only repo with i386 enabled | Adds `arch=amd64` with `--fix-arch` |
| `Conflicting values set for option Signed-By` | Duplicate source | Detects and comments out the duplicate |
| `dpkg was interrupted` | Interrupted transaction | Runs `dpkg --configure -a` |
| `unmet dependencies` | Broken dependencies | Offers `apt-get --fix-broken install` |
| `Certificate verification failed` | Outdated CA store | Reinstalls `ca-certificates` |
| `Temporary failure resolving` | DNS/network | Reports it; does not invent a repair |
| APT lock | Another process or an orphan lock | Waits or clears the lock with `--force` |

## GPG keys, keyrings and Signed-By

APT verifies that a repository's indexes are signed. To do that it uses the
public keys you provide. There are two main approaches:

- **Global keyring**: any file in `/etc/apt/trusted.gpg.d/`. It is convenient,
  but one key applies to *every* repository.
- **Per-repository `Signed-By`**: the recommended approach. Each entry points
  to its own key, usually in `/etc/apt/keyrings/`.

The script prefers the second one. If a repo already uses its own keyring, it
**merges** the missing key into that keyring instead of replacing it, so
already-working signatures keep working. If the key is inline in a `.sources`
file, it treats it as such and warns when it is expired.

Typical `NO_PUBKEY` flow:

```bash
# 1. See which repo and key are missing
sudo ./repara-apt.sh --dry-run | grep -iE 'clave|key|NO_PUBKEY'

# 2. Repair
sudo ./repara-apt.sh

# 3. Verify
sudo apt-get update
```

## Safety, backups and rollback

- The backup is stored in `/var/backups/repara-apt/<YYYYMMDD-HHMMSS>/` and
  includes `MANIFEST.txt` with the date, system and origin.
- Disabled repositories are moved to
  `/etc/apt/sources.list.d/repara-apt-disabled/` with the date in the filename.
  Commented lines carry a `# repara-apt:` marker.
- Nothing is disabled without confirmation. `--yes` accepts the prompts, but
  official Ubuntu repositories remain protected.
- The script does not install third-party packages or run remote scripts: it
  only downloads public keys and validates them as GPG keys before installing.
- To restore a backup:

```bash
ls /var/backups/repara-apt/
sudo cp -a /var/backups/repara-apt/20261105-190000/sources.list.d/. /etc/apt/sources.list.d/
sudo cp -a /var/backups/repara-apt/20261105-190000/trusted.gpg.d/. /etc/apt/trusted.gpg.d/
sudo apt-get update
```

If you disabled a repo and want it back, move the file from
`repara-apt-disabled/` or uncomment the marked line.

## Exit codes

| Code | Meaning |
| --- | --- |
| `0` | No issues, or all of them repaired. |
| `1` | Some issues remain unresolved (check the log). |
| `2` | Usage error (unknown option, invalid value). |
| `3` | Missing permissions, backup failure or safety abort. |
| `130` | Interrupted with Ctrl+C. |

## Logging and diagnostics

- As root: `/var/log/repara-apt.log`.
- As a normal user (dry-run only): `~/.cache/repara-apt.log`.
- You can override the path with the `REPARA_APT_LOG` variable:

```bash
sudo REPARA_APT_LOG=/tmp/repara.log ./repara-apt.sh --dry-run
```

If something still fails, attach this to your report:

```bash
sudo ./repara-apt.sh --dry-run --verbose > /tmp/repara-apt-diag.txt 2>&1
cat /etc/os-release
apt-get --version | head -1
```

## FAQ

**Is it safe to run on a production server?**
Yes, if you start with `--dry-run` and review the proposal. Still, take a
snapshot or system backup before a large repository change.

**Will it disable my PPAs?**
Only if they are broken, you accept the prompt and, with `--force`, there is no
other possible repair. Official Ubuntu repositories are never disabled
automatically.

**Do I need internet access?**
To repair keys and check suites, yes. With `--offline` the script limits itself
to local checks.

**Does it work on Debian?**
The script targets Ubuntu. It may partially work on Debian, but codenames and
official sources are different.

**Why does it run `apt-get update` twice?**
The first run is an isolated diagnosis so your lists are not touched. The
second is the real verification after the repairs.

**Can I run it without `curl` or `gpg`?**
Yes, but it will not be able to download or validate keys, or check suites over
HTTP. Installing them is recommended.

## Documentation

- [Didactic guide in English](docs/didactic-guide.en.md): explains APT, GPG and
  the errors from scratch, with safe exercises.
- [Guía didáctica en español](docs/guia-didactica.es.md)
- [Spanish README](README.es.md)
- [Changelog](CHANGELOG.md)
- [Release notes](RELEASE_NOTES.md)

## Contributing

1. Open an issue with the symptom, the `--dry-run --verbose` output and your
   Ubuntu version.
2. For code changes, run:

```bash
bash -n repara-apt.sh
shellcheck -S warning repara-apt.sh
```

3. Keep the script's style: small functions, clear messages and no destructive
   repair without confirmation.

Repositories:

- GitHub: <https://github.com/BENDER35/sc_repara-apt>
- GitLab (backup): <https://gitlab.com/grandrodri3/sc_repara-apt>

## License

MIT. See [LICENSE](LICENSE).

Made with care so that `apt` says "All packages are up to date" again instead
of "W: Something went wrong".
