# Release notes — repara apt's 4000 v1.0.0

**Release date:** 2026-11-05
**Artifact:** `repara-apts-4000-v1.0.0.zip`
**License:** MIT

## What is this?

`repara apt's 4000` is a single-file Bash tool that detects and repairs common
APT and Ubuntu repository failures. It is designed for the classic "my Ubuntu
stopped updating" situation: missing GPG keys, old PPAs, corrupted indexes,
duplicate sources, broken dependencies and interrupted `dpkg` transactions.

## Highlights

- **Safe diagnosis first.** `--dry-run` runs an isolated `apt-get update` with
  temporary lists and cache, so you see the real errors without touching the
  system's package data.
- **GPG repair included.** Handles `NO_PUBKEY`, `EXPKEYSIG`, `BADSIG` and
  `KEYEXPIRED`, downloads keys from vendors or Launchpad, installs them under
  `/etc/apt/keyrings` and sets per-repository `Signed-By`.
- **Merges instead of overwriting.** When a repo already has its own keyring,
  the missing key is merged into it, preserving signatures that already work.
- **Protected official repos.** Third-party repositories can be disabled with
  confirmation; official Ubuntu repositories are never disabled automatically.
- **Backups and traceability.** Every run backs up `/etc/apt` and the `dpkg`
  state to `/var/backups/repara-apt/`, and writes a full log.
- **Bilingual documentation.** Spanish and English READMEs, plus didactic
  guides that explain APT, GPG, keyrings and `Signed-By` from scratch.

## Requirements

- Ubuntu or an APT-based derivative (tested on Ubuntu 26.04 "resolute",
  APT 3.2).
- Bash 4.3+.
- `sudo` or root for repairs; `--dry-run` works without root.
- Recommended: `curl`, `gpg`, `ca-certificates`.

## Quick start

```bash
unzip repara-apts-4000-v1.0.0.zip
cd repara-apts-4000-v1.0.0
chmod +x repara-apt.sh

sudo ./repara-apt.sh --dry-run   # diagnosis only
sudo ./repara-apt.sh             # interactive repair
sudo ./repara-apt.sh --yes       # unattended repair
```

## Verify the download

```bash
sha256sum -c SHA256SUMS
```

## Documentation

- `README.md` — bilingual entry point
- `README.es.md` / `README.en.md` — full documentation
- `docs/guia-didactica.es.md` — Spanish didactic guide
- `docs/didactic-guide.en.md` — English didactic guide
- `CHANGELOG.md` — full change list

## Safety reminder

Review the `--dry-run` output before applying changes. The tool modifies
`/etc/apt` and the `dpkg` state; it creates a backup, but a snapshot is still
recommended on production systems.

## Links

- GitHub: <https://github.com/BENDER35/sc_repara-apt>
- GitLab (backup): <https://gitlab.com/grandrodri3/sc_repara-apt>
