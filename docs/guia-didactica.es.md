# Guía didáctica de APT, GPG y `repara apt's 4000`

Esta guía explica **por qué** falla APT en Ubuntu, **qué significan** los
mensajes de error más comunes y **cómo** repararlos con criterio. No hace falta
ser administrador de sistemas: empezamos desde cero y vamos subiendo. Al final
encontrarás ejercicios seguros para practicar sin romper tu instalación.

> Esta guía acompaña al script [`repara-apt.sh`](../repara-apt.sh). Puedes leerla
> sola, pero los ejemplos usan sus opciones.

---

## Índice

1. [Para quién es esta guía](#1-para-quién-es-esta-guía)
2. [APT en cinco minutos](#2-apt-en-cinco-minutos)
3. [Dónde vive todo](#3-dónde-vive-todo)
4. [Los dos formatos de fuentes](#4-los-dos-formatos-de-fuentes)
5. [Qué ocurre realmente en `apt update`](#5-qué-ocurre-realmente-en-apt-update)
6. [Firmas GPG: el corazón del sistema](#6-firmas-gpg-el-corazón-del-sistema)
7. [Los errores, uno por uno](#7-los-errores-uno-por-uno)
8. [Diagnóstico manual paso a paso](#8-diagnóstico-manual-paso-a-paso)
9. [Cómo trabaja `repara-apt.sh`](#9-cómo-trabaja-repara-aptsh)
10. [Laboratorio seguro](#10-laboratorio-seguro)
11. [Buenas prácticas](#11-buenas-prácticas)
12. [Glosario](#12-glosario)
13. [Referencias](#13-referencias)

---

## 1. Para quién es esta guía

Para ti si:

- `sudo apt update` termina con líneas `W:` o `E:` y no sabes qué hacer.
- Instalaste un programa desde su web y añadió un repositorio que ahora falla.
- Actualizaste Ubuntu y un PPA se quedó con el codename anterior.
- Quieres entender qué hace un script antes de ejecutarlo como root.
- Preparas una certificación o quieres ordenar conceptos de administración de
  paquetes en Debian/Ubuntu.

No necesitas saber Bash para leer las primeras secciones. Para el laboratorio
sí conviene manejarse con la terminal.

---

## 2. APT en cinco minutos

### 2.1. Tres piezas distintas

En Ubuntu se habla de «APT» para todo, pero hay tres capas:

| Capa | Herramienta | Qué hace |
| --- | --- | --- |
| Gestor de paquetes de bajo nivel | `dpkg` | Instala, configura y desinstala archivos `.deb`. No resuelve dependencias ni descarga nada. |
| Gestor de alto nivel | `apt`, `apt-get` | Lee repositorios, resuelve dependencias, descarga paquetes y llama a `dpkg`. |
| Índices | `apt update` | Descarga las listas de paquetes disponibles y comprueba sus firmas. |

Cuando ejecutas `apt install htop`:

1. APT mira los índices locales (`/var/lib/apt/lists/`) para saber qué
   versiones existen.
2. Resuelve las dependencias con lo que hay en esos índices.
3. Descarga los `.deb` desde las URL de los repositorios.
4. Llama a `dpkg` para instalarlos y configurarlos.

Por eso, si los índices están viejos o corruptos, APT puede decir que un
paquete «no existe» aunque exista. Y si una firma no cuadra, APT se niega a
usar el índice: es una medida de seguridad, no un capricho.

### 2.2. Repositorio, suite, componente

Una entrada de repositorio responde a tres preguntas:

- **¿Dónde?** La URL base, por ejemplo `http://archive.ubuntu.com/ubuntu`.
- **¿Qué versión?** La *suite* o *codename*: `resolute`, `resolute-updates`,
  `noble`, `jammy`…
- **¿Qué parte?** Los *componentes*: `main`, `restricted`, `universe`,
  `multiverse`.

Un repositorio de terceros suele tener su propia suite (`stable`, `all`, el
codename de Ubuntu, etc.). No todos usan el codename de Ubuntu, y eso es
importante: migrar a ciegas puede romper el repo.

### 2.3. `update` no es `upgrade`

- `apt update` descarga **índices** (el catálogo). No instala nada.
- `apt upgrade` instala **versiones nuevas** de lo que ya tienes.
- `apt full-upgrade` además puede quitar o añadir paquetes para resolver
  dependencias.

Muchos errores de repositorio aparecen en `update`, antes de cualquier
instalación.

---

## 3. Dónde vive todo

Estas rutas son las que debes conocer:

```
/etc/apt/
├── sources.list                 # formato clásico (una línea por repo)
├── sources.list.d/              # un archivo por repo
│   ├── ubuntu.sources           # formato deb822 (moderno)
│   ├── docker.list              # formato clásico
│   └── repara-apt-disabled/     # repos desactivados por el script
├── keyrings/                    # claves por repositorio (recomendado)
├── trusted.gpg                  # keyring global antiguo (evítalo)
├── trusted.gpg.d/               # claves globales (heredado)
├── preferences.d/               # pins de versiones
└── apt.conf.d/                  # configuración y hooks

/var/lib/apt/lists/              # índices descargados
/var/cache/apt/archives/         # paquetes .deb descargados
/var/lib/dpkg/status             # estado de los paquetes instalados
/var/log/apt/                    # historial de APT
/var/log/dpkg.log                # historial de dpkg
```

Regla mental:

- **Fuentes** = de dónde descargar.
- **Keyrings** = con qué claves verificar.
- **Listas** = catálogo ya descargado y firmado.
- **Caché** = paquetes `.deb` ya descargados.
- **Estado de dpkg** = qué está instalado y configurado.

Si algo falla, identifica primero en cuál de esas cinco capas está el problema.

---

## 4. Los dos formatos de fuentes

### 4.1. Formato clásico (`.list` y `sources.list`)

Una línea por repositorio:

```text
deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu resolute stable
```

Anatomía:

```
deb  [opciones]  URL                          suite    componentes...
│    │           │                            │        └─ main, stable...
│    │           │                            └─ resolute, noble, stable...
│    │           └─ base del repositorio
│    └─ arch=, signed-by=, lang=, target=...
└─ deb (binarios) o deb-src (código fuente)
```

Las líneas que empiezan por `#` son comentarios. Un archivo con CRLF (saltos
de línea de Windows) o con BOM puede hacer que APT ignore líneas sin avisar
claramente.

### 4.2. Formato deb822 (`.sources`)

Es el formato moderno y el que usa Ubuntu por defecto desde 24.04. Cada
«stanza» es un bloque de campos:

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

Campos importantes:

| Campo | Significado |
| --- | --- |
| `Types` | `deb`, `deb-src` |
| `URIs` | Una o varias URL base |
| `Suites` | Una o varias suites/codenames |
| `Components` | Componentes separados por espacios |
| `Architectures` | Arquitecturas permitidas (`amd64`, `arm64`…) |
| `Signed-By` | Ruta a la clave, huella o bloque de clave inline |
| `Enabled` | `yes`/`no`; permite desactivar sin borrar |

Ventajas: admite varias suites y componentes sin repetir la URL, es más
legible y permite claves inline. Desventaja: un error de indentación o un
bloque mal cerrado puede romper todo el archivo.

### 4.3. ¿Cuál usa mi sistema?

```bash
ls -l /etc/apt/sources.list /etc/apt/sources.list.d/
grep -R "^deb\|^Types:" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null
```

En Ubuntu moderno es normal que `/etc/apt/sources.list` esté vacío y que todo
viva en `/etc/apt/sources.list.d/*.sources`. Un `sources.list` vacío **no es un
error** en ese caso.

---

## 5. Qué ocurre realmente en `apt update`

Simplificado:

1. APT lee todas las fuentes activas.
2. Para cada URL y suite construye una ruta:
   `URL/dists/SUITE/InRelease` o `URL/dists/SUITE/Release`.
3. Descarga `InRelease` (Release firmado) o `Release` + `Release.gpg`
   (firma separada).
4. Verifica la firma con las claves permitidas para esa entrada.
5. Comprueba que el archivo `Release` no esté caducado (`Valid-Until`).
6. Descarga los índices `Packages.xz`, `Sources.xz`, etc.
7. Verifica que sus hashes coincidan con los que declara `Release`.
8. Guarda todo en `/var/lib/apt/lists/`.

Cada paso puede fallar de una forma distinta:

| Paso | Error típico |
| --- | --- |
| 2 | `404 Not Found`, `does not have a Release file` |
| 4 | `NO_PUBKEY`, `BADSIG`, `EXPKEYSIG`, `is not signed` |
| 5 | `Release file expired` |
| 7 | `Hash Sum mismatch` |
| 8 | `Unable to parse package file`, permisos, disco lleno |

Entender esto te permite leer el error y saber dónde mirar. Un `404` no se
arregla añadiendo claves, y un `NO_PUBKEY` no se arregla cambiando la URL.

---

## 6. Firmas GPG: el corazón del sistema

### 6.1. Por qué se firma un repositorio

Un repositorio es una carpeta en un servidor. Si un atacante pudiera cambiar
los paquetes, podría ejecutar código como root en tu equipo. Para evitarlo, el
proveedor firma el archivo `Release` con su clave privada. Tu equipo solo
acepta el repositorio si puede verificar esa firma con la clave pública
correspondiente.

Por eso APT no dice «descargo y confío»: dice «descargo, verifico y, si no
puedo verificar, me niego».

### 6.2. Clave pública, huella y key ID

- **Clave pública**: el archivo que se instala en el sistema.
- **Huella (fingerprint)**: 40 caracteres hexadecimales que identifican la
  clave de forma única. Es lo que deberías comparar con la web oficial.
- **Key ID**: los últimos 8 o 16 caracteres de la huella. Es lo que suele
  aparecer en los errores (`NO_PUBKEY 5AC01A19A09FA9A6`).

```bash
# Ver claves de un keyring
gpg --show-keys --with-fingerprint /etc/apt/keyrings/docker.asc

# Ver la huella de una clave descargada
gpg --show-keys --with-fingerprint clave.asc
```

### 6.3. Dónde se guardan las claves

| Ruta | Uso | Recomendación |
| --- | --- | --- |
| `/usr/share/keyrings/` | Claves de paquetes del sistema (Ubuntu, etc.) | No tocar a mano |
| `/etc/apt/keyrings/` | Claves por repositorio | **Recomendado** |
| `/etc/apt/trusted.gpg.d/` | Keyrings globales heredados | Evitar para repos nuevos |
| `/etc/apt/trusted.gpg` | Keyring global antiguo | Evitar |

Una clave en `trusted.gpg.d` vale para **todos** los repositorios. Una clave en
`/etc/apt/keyrings` solo vale para el repo que la referencia con `Signed-By`.
Esa separación es la que evita que un repo comprometido pueda firmar índices de
otro.

### 6.4. `Signed-By` en la práctica

En formato deb822:

```text
Signed-By: /etc/apt/keyrings/ejemplo.gpg
```

También admite una huella:

```text
Signed-By: 9DC858229FC7DD38854AE2D88D81803C0EBFCD88
```

O una clave inline (bloque `-----BEGIN PGP PUBLIC KEY BLOCK-----`). La clave
inline es cómoda para un solo repo, pero hace el archivo enorme y difícil de
mantener.

En formato clásico:

```text
deb [signed-by=/etc/apt/keyrings/ejemplo.gpg] https://repo.ejemplo.com/ubuntu stable main
```

### 6.5. El flujo de una reparación de clave

Cuando ves `NO_PUBKEY`:

1. Identifica el repo y la clave:
   ```bash
   sudo apt-get update 2>&1 | grep -B2 -A2 NO_PUBKEY
   ```
2. Busca la clave en la web oficial del proveedor. No la descargues de un foro.
3. Verifica la huella con la que publica el proveedor.
4. Instálala en `/etc/apt/keyrings/` con permisos `644`.
5. Añade `Signed-By` a la entrada del repo (o usa la clave inline si el
   proveedor lo indica).
6. Ejecuta `sudo apt-get update`.

El script automatiza los pasos 1, 2, 4 y 5 para proveedores conocidos y para
PPAs de Launchpad. Aun así, la verificación de la huella es responsabilidad
humana: si el proveedor cambió de clave, comprueba que la nueva es legítima.

---

## 7. Los errores, uno por uno

### 7.1. `NO_PUBKEY`

```text
W: GPG error: https://releases.warp.dev/linux/deb stable Release:
   The following signatures couldn't be verified because the public key
   is not available: NO_PUBKEY 5AC01A19A09FA9A6
E: The repository '...' is not signed.
```

**Qué significa:** APT tiene el índice, pero no la clave pública que lo firmó.

**Causas:** repo nuevo sin clave instalada, clave eliminada, clave rotada por
el proveedor, o clave instalada en un keyring que no corresponde a esa entrada.

**Solución:** descargar e instalar la clave correcta y apuntar `Signed-By` a
ella. Si ya había un keyring, fusionar la clave nueva en él.

**Cuidado:** no vale cualquier clave con ese ID. Comprueba la huella y el
origen.

### 7.2. `EXPKEYSIG` y `KEYEXPIRED`

```text
W: GPG error: ... The following signatures were invalid:
   EXPKEYSIG 1234ABCD5678EF90 Nombre del proveedor
```

**Qué significa:** la clave existe, pero ha caducado. Las claves GPG tienen
fecha de validez. El proveedor debe renovarla o publicar una nueva.

**Solución:** refrescar la clave desde el servidor del proveedor o desde
`keyserver.ubuntu.com`. Si la clave sigue caducada, el problema es del
proveedor: no hay reparación local posible. Puedes desactivar el repo mientras
tanto.

**Matiz importante:** un keyring puede contener subclaves antiguas caducadas y
una subclave de firma vigente. No basta con mirar la primera fecha: hay que
comprobar si existe al menos una clave de firma válida.

### 7.3. `BADSIG`

```text
W: GPG error: ... The following signatures were invalid:
   BADSIG 1234ABCD5678EF90 Nombre
```

**Qué significa:** la firma no corresponde a la clave, o la clave instalada
está corrupta o es de otra versión.

**Solución:** reemplazar el keyring por la clave correcta del proveedor. A
diferencia de `NO_PUBKEY`, aquí sí conviene sustituir, no fusionar.

### 7.4. `404 Not Found` y `does not have a Release file`

```text
E: The repository 'https://ppa.launchpadcontent.net/usuario/ppa/ubuntu questing Release' does not have a Release file.
```

**Qué significa:** la URL o la suite no existen (o el repo se archivó).

**Causas:** el PPA no publica para tu versión de Ubuntu; cambió el codename; la
URL tiene una errata; el repo fue eliminado.

**Solución:** comprobar si el repo publica tu suite actual:
`URL/dists/CODENAME/Release`. Si existe, migrar la suite. Si no, desactivar el
repo o buscar la versión correcta. **No** cambies el codename a ciegas: si el
repo no lo publica, seguirá fallando.

### 7.5. `Release file expired`

**Qué significa:** el archivo `Release` del repo tiene una fecha `Valid-Until`
en el pasado.

**Causas:** el reloj del equipo está mal, el repo está abandonado o el mirror
está desincronizado.

**Solución:** comprobar el reloj (`timedatectl status`) y, si es correcto,
contactar con el proveedor o desactivar el repo. Forzar `Acquire::Check-Valid-Until=false`
es un parche peligroso: desactiva una protección de seguridad.

### 7.6. `Hash Sum mismatch`

**Qué significa:** el índice descargado no coincide con el hash que declara
`Release`.

**Causas:** proxy o CDN que sirve una versión vieja, descarga corrupta, mirror
en mal estado, o listas locales mezcladas.

**Solución:** limpiar `/var/lib/apt/lists/` y la caché parcial, y volver a
descargar. Si persiste, probar otra red o revisar el proxy.

### 7.7. `doesn't support architecture 'i386'`

**Qué significa:** tienes habilitada la arquitectura `i386` y un repo solo
publica `amd64`. APT intenta descargar `i386` y el repo responde que no.

**Solución:** añadir `arch=amd64` a esa entrada (opción `--fix-arch` del
script) o quitar `i386` del sistema si no lo necesitas:

```bash
dpkg --print-foreign-architectures
# Solo si no tienes paquetes i386 instalados:
sudo dpkg --remove-architecture i386
```

### 7.8. `Conflicting values set for option Signed-By`

**Qué significa:** la misma URL y suite aparecen en dos archivos con valores
`Signed-By` distintos.

**Solución:** localizar el duplicado, quedarse con una sola entrada y
comentar o desactivar la otra. El script lo detecta y comenta la copia
sobrante.

### 7.9. `dpkg was interrupted`

**Qué significa:** una instalación se cortó a medias (apagón, cierre de
terminal, falta de espacio).

**Solución:**

```bash
sudo dpkg --configure -a
sudo apt-get --fix-broken install
```

Si hay un error concreto de un paquete, revisa `/var/log/dpkg.log`.

### 7.10. Bloqueos de APT

```text
E: Could not get lock /var/lib/dpkg/lock-frontend. It is held by process 1234
```

**Qué significa:** otro proceso está usando APT/dpkg (actualización
automática, centro de software, otra terminal).

**Solución:** esperar a que termine. No borres el lock a la ligera. Un archivo
de lock sin proceso no bloquea realmente: el bloqueo es `flock`. Si de verdad
está huérfano, el script lo limpia solo con `--force`.

### 7.11. `Certificate verification failed`

**Qué significa:** el certificado TLS del servidor no se puede verificar.

**Causas:** CA desactualizada, reloj mal, proxy con interceptación TLS, o
certificado del servidor caducado.

**Solución:** revisar el reloj, reinstalar `ca-certificates` y, si hay proxy,
configurarlo correctamente. No desactives la verificación TLS como costumbre.

### 7.12. `Temporary failure resolving`

**Qué significa:** APT no puede resolver el nombre del servidor.

**Causas:** sin red, DNS mal configurado, VPN, `/etc/resolv.conf` roto,
firewall.

**Solución:** comprobar `getent hosts archive.ubuntu.com`, `resolvectl status`
o `cat /etc/resolv.conf`. El script lo detecta, pero no cambia tu red.

---

## 8. Diagnóstico manual paso a paso

Aunque uses el script, conviene saber hacerlo a mano. Esta secuencia sirve para
casi cualquier fallo:

### Paso 1: identifica el error exacto

```bash
sudo apt-get update 2>&1 | tee /tmp/apt-update.log
grep -E '^(W|E):' /tmp/apt-update.log
```

No trabajes de memoria: copia el mensaje literal.

### Paso 2: localiza la entrada afectada

```bash
grep -R "releases.warp.dev\|NO_PUBKEY" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null
```

### Paso 3: comprueba si el repo existe para tu suite

```bash
. /etc/os-release
echo "$VERSION_CODENAME"
curl -sSI "https://releases.warp.dev/linux/deb/dists/stable/InRelease" | head -5
curl -sSI "https://releases.warp.dev/linux/deb/dists/$VERSION_CODENAME/InRelease" | head -5
```

Un `200` indica que existe; un `404`, que no.

### Paso 4: revisa las claves

```bash
# ¿Qué claves hay?
ls -l /etc/apt/keyrings/ /etc/apt/trusted.gpg.d/

# ¿La clave del repo está ahí?
gpg --show-keys --with-fingerprint /etc/apt/keyrings/mi-repo.gpg

# ¿Está caducada?
gpg --with-colons --show-keys /etc/apt/keyrings/mi-repo.gpg | awk -F: '$1=="pub"||$1=="sub"{print $1,$5,$7,$12}'
```

### Paso 5: aísla el problema

```bash
# Solo comprobar el repo sospechoso, sin tocar el resto
sudo apt-get update \
  -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/mi-repo.list \
  -o Dir::Etc::sourceparts=- \
  -o Dir::State::Lists=/tmp/lists-test \
  -o Dir::Cache=/tmp/cache-test
```

Si ese comando funciona, el problema está en otra entrada. Si falla, ya tienes
el culpable.

### Paso 6: repara y verifica

Aplica el cambio mínimo, ejecuta `sudo apt-get update` y comprueba que no
quedan `E:`. Guarda una copia del archivo antes de editarlo:

```bash
sudo cp -a /etc/apt/sources.list.d/mi-repo.list /root/mi-repo.list.bak
```

---

## 9. Cómo trabaja `repara-apt.sh`

El script sigue este orden:

1. **Comprobaciones previas:** procesos de APT/dpkg, bloqueos, reloj, DNS,
   espacio en disco.
2. **Copia de seguridad:** todo `/etc/apt` relevante y el estado de `dpkg`.
3. **Análisis local:** fuentes, duplicados, `Signed-By`, claves, suites.
4. **`apt-get update` aislado:** usa listas y caché temporales. Este es el
   truco que permite diagnosticar sin ensuciar el sistema.
5. **Clasificación:** busca la entrada responsable de cada error.
6. **Reparación:** aplica cambios mínimos, con confirmación.
7. **Verificación:** `apt-get update`, `apt-get check` y `dpkg --audit`.

### Por qué ejecuta `apt update` dos veces

La primera ejecución es de solo lectura para el sistema: descarga en un
directorio temporal. La segunda es la real, después de reparar. Así puedes ver
el «antes» y el «después» sin que el diagnóstico altere tus listas.

### Qué NO hace

- No instala paquetes de terceros.
- No ejecuta scripts remotos.
- No desactiva repos oficiales de Ubuntu automáticamente.
- No cambia tu red, tu DNS ni tu reloj.
- No sustituye una revisión humana cuando el proveedor ha cambiado de clave.

### Opciones que conviene entender

| Opción | Cuándo usarla |
| --- | --- |
| `--dry-run` | Siempre, la primera vez. |
| `--yes` | Reparación desatendida, tras revisar el dry-run. |
| `--force` | Repos de terceros que siguen rotos y no piensas usar. |
| `--fix-suites` | PPAs que ya publican tu codename actual. |
| `--fix-arch` | Repos solo `amd64` con `i386` habilitado. |
| `--add-ubuntu-sources` | Sistemas sin fuentes oficiales. |
| `--offline` | Sin red o para aislar problemas de red. |
| `--wait=60` | Hay una actualización automática en curso. |

---

## 10. Laboratorio seguro

Estos ejercicios no modifican el sistema. Están pensados para leer, comparar y
entender.

### Ejercicio 1: inventario de fuentes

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

Preguntas: ¿cuántas entradas usan `Signed-By`? ¿Alguna apunta a
`trusted.gpg.d`? ¿Alguna suite no coincide con tu codename?

### Ejercicio 2: mapa de claves

```bash
ls -l /etc/apt/keyrings/ /etc/apt/trusted.gpg.d/ 2>/dev/null
for k in /etc/apt/keyrings/*; do
  [[ -f "$k" ]] || continue
  echo "--- $k"
  gpg --batch --show-keys --with-fingerprint "$k" 2>/dev/null | grep -E 'pub|uid|sub' | head -5
done
```

Preguntas: ¿qué claves están caducadas? ¿qué repositorios no tienen clave
propia?

### Ejercicio 3: simulación

```bash
sudo ./repara-apt.sh --dry-run --verbose > /tmp/dryrun.txt 2>&1
less /tmp/dryrun.txt
```

Busca:

- La sección «Diagnóstico de apt-get update».
- Las líneas `✓ [SIMULACIÓN]`.
- El resumen final.

Pregunta: ¿qué cambiaría exactamente el script si lo ejecutaras sin
`--dry-run`?

### Ejercicio 4: leer un error de verdad

```bash
sudo apt-get update 2>&1 | tee /tmp/update.log
grep -nE 'NO_PUBKEY|EXPKEYSIG|BADSIG|404|Hash Sum mismatch|Release file expired|doesn.t support architecture' /tmp/update.log
```

Para cada coincidencia, identifica:

1. ¿En qué paso del proceso (sección 5) falla?
2. ¿Qué entrada de repo es la responsable?
3. ¿Qué reparación mínima aplica?

### Ejercicio 5: aislamiento de una entrada

Elige un repo de terceros y compruébalo solo a él:

```bash
REPO=/etc/apt/sources.list.d/ejemplo.list
sudo apt-get update \
  -o Dir::Etc::sourcelist="$REPO" \
  -o Dir::Etc::sourceparts=- \
  -o Dir::State::Lists=/tmp/lists-ejercicio \
  -o Dir::Cache=/tmp/cache-ejercicio
```

Observa si el error aparece solo con ese repo. Limpia después:

```bash
sudo rm -rf /tmp/lists-ejercicio /tmp/cache-ejercicio
```

### Ejercicio 6: restaurar un archivo

Simula un error y recupéralo:

```bash
sudo cp -a /etc/apt/sources.list.d/ejemplo.list /root/ejemplo.list.bak
# edita el archivo y rompe algo a propósito (solo en una copia de laboratorio)
sudo cp -a /root/ejemplo.list.bak /etc/apt/sources.list.d/ejemplo.list
sudo apt-get update
```

Este ejercicio enseña por qué el script hace copia antes de tocar nada.

---

## 11. Buenas prácticas

1. **Una clave por repo, en `/etc/apt/keyrings`.** Evita `trusted.gpg.d` para
   repos nuevos.
2. **Verifica la huella** antes de instalar una clave. La comodidad no puede
   ganar a la seguridad.
3. **No uses `apt-key`.** Está obsoleto y mezcla claves globales.
4. **No desactives TLS ni `Check-Valid-Until`** como solución permanente.
5. **No cambies el codename de un repo a ciegas.** Comprueba antes que publica
   esa suite.
6. **Haz copia de `/etc/apt`** antes de cambios grandes.
7. **Un repo, un archivo.** Facilita desactivarlo y auditarlo.
8. **Documenta los repos de terceros** (de dónde salieron y para qué).
9. **Revisa los `hold`** (`apt-mark showhold`) antes de actualizar.
10. **Lee los `W:`**. Un aviso ignorado durante meses suele convertirse en un
    `E:`.

### Comandos de mantenimiento útiles

```bash
# Ver qué paquetes están retenidos
apt-mark showhold

# Ver arquitecturas externas
dpkg --print-foreign-architectures

# Ver el historial de APT
zless /var/log/apt/history.log

# Ver el estado de dpkg
dpkg --audit

# Ver espacio en /var
df -h /var

# Ver el reloj y la zona horaria
timedatectl status
```

---

## 12. Glosario

| Término | Definición |
| --- | --- |
| **APT** | Advanced Package Tool. Gestor de paquetes de alto nivel de Debian/Ubuntu. |
| **dpkg** | Gestor de bajo nivel que instala archivos `.deb`. |
| **Repositorio** | Servidor que publica índices y paquetes. |
| **Suite** | Versión del repositorio (`resolute`, `stable`, `bookworm`…). |
| **Codename** | Nombre clave de una versión de Ubuntu (`noble`, `jammy`…). |
| **Componente** | Subconjunto del repo (`main`, `universe`…). |
| **Índice** | Catálogo de paquetes descargado por `apt update`. |
| **Release / InRelease** | Metadatos firmados de una suite. |
| **Keyring** | Archivo con una o varias claves públicas. |
| **Huella** | Identificador único de 40 hex de una clave GPG. |
| **Key ID** | Últimos 8/16 hex de la huella. |
| **`Signed-By`** | Campo que indica qué clave verifica un repo. |
| **`NO_PUBKEY`** | Falta la clave pública que firmó el índice. |
| **`EXPKEYSIG`** | La firma es válida pero la clave está caducada. |
| **`BADSIG`** | La firma no corresponde a la clave instalada. |
| **`Hash Sum mismatch`** | El índice no coincide con el hash esperado. |
| **PPA** | Personal Package Archive de Launchpad. |
| **Pin / preference** | Regla que prioriza versiones de un repo. |
| **Hold** | Paquete bloqueado para que no se actualice. |

---

## 13. Referencias

- `man apt-get`, `man sources.list`, `man apt.conf`, `man dpkg`
- `man gpg`, `man gpg-agent`
- Ubuntu Server Guide: *Package Management*
- Debian Administrator's Handbook: *APT* y *Package Management*
- Documentación de Launchpad sobre PPAs
- Wiki de Debian: *SecureApt* y *DebianRepository/Format*
- `repara-apt.sh --help` y el [README](../README.es.md)

---

## Cierre

La mayoría de los fallos de APT se explican con una pregunta: **¿en qué capa
está el problema?** Si es la fuente, corrige la URL o la suite. Si es la clave,
consigue la clave correcta y referénciala con `Signed-By`. Si es el índice,
límpialo. Si es `dpkg`, termina la transacción. Y si es la red, no toques APT.

`repara-apt's 4000` automatiza ese razonamiento, pero no lo sustituye. Usa
`--dry-run`, lee lo que propone y entiende el «por qué» antes de aceptar el
«cómo».

¡Que `apt` vuelva a decir «Todos los paquetes están actualizados»!
