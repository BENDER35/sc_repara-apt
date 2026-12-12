# Mirror Status
- GitHub: https://github.com/BENDER35/sc_rep_apt
- GitLab: https://gitlab.com/BENDER_5000/sc_rep_apt

This project is mirrored between GitHub and GitLab for backup and accessibility.


**Detector y reparador de errores comunes de APT y repositorios de Ubuntu.**
*APT and Ubuntu repository error detector and repairer.*

![Versión](https://img.shields.io/badge/versi%C3%B3n-1.0.0-blue)
![Licencia](https://img.shields.io/badge/licencia-MIT-green)
![Plataforma](https://img.shields.io/badge/plataforma-Ubuntu-E95420)

---

## Español

`repara-apt.sh` diagnostica y repara los fallos habituales de APT: claves GPG
ausentes o caducadas (`NO_PUBKEY`, `EXPKEYSIG`, `BADSIG`, `KEYEXPIRED`),
repositorios con codename obsoleto, listas corruptas, fuentes duplicadas,
dependencias rotas y transacciones de `dpkg` interrumpidas. Trabaja sobre
`/etc/apt`, crea una copia de seguridad antes de cambiar nada y nunca desactiva
los repositorios oficiales de Ubuntu sin avisar.

```bash
git clone https://github.com/BENDER35/sc_repara-apt.git
cd sc_repara-apt
chmod +x repara-apt.sh

sudo ./repara-apt.sh --dry-run   # solo diagnóstico
sudo ./repara-apt.sh             # repara preguntando
sudo ./repara-apt.sh --yes       # repara sin preguntar
```

- **[Leer el README completo en español](README.es.md)**
- **[Guía didáctica: entiende APT y GPG desde cero](docs/guia-didactica.es.md)**

## English

`repara-apt.sh` diagnoses and repairs common APT failures: missing or expired
GPG keys (`NO_PUBKEY`, `EXPKEYSIG`, `BADSIG`, `KEYEXPIRED`), repositories with
an outdated codename, corrupted lists, duplicate sources, broken dependencies
and interrupted `dpkg` transactions. It works on `/etc/apt`, creates a backup
before changing anything and never silently disables official Ubuntu
repositories.

```bash
git clone https://github.com/BENDER35/sc_repara-apt.git
cd sc_repara-apt
chmod +x repara-apt.sh

sudo ./repara-apt.sh --dry-run   # diagnosis only
sudo ./repara-apt.sh             # repair, asking first
sudo ./repara-apt.sh --yes       # repair without prompts
```

- **[Read the full English README](README.en.md)**
- **[Didactic guide: understand APT and GPG from scratch](docs/didactic-guide.en.md)**

---

## Documentación / Documentation

| Español | English |
| --- | --- |
| [README completo](README.es.md) | [Full README](README.en.md) |
| [Guía didáctica](docs/guia-didactica.es.md) | [Didactic guide](docs/didactic-guide.en.md) |
| [Cambios](CHANGELOG.md) | [Changelog](CHANGELOG.md) |
| [Notas de la versión](RELEASE_NOTES.md) | [Release notes](RELEASE_NOTES.md) |

## Seguridad / Safety

- Copia de seguridad en `/var/backups/repara-apt/<fecha-hora>/`.
- Repositorios desactivados en `/etc/apt/sources.list.d/repara-apt-disabled/`.
- Registro en `/var/log/repara-apt.log` (root) o `~/.cache/repara-apt.log`.
- Códigos de salida: `0` correcto, `1` incidencias restantes, `2` error de uso,
  `3` permisos/copia de seguridad, `130` interrumpido.

## Licencia / License

MIT © 2026 BENDER35 / grandrodri3. Consulta [LICENSE](LICENSE).

## Uso en Windows

- **WSL2 (recomendado):** `wsl --install`, después abre Ubuntu y ejecuta los scripts `.sh` como en Linux.
- **PowerShell nativo:** los scripts de espejo tienen versión `.ps1` en `scripts/`:

```powershell
$env:GITLAB_TOKEN = "tu-token-de-gitlab"
.\scripts\mirror-to-gitlab.ps1
$env:GH_TOKEN = "tu-token-de-github"
.\scripts\mirror-to-github.ps1
```

- Si el script principal solo existe en Bash, ejecútalo desde WSL o Git Bash.


## Uso en Android

- **Termux (recomendado):** instala Termux desde F-Droid y ejecuta `pkg update && pkg install git openssh`; después clona el repositorio con `git clone <url>`.
- **Scripts de espejo para Termux:** están en `scripts/` con el sufijo `.termux.sh`:

```bash
export GITLAB_TOKEN="tu-token-de-gitlab"
./scripts/mirror-to-gitlab.termux.sh
export GH_TOKEN="tu-token-de-github"
./scripts/mirror-to-github.termux.sh
```

- Los scripts `.sh` originales también funcionan en Termux. Si alguna herramienta requiere escritorio, usa `proot-distro install ubuntu`.


## Versión Windows (.NET)

El espejo también está implementado en C#/.NET 10 en `dotnet/MirrorNet`:

```powershell
cd dotnet\MirrorNet
dotnet publish -c Release -r win-x64 --self-contained false
$env:GITLAB_TOKEN = "tu-token-de-gitlab"
.\bin\Release\net10.0\win-x64\publish\MirrorNet.exe --to=gitlab
$env:GH_TOKEN = "tu-token-de-github"
.\bin\Release\net10.0\win-x64\publish\MirrorNet.exe --to=github
```

Los repositorios de destino ya vienen configurados en `mirror.json`; también puedes indicarlos con `--repo=owner/name.git`.

<!-- PLATAFORMAS:INICIO -->
## Plataformas: Windows · Android (APK) · Termux y espejo GitHub <-> GitLab

| Plataforma | Versión en este repo | Uso |
|---|---|---|
| Linux | Programa principal del repo (`repara-apt.sh`) | Ejecuta el programa como indica el README principal |
| Windows | `windows/sc-repara-apt.cmd` / `windows/sc-repara-apt.ps1` | `powershell -ExecutionPolicy Bypass -File windows\sc-repara-apt.ps1 --list` · `windows\sc-repara-apt.cmd` |
| Android (APK) | `android/sc-repara-apt.apk` (WebView + puente a Termux) | Instala el APK y pulsa «Ejecutar en Termux» (requiere Termux de F-Droid) |
| Termux | `termux/sc-repara-apt.sh` | `bash termux/sc-repara-apt.sh --install` · `bash termux/sc-repara-apt.sh --list` · `bash termux/sc-repara-apt.sh --run 1` |

- **Espejo bidireccional automático:** GitHub: https://github.com/BENDER35/sc_repara-apt · GitLab: https://gitlab.com/BENDER_5000/sc_repara-apt
- GitLab → GitHub: *push mirror* nativo de GitLab (Settings → Repository → Mirroring) + respaldo `mirror-pull-gitlab.yml`.
- GitHub → GitLab: workflow `mirror-to-gitlab.yml` + `scripts/mirror.sh --to gitlab` (sin `--force`; si diverge, avisa).
- Verificar sin escribir: `bash scripts/mirror.sh --to gitlab --verify` y `bash scripts/mirror.sh --to github --verify`.
- Detalle completo y comandos de compilación: [`PLATAFORMAS.md`](PLATAFORMAS.md).
<!-- PLATAFORMAS:FIN -->
