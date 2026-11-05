# A didactic guide to APT, GPG and `repara apt's 4000`

This guide explains **why** APT fails on Ubuntu, **what** the most common error
messages mean and **how** to repair them with judgement. You do not need to be
a systems administrator: we start from scratch and build up. At the end you
will find safe exercises to practise without breaking your installation.

> This guide accompanies the [`repara-apt.sh`](../repara-apt.sh) script. You
> can read it on its own, but the examples use its options.

---

## Table of contents

1. [Who this guide is for](#1-who-this-guide-is-for)
2. [APT in five minutes](#2-apt-in-five-minutes)
3. [Where everything lives](#3-where-everything-lives)
4. [The two source formats](#4-the-two-source-formats)
5. [What really happens during `apt update`](#5-what-really-happens-during-apt-update)
6. [GPG signatures: the heart of the system](#6-gpg-signatures-the-heart-of-the-system)
7. [The errors, one by one](#7-the-errors-one-by-one)
8. [Manual diagnosis step by step](#8-manual-diagnosis-step-by-step)
9. [How `repara-apt.sh` works](#9-how-repara-aptsh-works)
10. [Safe lab](#10-safe-lab)
11. [Best practices](#11-best-practices)
12. [Glossary](#12-glossary)
13. [References](#13-references)

---

## 1. Who this guide is for

For you if:

- `sudo apt update` ends with `W:` or `E:` lines and you are not sure what to
  do.
- You installed a program from its website and it added a repository that now
  fails.
- You upgraded Ubuntu and a PPA was left on the previous codename.
- You want to understand what a script does before running it as root.
- You are studying for a certification or want to organise your Debian/Ubuntu
  package-management knowledge.

You do not need to know Bash to read the first sections. The lab does assume
some terminal confidence.

---

## 2. APT in five minutes

### 2.1. Three different layers

In Ubuntu people say "APT" for everything, but there are three layers:

| Layer | Tool | What it does |
| --- | --- | --- |
| Low-level package manager | `dpkg` | Installs, configures and removes `.deb` files. It does not resolve dependencies or download anything. |
| High-level manager | `apt`, `apt-get` | Reads repositories, resolves dependencies, downloads packages and calls `dpkg`. |
| Indexes | `apt update` | Downloads the lists of available packages and verifies their signatures. |

When you run `apt install htop`:

1. APT looks at the local indexes (`/var/lib/apt/lists/`) to find out which
   versions exist.
2. It resolves dependencies using what those indexes contain.
3. It downloads the `.deb` files from the repository URLs.
4. It calls `dpkg` to install and configure them.

That is why, if the indexes are stale or corrupted, APT may claim a package
"does not exist" even though it does. And if a signature does not match, APT
refuses to use the index: that is a security feature, not a whim.

### 2.2. Repository, suite, component

A repository entry answers three questions:

- **Where?** The base URL, for example `http://archive.ubuntu.com/ubuntu`.
- **Which version?** The *suite* or *codename*: `resolute`, `resolute-updates`,
  `noble`, `jammy`…
- **Which part?** The *components*: `main`, `restricted`, `universe`,
  `multiverse`.

A third-party repository usually has its own suite (`stable`, `all`, the Ubuntu
codename, etc.). Not all of them use the Ubuntu codename, and that matters:
migrating blindly can break the repo.

### 2.3. `update` is not `upgrade`

- `apt update` downloads **indexes** (the catalogue). It installs nothing.
- `apt upgrade` installs **new versions** of what you already have.
- `apt full-upgrade` may also add or remove packages to resolve dependencies.

Many repository errors show up during `update`, before any installation.

---

## 3. Where everything lives

These are the paths you should know:

```
/etc/apt/
├── sources.list                 # classic format (one line per repo)
├── sources.list.d/              # one file per repo
│   ├── ubuntu.sources           # deb822 format (modern)
│   ├── docker.list              # classic format
│   └── repara-apt-disabled/     # repos disabled by the script
├── keyrings/                    # per-repository keys (recommended)
├── trusted.gpg                  # old global keyring (avoid)
├── trusted.gpg.d/               # global keys (legacy)
├── preferences.d/               # version pins
└── apt.conf.d/                  # configuration and hooks

/var/lib/apt/lists/              # downloaded indexes
/var/cache/apt/archives/         # downloaded .deb packages
/var/lib/dpkg/status             # installed package state
/var/log/apt/                    # APT history
/var/log/dpkg.log                # dpkg history
```

Mental model:

- **Sources** = where to download from.
- **Keyrings** = what to verify with.
- **Lists** = the already-downloaded, signed catalogue.
- **Cache** = already-downloaded `.deb` packages.
- **dpkg state** = what is installed and configured.

When something fails, first identify which of those five layers is involved.

---

## 4. The two source formats

### 4.1. Classic format (`.list` and `sources.list`)

One line per repository:

```text
deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu resolute stable
```

Anatomy:

```
deb  [options]  URL                          suite    components...
│    │          │                            │        └─ main, stable...
│    │          │                            └─ resolute, noble, stable...
│    │          └─ repository base
│    └─ arch=, signed-by=, lang=, target=...
└─ deb (binaries) or deb-src (source code)
```

Lines starting with `#` are comments. A file with CRLF (Windows line endings)
or a BOM may cause APT to ignore lines without a clear warning.

### 4.2. deb822 format (`.sources`)

This is the modern format and the one Ubuntu uses by default since 24.04. Each
"stanza" is a block of fields:

```text
Types: deb
URIs: http://archive.ubuntu.com/ubuntu
Suites: resolute resolute-updates resolute-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://security.ubuntu.com/ubuntu
Suites: resolute-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
```

Important fields:

| Field | Meaning |
| --- | --- |
| `Types` | `deb`, `deb-src` |
| `URIs` | One or more base URLs |
| `Suites` | One or more suites/codenames |
| `Components` | Space-separated components |
| `Architectures` | Allowed architectures (`amd64`, `arm64`…) |
| `Signed-By` | Key path, fingerprint or inline key block |
| `Enabled` | `yes`/`no`; lets you disable without deleting |

Advantages: it supports multiple suites and components without repeating the
URL, it is easier to read and it allows inline keys. Disadvantage: a bad
indentation or an unterminated block can break the whole file.

### 4.3. Which one does my system use?

```bash
ls -l /etc/apt/sources.list /etc/apt/sources.list.d/
grep -R "^deb\|^Types:" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null
```

On modern Ubuntu it is normal for `/etc/apt/sources.list` to be empty and for
everything to live in `/etc/apt/sources.list.d/*.sources`. An empty
`sources.list` is **not** an error in that case.

---

## 5. What really happens during `apt update`

Simplified:

1. APT reads every active source.
2. For each URL and suite it builds a path:
   `URL/dists/SUITE/InRelease` or `URL/dists/SUITE/Release`.
3. It downloads `InRelease` (a signed Release) or `Release` + `Release.gpg`
   (a detached signature).
4. It verifies the signature using the keys allowed for that entry.
5. It checks that the `Release` file has not expired (`Valid-Until`).
6. It downloads the `Packages.xz`, `Sources.xz`, etc. indexes.
7. It verifies that their hashes match the ones declared in `Release`.
8. It stores everything in `/var/lib/apt/lists/`.

Each step can fail in a different way:

| Step | Typical error |
| --- | --- |
| 2 | `404 Not Found`, `does not have a Release file` |
| 4 | `NO_PUBKEY`, `BADSIG`, `EXPKEYSIG`, `is not signed` |
| 5 | `Release file expired` |
| 7 | `Hash Sum mismatch` |
| 8 | `Unable to parse package file`, permissions, disk full |

Understanding this lets you read the error and know where to look. A `404` is
not fixed by adding keys, and a `NO_PUBKEY` is not fixed by changing the URL.

---

## 6. GPG signatures: the heart of the system

### 6.1. Why a repository is signed

A repository is a folder on a server. If an attacker could change the packages,
they could run code as root on your machine. To prevent that, the vendor signs
the `Release` file with its private key. Your machine only accepts the
repository if it can verify that signature with the matching public key.

That is why APT does not say "download and trust": it says "download, verify
and, if I cannot verify, refuse".

### 6.2. Public key, fingerprint and key ID

- **Public key**: the file installed on the system.
- **Fingerprint**: 40 hexadecimal characters that uniquely identify the key.
  This is what you should compare against the vendor's website.
- **Key ID**: the last 8 or 16 characters of the fingerprint. This is what
  usually appears in errors (`NO_PUBKEY 5AC01A19A09FA9A6`).

```bash
# Show the keys in a keyring
gpg --show-keys --with-fingerprint /etc/apt/keyrings/docker.asc

# Show the fingerprint of a downloaded key
gpg --show-keys --with-fingerprint key.asc
```

### 6.3. Where keys are stored

| Path | Use | Recommendation |
| --- | --- | --- |
| `/usr/share/keyrings/` | Keys shipped by system packages (Ubuntu, etc.) | Do not edit by hand |
| `/etc/apt/keyrings/` | Per-repository keys | **Recommended** |
| `/etc/apt/trusted.gpg.d/` | Legacy global keyrings | Avoid for new repos |
| `/etc/apt/trusted.gpg` | Old global keyring | Avoid |

A key in `trusted.gpg.d` applies to **every** repository. A key in
`/etc/apt/keyrings` only applies to the repo that references it through
`Signed-By`. That separation is what prevents a compromised repo from signing
another repo's indexes.

### 6.4. `Signed-By` in practice

In deb822 format:

```text
Signed-By: /etc/apt/keyrings/example.gpg
```

It also accepts a fingerprint:

```text
Signed-By: 9DC858229FC7DD38854AE2D88D81803C0EBFCD88
```

Or an inline key (a `-----BEGIN PGP PUBLIC KEY BLOCK-----` block). An inline key
is convenient for a single repo, but it makes the file huge and hard to
maintain.

In classic format:

```text
deb [signed-by=/etc/apt/keyrings/example.gpg] https://repo.example.com/ubuntu stable main
```

### 6.5. The flow of a key repair

When you see `NO_PUBKEY`:

1. Identify the repo and the key:
   ```bash
   sudo apt-get update 2>&1 | grep -B2 -A2 NO_PUBKEY
   ```
2. Find the key on the vendor's official website. Do not download it from a
   forum.
3. Verify the fingerprint against the one the vendor publishes.
4. Install it in `/etc/apt/keyrings/` with `644` permissions.
5. Add `Signed-By` to the repo entry (or use the inline key if the vendor says
   so).
6. Run `sudo apt-get update`.

The script automates steps 1, 2, 4 and 5 for known vendors and Launchpad PPAs.
Even so, fingerprint verification is a human responsibility: if the vendor
changed keys, confirm that the new one is legitimate.

---

## 7. The errors, one by one

### 7.1. `NO_PUBKEY`

```text
W: GPG error: https://releases.warp.dev/linux/deb stable Release:
   The following signatures couldn't be verified because the public key
   is not available: NO_PUBKEY 5AC01A19A09FA9A6
E: The repository '...' is not signed.
```

**What it means:** APT has the index, but not the public key that signed it.

**Causes:** a new repo without its key installed, a deleted key, a key rotated
by the vendor, or a key installed in a keyring that does not correspond to that
entry.

**Fix:** download and install the correct key and point `Signed-By` at it. If a
keyring already existed, merge the new key into it.

**Careful:** any key with that ID will not do. Verify the fingerprint and the
source.

### 7.2. `EXPKEYSIG` and `KEYEXPIRED`

```text
W: GPG error: ... The following signatures were invalid:
   EXPKEYSIG 1234ABCD5678EF90 Vendor Name
```

**What it means:** the key exists but has expired. GPG keys have a validity
date. The vendor must renew it or publish a new one.

**Fix:** refresh the key from the vendor's server or from
`keyserver.ubuntu.com`. If the key is still expired, the problem is on the
vendor's side: there is no local repair. You can disable the repo in the
meantime.

**Important nuance:** a keyring may contain old expired subkeys and a valid
signing subkey. Looking only at the first date is not enough: you must check
whether at least one valid signing key exists.

### 7.3. `BADSIG`

```text
W: GPG error: ... The following signatures were invalid:
   BADSIG 1234ABCD5678EF90 Vendor Name
```

**What it means:** the signature does not match the key, or the installed key
is corrupted or from another version.

**Fix:** replace the keyring with the vendor's correct key. Unlike `NO_PUBKEY`,
here you should replace rather than merge.

### 7.4. `404 Not Found` and `does not have a Release file`

```text
E: The repository 'https://ppa.launchpadcontent.net/user/ppa/ubuntu questing Release' does not have a Release file.
```

**What it means:** the URL or the suite does not exist (or the repo was
archived).

**Causes:** the PPA does not publish for your Ubuntu version; the codename
changed; the URL has a typo; the repo was removed.

**Fix:** check whether the repo publishes your current suite:
`URL/dists/CODENAME/Release`. If it does, migrate the suite. If it does not,
disable the repo or find the correct version. **Do not** change the codename
blindly: if the repo does not publish it, it will keep failing.

### 7.5. `Release file expired`

**What it means:** the repo's `Release` file has a `Valid-Until` date in the
past.

**Causes:** the machine's clock is wrong, the repo is abandoned, or the mirror
is out of sync.

**Fix:** check the clock (`timedatectl status`) and, if it is correct, contact
the vendor or disable the repo. Forcing
`Acquire::Check-Valid-Until=false` is a dangerous patch: it disables a security
protection.

### 7.6. `Hash Sum mismatch`

**What it means:** the downloaded index does not match the hash declared in
`Release`.

**Causes:** a proxy or CDN serving an old version, a corrupted download, a
broken mirror, or mixed local lists.

**Fix:** clean `/var/lib/apt/lists/` and the partial cache, then download
again. If it persists, try another network or check the proxy.

### 7.7. `doesn't support architecture 'i386'`

**What it means:** you have the `i386` architecture enabled and a repo only
publishes `amd64`. APT tries to download `i386` and the repo says it does not
have it.

**Fix:** add `arch=amd64` to that entry (the script's `--fix-arch` option) or
remove `i386` from the system if you do not need it:

```bash
dpkg --print-foreign-architectures
# Only if you have no installed i386 packages:
sudo dpkg --remove-architecture i386
```

### 7.8. `Conflicting values set for option Signed-By`

**What it means:** the same URL and suite appear in two files with different
`Signed-By` values.

**Fix:** find the duplicate, keep a single entry and comment out or disable the
other one. The script detects this and comments out the redundant copy.

### 7.9. `dpkg was interrupted`

**What it means:** an installation was cut short (power loss, closed terminal,
out of space).

**Fix:**

```bash
sudo dpkg --configure -a
sudo apt-get --fix-broken install
```

If a specific package reports an error, check `/var/log/dpkg.log`.

### 7.10. APT locks

```text
E: Could not get lock /var/lib/dpkg/lock-frontend. It is held by process 1234
```

**What it means:** another process is using APT/dpkg (automatic updates,
software centre, another terminal).

**Fix:** wait for it to finish. Do not delete the lock lightly. A lock file
without a process does not actually block anything: the lock is `flock`. If it
really is orphaned, the script clears it only with `--force`.

### 7.11. `Certificate verification failed`

**What it means:** the server's TLS certificate cannot be verified.

**Causes:** an outdated CA store, a wrong clock, a TLS-intercepting proxy, or
an expired server certificate.

**Fix:** check the clock, reinstall `ca-certificates` and, if there is a proxy,
configure it correctly. Do not disable TLS verification as a habit.

### 7.12. `Temporary failure resolving`

**What it means:** APT cannot resolve the server name.

**Causes:** no network, misconfigured DNS, VPN, a broken `/etc/resolv.conf`,
firewall.

**Fix:** check `getent hosts archive.ubuntu.com`, `resolvectl status` or
`cat /etc/resolv.conf`. The script detects it but does not change your network.

---

## 8. Manual diagnosis step by step

Even if you use the script, it is worth knowing how to do this by hand. This
sequence works for almost any failure:

### Step 1: identify the exact error

```bash
sudo apt-get update 2>&1 | tee /tmp/apt-update.log
grep -E '^(W|E):' /tmp/apt-update.log
```

Do not work from memory: copy the literal message.

### Step 2: locate the affected entry

```bash
grep -R "releases.warp.dev\|NO_PUBKEY" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null
```

### Step 3: check whether the repo exists for your suite

```bash
. /etc/os-release
echo "$VERSION_CODENAME"
curl -sSI "https://releases.warp.dev/linux/deb/dists/stable/InRelease" | head -5
curl -sSI "https://releases.warp.dev/linux/deb/dists/$VERSION_CODENAME/InRelease" | head -5
```

A `200` means it exists; a `404` means it does not.

### Step 4: inspect the keys

```bash
# Which keys are there?
ls -l /etc/apt/keyrings/ /etc/apt/trusted.gpg.d/

# Is the repo key there?
gpg --show-keys --with-fingerprint /etc/apt/keyrings/my-repo.gpg

# Is it expired?
gpg --with-colons --show-keys /etc/apt/keyrings/my-repo.gpg | awk -F: '$1=="pub"||$1=="sub"{print $1,$5,$7,$12}'
```

### Step 5: isolate the problem

```bash
# Check only the suspect repo, without touching the rest
sudo apt-get update \
  -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/my-repo.list \
  -o Dir::Etc::sourceparts=- \
  -o Dir::State::Lists=/tmp/lists-test \
  -o Dir::Cache=/tmp/cache-test
```

If that command works, the problem is in another entry. If it fails, you have
found the culprit.

### Step 6: repair and verify

Apply the minimal change, run `sudo apt-get update` and check that no `E:`
lines remain. Keep a copy of the file before editing it:

```bash
sudo cp -a /etc/apt/sources.list.d/my-repo.list /root/my-repo.list.bak
```

---

## 9. How `repara-apt.sh` works

The script follows this order:

1. **Pre-flight checks:** APT/dpkg processes, locks, clock, DNS, disk space.
2. **Backup:** all relevant `/etc/apt` content and the `dpkg` state.
3. **Local analysis:** sources, duplicates, `Signed-By`, keys, suites.
4. **Isolated `apt-get update`:** uses temporary lists and cache. This is the
   trick that allows diagnosis without polluting the system.
5. **Classification:** finds the entry responsible for each error.
6. **Repair:** applies minimal changes, with confirmation.
7. **Verification:** `apt-get update`, `apt-get check` and `dpkg --audit`.

### Why it runs `apt update` twice

The first run is read-only for the system: it downloads into a temporary
directory. The second is the real one, after the repairs. That way you can see
the "before" and "after" without the diagnosis altering your lists.

### What it does NOT do

- It does not install third-party packages.
- It does not run remote scripts.
- It does not automatically disable official Ubuntu repositories.
- It does not change your network, DNS or clock.
- It does not replace human review when the vendor has changed keys.

### Options worth understanding

| Option | When to use it |
| --- | --- |
| `--dry-run` | Always, the first time. |
| `--yes` | Unattended repair, after reviewing the dry run. |
| `--force` | Third-party repos that remain broken and you do not plan to use. |
| `--fix-suites` | PPAs that already publish your current codename. |
| `--fix-arch` | `amd64`-only repos with `i386` enabled. |
| `--add-ubuntu-sources` | Systems with no official sources. |
| `--offline` | No network, or to isolate network problems. |
| `--wait=60` | An automatic update is currently running. |

---

## 10. Safe lab

These exercises do not modify the system. They are meant for reading,
comparing and understanding.

### Exercise 1: source inventory

```bash
echo "== sources.list =="
cat /etc/apt/sources.list 2>/dev/null

echo "== .list =="
for f in /etc/apt/sources.list.d/*.list; do
  [[ -e "$f" ]] || continue
  echo "--- $f"
  cat "$f"
done

echo "== .sources =="
for f in /etc/apt/sources.list.d/*.sources; do
  [[ -e "$f" ]] || continue
  echo "--- $f"
  grep -E '^(Types|URIs|Suites|Components|Signed-By|Enabled):' "$f"
done
```

Questions: how many entries use `Signed-By`? Does any point at
`trusted.gpg.d`? Does any suite differ from your codename?

### Exercise 2: key map

```bash
ls -l /etc/apt/keyrings/ /etc/apt/trusted.gpg.d/ 2>/dev/null
for k in /etc/apt/keyrings/*; do
  [[ -f "$k" ]] || continue
  echo "--- $k"
  gpg --batch --show-keys --with-fingerprint "$k" 2>/dev/null | grep -E 'pub|uid|sub' | head -5
done
```

Questions: which keys are expired? Which repositories have no dedicated key?

### Exercise 3: simulation

```bash
sudo ./repara-apt.sh --dry-run --verbose > /tmp/dryrun.txt 2>&1
less /tmp/dryrun.txt
```

Look for:

- The "apt-get update diagnosis" section.
- The `✓ [SIMULATION]` lines.
- The final summary.

Question: what exactly would the script change if you ran it without
`--dry-run`?

### Exercise 4: read a real error

```bash
sudo apt-get update 2>&1 | tee /tmp/update.log
grep -nE 'NO_PUBKEY|EXPKEYSIG|BADSIG|404|Hash Sum mismatch|Release file expired|doesn.t support architecture' /tmp/update.log
```

For each match, identify:

1. Which step of the process (section 5) fails.
2. Which repo entry is responsible.
3. Which minimal repair applies.

### Exercise 5: isolate an entry

Pick a third-party repo and check only it:

```bash
REPO=/etc/apt/sources.list.d/example.list
sudo apt-get update \
  -o Dir::Etc::sourcelist="$REPO" \
  -o Dir::Etc::sourceparts=- \
  -o Dir::State::Lists=/tmp/lists-exercise \
  -o Dir::Cache=/tmp/cache-exercise
```

Observe whether the error appears with that repo alone. Clean up afterwards:

```bash
sudo rm -rf /tmp/lists-exercise /tmp/cache-exercise
```

### Exercise 6: restore a file

Simulate a mistake and recover from it:

```bash
sudo cp -a /etc/apt/sources.list.d/example.list /root/example.list.bak
# edit the file and break something on purpose (only in a lab copy)
sudo cp -a /root/example.list.bak /etc/apt/sources.list.d/example.list
sudo apt-get update
```

This exercise shows why the script backs things up before touching anything.

---

## 11. Best practices

1. **One key per repo, in `/etc/apt/keyrings`.** Avoid `trusted.gpg.d` for new
   repos.
2. **Verify the fingerprint** before installing a key. Convenience must not
   beat security.
3. **Do not use `apt-key`.** It is deprecated and mixes global keys.
4. **Do not disable TLS or `Check-Valid-Until`** as a permanent fix.
5. **Do not change a repo's codename blindly.** Check first that it publishes
   that suite.
6. **Back up `/etc/apt`** before large changes.
7. **One repo, one file.** It makes disabling and auditing easier.
8. **Document third-party repos** (where they came from and what they are for).
9. **Review holds** (`apt-mark showhold`) before upgrading.
10. **Read the `W:` lines.** A warning ignored for months usually turns into an
    `E:`.

### Useful maintenance commands

```bash
# Show held packages
apt-mark showhold

# Show foreign architectures
dpkg --print-foreign-architectures

# Show APT history
zless /var/log/apt/history.log

# Check dpkg state
dpkg --audit

# Check space in /var
df -h /var

# Check clock and time zone
timedatectl status
```

---

## 12. Glossary

| Term | Definition |
| --- | --- |
| **APT** | Advanced Package Tool. Debian/Ubuntu's high-level package manager. |
| **dpkg** | The low-level manager that installs `.deb` files. |
| **Repository** | A server that publishes indexes and packages. |
| **Suite** | A repository version (`resolute`, `stable`, `bookworm`…). |
| **Codename** | A release's code name in Ubuntu (`noble`, `jammy`…). |
| **Component** | A repository subset (`main`, `universe`…). |
| **Index** | The package catalogue downloaded by `apt update`. |
| **Release / InRelease** | Signed metadata for a suite. |
| **Keyring** | A file containing one or more public keys. |
| **Fingerprint** | A key's unique 40-hex identifier. |
| **Key ID** | The last 8/16 hex characters of the fingerprint. |
| **`Signed-By`** | The field that says which key verifies a repo. |
| **`NO_PUBKEY`** | The public key that signed the index is missing. |
| **`EXPKEYSIG`** | The signature is valid but the key has expired. |
| **`BADSIG`** | The signature does not match the installed key. |
| **`Hash Sum mismatch`** | The index does not match the expected hash. |
| **PPA** | A Personal Package Archive on Launchpad. |
| **Pin / preference** | A rule that prioritises versions from a repo. |
| **Hold** | A package blocked from upgrading. |

---

## 13. References

- `man apt-get`, `man sources.list`, `man apt.conf`, `man dpkg`
- `man gpg`, `man gpg-agent`
- Ubuntu Server Guide: *Package Management*
- Debian Administrator's Handbook: *APT* and *Package Management*
- Launchpad documentation on PPAs
- Debian Wiki: *SecureApt* and *DebianRepository/Format*
- `repara-apt.sh --help` and the [README](../README.en.md)

---

## Closing

Most APT failures come down to one question: **which layer is the problem in?**
If it is the source, fix the URL or suite. If it is the key, get the correct key
and reference it with `Signed-By`. If it is the index, clean it. If it is
`dpkg`, finish the transaction. And if it is the network, do not touch APT.

`repara-apt's 4000` automates that reasoning, but it does not replace it. Use
`--dry-run`, read what it proposes and understand the "why" before accepting
the "how".

May `apt` say "All packages are up to date" again!
