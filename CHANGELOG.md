# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-11-05

### Added

- Initial release of `repara-apt.sh`, a single-file APT and Ubuntu repository
  repair tool.
- Isolated `apt-get update` diagnosis using temporary `Dir::State::Lists` and
  `Dir::Cache`, so the system's package lists are not modified during
  detection.
- Repairs for `NO_PUBKEY`, `EXPKEYSIG`, `BADSIG` and `KEYEXPIRED`, including
  vendor key downloads, Launchpad PPA fingerprint lookup and
  `keyserver.ubuntu.com` fallback.
- Modern keyring handling: per-repository `Signed-By`, installation under
  `/etc/apt/keyrings`, and merging missing keys into existing keyrings.
- Detection of broken `Signed-By` paths, unreadable key files, expired inline
  keys and legacy global keyrings.
- Source validation: CRLF, UTF-8 BOM, missing final newline, permissions,
  invalid lines, empty files and duplicate entries.
- Suite/codename checks with optional migration (`--fix-suites`), `404` and
  missing `Release` handling.
- Repository disable flow with confirmation, moved to
  `/etc/apt/sources.list.d/repara-apt-disabled/`.
- `dpkg` and dependency repair (`dpkg --configure -a`,
  `apt-get --fix-broken install`), list/cache cleanup, TLS certificate repair.
- Environment checks: clock, DNS, connectivity, disk space, proxy and foreign
  architectures (`i386`).
- `--dry-run`, `--yes`, `--force`, `--fix-suites`, `--fix-arch`,
  `--add-ubuntu-sources`, `--wait`, `--offline`, `--no-backup`, `--verbose`
  and `--quiet` options.
- Automatic backup under `/var/backups/repara-apt/<timestamp>/` with a
  manifest, and full logging to `/var/log/repara-apt.log` (root) or
  `~/.cache/repara-apt.log`.
- Bilingual documentation: Spanish and English READMEs plus didactic guides
  covering APT, GPG, keyrings, `Signed-By` and safe exercises.
- MIT license, release notes and a reproducible ZIP artifact with SHA-256
  checksum.

### Fixed

- Isolated runs no longer confuse `packagekitd` or the unattended-upgrades
  shutdown helper with an active package transaction.
- Expired-key detection now considers whether at least one valid signing
  subkey exists, avoiding false positives on keyrings with old subkeys.
- `deb822` field replacement and `Signed-By` updates no longer rely on
  fragile tab-separated parsing.
- Lock files without a holding process are only removed with `--force`, since
  APT's real lock is advisory.
- An empty `/etc/apt/sources.list` is no longer reported when modern
  `.sources` files are in use.

[1.0.0]: https://github.com/BENDER35/sc_repara-apt/releases/tag/v1.0.0
