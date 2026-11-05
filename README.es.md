# repara apt's 4000

[English](README.en.md) · [Español](README.es.md) · [Guía didáctica](docs/guia-didactica.es.md)

**Detector y reparador de errores comunes de APT y repositorios de Ubuntu.**

`repara-apt.sh` es un script de Bash que diagnostica por qué `apt-get update` o
`apt install` fallan y aplica reparaciones seguras y reversibles. Está pensado
para esos momentos en los que Ubuntu deja de actualizar por una clave GPG
ausente, un repositorio de terceros que cambió de codename, listas corruptas o
una transacción de `dpkg` interrumpida.

> **Aviso:** el script modifica `/etc/apt`, el estado de `dpkg` y, si se lo
> pides, desactiva repositorios. Antes de tocar nada crea una copia de
> seguridad en `/var/backups/repara-apt/`. Léelo, ejecútalo primero con
> `--dry-run` y revisa lo que propone.

---

## Índice

- [Características](#características)
- [Requisitos](#requisitos)
- [Instalación](#instalación)
- [Uso rápido](#uso-rápido)
- [Opciones](#opciones)
- [Ejemplos](#ejemplos)
- [Cómo funciona](#cómo-funciona)
- [Errores que repara](#errores-que-repara)
- [Claves GPG, keyrings y Signed-By](#claves-gpg-keyrings-y-signed-by)
- [Seguridad, copias y deshacer cambios](#seguridad-copias-y-deshacer-cambios)
- [Códigos de salida](#códigos-de-salida)
- [Registro y diagnóstico](#registro-y-diagnóstico)
- [Preguntas frecuentes](#preguntas-frecuentes)
- [Documentación](#documentación)
- [Contribuir](#contribuir)
- [Licencia](#licencia)

---

## Características

- **Diagnóstico sin efectos secundarios** con `--dry-run`: ejecuta un
  `apt-get update` aislado con listas y caché temporales, sin tocar las del
  sistema.
- **Bloqueos y transacciones**: detecta procesos de APT/dpkg en ejecución,
  bloqueos obsoletos, `dpkg --configure -a` pendiente y paquetes a medio
  configurar.
- **Dependencias rotas**: usa `apt-get check`, `dpkg --audit` y
  `apt-get --fix-broken install` cuando hace falta.
- **Listas y caché**: limpia índices corruptos, `Hash Sum mismatch`,
  `Unable to parse package file` y restos de descargas parciales.
- **Fuentes mal formadas**: corrige CRLF, BOM UTF-8, falta de salto de línea
  final, permisos incorrectos y líneas inválidas.
- **Duplicados**: detecta la misma entrada repetida en varios archivos y
  comenta o desactiva solo la copia sobrante (nunca la última activa).
- **Suites obsoletas**: encuentra repositorios con un codename antiguo
  (`questing`, `noble`, …) que ya publican la suite actual y propone migrarlos.
- **Claves GPG**: repara `NO_PUBKEY`, `EXPKEYSIG`, `BADSIG` y `KEYEXPIRED`
  descargando la clave del proveedor, de Launchpad o de
  `keyserver.ubuntu.com`.
- **Keyrings modernos**: instala claves en `/etc/apt/keyrings` y añade
  `Signed-By` por repositorio; fusiona claves ausentes en keyrings existentes
  en vez de reemplazarlos.
- **Rutas `Signed-By` rotas**: detecta rutas inexistentes, archivos no
  legibles y claves inline caducadas.
- **Entorno**: comprueba reloj, DNS, conectividad, certificados TLS, proxy,
  espacio en disco y arquitecturas externas (`i386`).
- **Sin dependencias pesadas**: solo Bash, APT y las utilidades habituales de
  Ubuntu; `curl` y `gpg` son opcionales pero recomendables.
- **Registro completo** de todo lo detectado y aplicado.

## Requisitos

- Ubuntu (o derivado con APT). Probado en Ubuntu 26.04 «resolute» con APT 3.2.
- Bash 4.3 o superior.
- `sudo` o acceso directo como root para reparar. `--dry-run` funciona sin
  root, aunque algunas comprobaciones se omiten.
- Recomendado: `curl`, `gpg`, `ca-certificates`.
- Opcional: `shellcheck` para desarrollo.

## Instalación

No hay instalación obligatoria: es un único archivo.

```bash
git clone https://github.com/BENDER35/sc_repara-apt.git
cd sc_repara-apt
chmod +x repara-apt.sh
```

También puedes descargar el ZIP de la release y descomprimirlo.

Si quieres tenerlo a mano en el sistema:

```bash
sudo install -m 755 repara-apt.sh /usr/local/sbin/repara-apt
sudo repara-apt --dry-run
```

## Uso rápido

```bash
# 1. Diagnóstico: no modifica nada
sudo ./repara-apt.sh --dry-run

# 2. Reparación interactiva (pregunta antes de cada cambio arriesgado)
sudo ./repara-apt.sh

# 3. Reparación desatendida, aceptando las preguntas
sudo ./repara-apt.sh --yes

# 4. Migrar también repos de terceros a la suite actual
sudo ./repara-apt.sh --yes --fix-suites

# 5. Crear fuentes oficiales si no existe ninguna
sudo ./repara-apt.sh --yes --add-ubuntu-sources
```

El script muestra cada incidencia, propone una reparación y, al final, vuelve a
ejecutar `apt-get update` para verificar que no quedan errores críticos.

## Opciones

| Opción | Descripción |
| --- | --- |
| `-n`, `--dry-run`, `--check` | Solo diagnostica; no modifica el sistema. |
| `-y`, `--yes` | Responde «sí» a todas las preguntas (no interactivo). |
| `-f`, `--force` | Fuerza reparaciones arriesgadas y permite desactivar repositorios que sigan rotos. |
| `--fix-suites` | Migra repositorios de terceros a la suite/codename actual si el repo la publica. |
| `--fix-arch` | Añade `arch=amd64` a repositorios que no soportan `i386`. |
| `--add-ubuntu-sources` | Crea `/etc/apt/sources.list.d/ubuntu.sources` si no hay fuentes oficiales. |
| `--wait[=SEGUNDOS]` | Espera a que terminen `apt`/`dpkg` (120 s por defecto). |
| `--offline` | No hace comprobaciones HTTP ni descarga claves. |
| `--no-backup` | No crea copia de seguridad (no recomendado). |
| `-v`, `--verbose` | Muestra más detalle y la salida completa de APT. |
| `-q`, `--quiet` | Reduce la salida al mínimo. |
| `-h`, `--help` | Muestra la ayuda. |
| `-V`, `--version` | Muestra la versión. |

`--dry-run` y `--yes` pueden combinarse: el primero tiene prioridad y nunca se
modifica nada. `--offline` es útil si sospechas que el problema es la red.

## Ejemplos

**Solo quiero saber qué está roto**

```bash
sudo ./repara-apt.sh --dry-run --verbose
```

**Mi `apt update` falla por una clave GPG**

```bash
sudo ./repara-apt.sh --dry-run
# Revisa las líneas «Clave GPG ... requerida por ...»
sudo ./repara-apt.sh
```

**Un PPA antiguo apunta a `questing` y ya estoy en `resolute`**

```bash
sudo ./repara-apt.sh --dry-run --fix-suites
sudo ./repara-apt.sh --fix-suites
```

**Sospecho que el problema es DNS o el reloj**

```bash
sudo ./repara-apt.sh --dry-run --offline
timedatectl status
getent hosts archive.ubuntu.com
```

**Quiero desactivar un repo roto sin que me pregunte**

```bash
sudo ./repara-apt.sh --yes --force
```

> `--force` no desactiva repositorios oficiales de Ubuntu. Para esos solo
> avisa y deja que revises la URL.

## Cómo funciona

1. **Inicialización**: crea un directorio temporal privado, abre el registro,
   detecta el sistema y comprueba si hay otro APT/dpkg trabajando.
2. **Copia de seguridad**: guarda fuentes, keyrings, preferencias,
   `apt.conf.d` y el estado de `dpkg` en
   `/var/backups/repara-apt/<fecha-hora>/`.
3. **Diagnóstico local**: valida archivos de fuentes, duplicados, rutas
   `Signed-By`, claves, suites, dependencias, permisos, espacio, reloj, DNS y
   TLS.
4. **Diagnóstico real de APT**: ejecuta `apt-get update` con
   `Dir::State::Lists` y `Dir::Cache` temporales. Así ve los mismos errores que
   verías tú, pero sin ensuciar las listas del sistema.
5. **Análisis**: clasifica los errores (`NO_PUBKEY`, `404`, `Hash Sum
   mismatch`, `Release expired`, arquitectura no soportada, etc.) y busca la
   entrada de repositorio responsable.
6. **Reparación**: aplica solo lo que corresponde, pidiendo confirmación
   cuando el cambio es arriesgado o afecta a un tercero.
7. **Verificación final**: vuelve a ejecutar `apt-get update`, `apt-get check`
   y `dpkg --audit`, y resume incidencias, reparaciones y advertencias.

## Errores que repara

| Síntoma | Causa habitual | Acción del script |
| --- | --- | --- |
| `NO_PUBKEY` | Falta la clave pública del repo | Descarga la clave y la instala con `Signed-By` |
| `EXPKEYSIG` / `KEYEXPIRED` | Clave caducada | Refresca la clave; avisa si el proveedor no la renovó |
| `BADSIG` | Clave incorrecta o corrupta | Reemplaza el keyring afectado |
| `404 Not Found` | URL o suite inexistente | Prueba la suite actual; con `--force` puede desactivar |
| `does not have a Release file` | Repo mal configurado | Intenta migrar la suite o desactiva con confirmación |
| `Release file expired` | Reloj mal o repo abandonado | Comprueba el reloj y avisa |
| `Hash Sum mismatch` | Índices corruptos o proxy | Limpia listas y caché |
| `Unable to parse package file` | Archivo de listas dañado | Limpia índices corruptos |
| `doesn't support architecture 'i386'` | Repo solo amd64 con i386 activo | Añade `arch=amd64` con `--fix-arch` |
| `Conflicting values set for option Signed-By` | Fuente duplicada | Detecta y comenta el duplicado |
| `dpkg was interrupted` | Transacción interrumpida | Ejecuta `dpkg --configure -a` |
| `unmet dependencies` | Dependencias rotas | Ofrece `apt-get --fix-broken install` |
| `Certificate verification failed` | CA desactualizada | Reinstala `ca-certificates` |
| `Temporary failure resolving` | DNS/red | Lo señala; no inventa una reparación |
| Bloqueo de APT | Otro proceso o lock huérfano | Espera o limpia el lock con `--force` |

## Claves GPG, keyrings y Signed-By

APT verifica que los índices de un repositorio estén firmados. Para ello usa
las claves públicas que le indiques. Hay dos formas principales:

- **Keyring global**: cualquier archivo en `/etc/apt/trusted.gpg.d/`. Es
  cómodo, pero una clave sirve para *todos* los repositorios.
- **`Signed-By` por repositorio**: la forma recomendada. Cada entrada apunta a
  su propia clave, normalmente en `/etc/apt/keyrings/`.

El script prefiere la segunda. Si un repo ya usa un keyring propio, **fusiona**
la clave que falta en ese keyring en lugar de sustituirlo, para no romper
firmas que ya funcionaban. Si la clave está inline en un `.sources`, la trata
como tal y avisa si está caducada.

Flujo típico para `NO_PUBKEY`:

```bash
# 1. Ver qué repo y qué clave faltan
sudo ./repara-apt.sh --dry-run | grep -i 'clave\|NO_PUBKEY'

# 2. Reparar
sudo ./repara-apt.sh

# 3. Comprobar
sudo apt-get update
```

## Seguridad, copias y deshacer cambios

- La copia se guarda en `/var/backups/repara-apt/<AAAAMMDD-HHMMSS>/` e incluye
  `MANIFEST.txt` con fecha, sistema y origen.
- Los repositorios desactivados se mueven a
  `/etc/apt/sources.list.d/repara-apt-disabled/` con la fecha en el nombre.
  Las líneas comentadas llevan una marca `# repara-apt:`.
- Nada se desactiva sin confirmación. `--yes` acepta las preguntas, pero los
  repositorios oficiales de Ubuntu siguen protegidos.
- El script no instala paquetes de terceros ni ejecuta scripts remotos: solo
  descarga claves públicas y valida que sean claves GPG antes de instalarlas.
- Para restaurar una copia:

```bash
ls /var/backups/repara-apt/
sudo cp -a /var/backups/repara-apt/20261105-190000/sources.list.d/. /etc/apt/sources.list.d/
sudo cp -a /var/backups/repara-apt/20261105-190000/trusted.gpg.d/. /etc/apt/trusted.gpg.d/
sudo apt-get update
```

Si desactivaste un repo y quieres recuperarlo, mueve el archivo de vuelta desde
`repara-apt-disabled/` o descomenta la línea marcada.

## Códigos de salida

| Código | Significado |
| --- | --- |
| `0` | Sin incidencias o todas reparadas. |
| `1` | Quedaron incidencias sin resolver (revisa el registro). |
| `2` | Error de uso (opción desconocida, valor inválido). |
| `3` | Sin permisos, fallo de copia de seguridad o abortado por seguridad. |
| `130` | Interrumpido con Ctrl+C. |

## Registro y diagnóstico

- Como root: `/var/log/repara-apt.log`.
- Como usuario normal (solo `--dry-run`): `~/.cache/repara-apt.log`.
- Puedes cambiar la ruta con la variable `REPARA_APT_LOG`:

```bash
sudo REPARA_APT_LOG=/tmp/repara.log ./repara-apt.sh --dry-run
```

Si algo sigue fallando, adjunta al informe:

```bash
sudo ./repara-apt.sh --dry-run --verbose > /tmp/repara-apt-diag.txt 2>&1
cat /etc/os-release
apt-get --version | head -1
```

## Preguntas frecuentes

**¿Es seguro ejecutarlo en un servidor de producción?**
Sí, si empiezas con `--dry-run` y revisas la propuesta. Aun así, haz una
instantánea o copia del sistema antes de un cambio masivo de repositorios.

**¿Va a desactivar mis PPAs?**
Solo si están rotos, si aceptas la pregunta y, en el caso de `--force`, si no
hay otra reparación posible. Los repos oficiales de Ubuntu nunca se desactivan
automáticamente.

**¿Necesito internet?**
Para reparar claves y comprobar suites, sí. Con `--offline` el script se limita
a comprobaciones locales.

**¿Funciona en Debian?**
El script está orientado a Ubuntu. En Debian puede funcionar parcialmente,
pero los codenames y las fuentes oficiales son distintos.

**¿Por qué se ejecuta `apt-get update` dos veces?**
La primera vez es un diagnóstico aislado para no tocar tus listas. La segunda
es la verificación real tras las reparaciones.

**¿Puedo ejecutarlo sin `curl` o sin `gpg`?**
Sí, pero no podrá descargar ni validar claves, ni comprobar suites por HTTP.
Se recomienda instalarlos.

## Documentación

- [Guía didáctica en español](docs/guia-didactica.es.md): explica APT, GPG y
  los errores desde cero, con ejercicios seguros.
- [Didactic guide in English](docs/didactic-guide.en.md)
- [English README](README.en.md)
- [Changelog](CHANGELOG.md)
- [Notas de la versión](RELEASE_NOTES.md)

## Contribuir

1. Abre un issue con el síntoma, la salida de `--dry-run --verbose` y tu
   versión de Ubuntu.
2. Para cambios de código, ejecuta:

```bash
bash -n repara-apt.sh
shellcheck -S warning repara-apt.sh
```

3. Mantén el estilo del script: funciones pequeñas, mensajes claros y ninguna
   reparación destructiva sin confirmación.

Repositorios:

- GitHub: <https://github.com/BENDER35/sc_repara-apt>
- GitLab (copia de seguridad): <https://gitlab.com/grandrodri3/sc_repara-apt>

## Licencia

MIT. Consulta [LICENSE](LICENSE).

Hecho con cariño para que `apt` vuelva a decir «Todo está actualizado» y no
«W: Algo ha fallado».
