#!/usr/bin/env bash
# ==============================================================================
#  repara-apt's 4000
#  Detector y reparador de errores comunes de APT y repositorios de Ubuntu.
#
#  Autor: BENDER35 / grandrodri3
#  Licencia: MIT
#  Versión: 1.0.0
#
#  Uso rápido:
#    sudo ./repara-apt.sh              # detecta, pregunta y repara
#    sudo ./repara-apt.sh --yes        # repara sin preguntar
#    ./repara-apt.sh --dry-run         # solo diagnóstico (no modifica nada)
#
#  AVISO: modifica /etc/apt y el estado de dpkg. Siempre crea una copia de
#  seguridad en /var/backups/repara-apt antes de tocar nada.
# ==============================================================================

set -uo pipefail

SCRIPT_VERSION="1.0.0"
PROJECT_NAME="repara apt's 4000"
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
ORIG_ARGS=("$@")

APT_ETC="/etc/apt"
SOURCES_LIST="$APT_ETC/sources.list"
SOURCES_DIR="$APT_ETC/sources.list.d"
KEYRINGS_DIR="$APT_ETC/keyrings"
TRUSTED_DIR="$APT_ETC/trusted.gpg.d"
DISABLED_DIR="$SOURCES_DIR/repara-apt-disabled"
BACKUP_ROOT="/var/backups/repara-apt"
LOG_FILE_DEFAULT="/var/log/repara-apt.log"

# Opciones
DRY_RUN=0
ASSUME_YES=0
FORCE=0
NO_BACKUP=0
FIX_SUITES=0
FIX_ARCH=0
ADD_UBUNTU_SOURCES=0
OFFLINE=0
VERBOSE=0
QUIET=0
WAIT_SECONDS=0

# Estado
WORKDIR=""
LOG_FILE=""
BACKUP_DIR=""
OS_ID=""
OS_CODENAME=""
OS_VERSION=""
HAVE_CURL=0
HAVE_GPG=0
NEEDS_DPKG_CONFIGURE=0
NEEDS_FIX_BROKEN=0
NEEDS_LISTS_CLEAN=0
NEEDS_CA_FIX=0
NEEDS_DEDUPE=0
NETWORK_DNS_FAIL=0
COUNT_ISSUES=0
COUNT_FIXES=0
COUNT_WARN=0
COUNT_PLANNED=0

declare -a KNOWN_CODENAMES=(
  trusty xenial bionic focal jammy kinetic lunar mantic noble oracular plucky questing resolute
  bookworm trixie forky sid testing stable
)

# Entradas de repositorio
declare -a ENTRY_FILE=()
declare -a ENTRY_LINE=()
declare -a ENTRY_TYPE=()
declare -a ENTRY_URI=()
declare -a ENTRY_SUITE=()
declare -a ENTRY_COMPS=()
declare -a ENTRY_SIGNEDBY=()
declare -a ENTRY_ENABLED=()
declare -a ENTRY_STANZA=()
declare -a ENTRY_ARCH=()
ENTRY_COUNT=0

declare -a ISSUES=()
declare -a FIXES=()
declare -a WARNINGS=()
declare -A ISSUE_SEEN=()
declare -A URL_CACHE=()
declare -A KEY_FIXED=()
declare -A REPO_ERROR_SEEN=()

# ------------------------------------------------------------------------------
# Colores y salida
# ------------------------------------------------------------------------------
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_RED=$'\033[31m'
  C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_BLUE=$'\033[34m'
  C_CYAN=$'\033[36m'; C_DIM=$'\033[2m'
else
  C_RESET=""; C_BOLD=""; C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""
  C_CYAN=""; C_DIM=""
fi

log() {
  [[ -n "$LOG_FILE" ]] || return 0
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >>"$LOG_FILE" 2>/dev/null || true
}
info()  { [[ $QUIET -eq 1 ]] || printf '%b\n' "${C_BLUE}${*}${C_RESET}"; log "INFO: $*"; }
ok()    { [[ $QUIET -eq 1 ]] || printf '%b\n' "${C_GREEN}✓ ${*}${C_RESET}"; log "OK: $*"; }
warn()  { printf '%b\n' "${C_YELLOW}⚠ ${*}${C_RESET}" >&2; log "WARN: $*"; COUNT_WARN=$((COUNT_WARN + 1)); WARNINGS+=("$*"); }
err()   { printf '%b\n' "${C_RED}✗ ${*}${C_RESET}" >&2; log "ERROR: $*"; }
debug() { [[ $VERBOSE -eq 1 ]] && printf '%b\n' "${C_DIM}· ${*}${C_RESET}"; log "DEBUG: $*"; }
die()   { err "$*"; exit 1; }

section() {
  [[ $QUIET -eq 1 ]] && return 0
  printf '\n%b\n' "${C_BOLD}${C_CYAN}── $* ──${C_RESET}"
  log "SECTION: $*"
}

add_issue() {
  local msg="$1"
  [[ -n "${ISSUE_SEEN[$msg]:-}" ]] && return 0
  ISSUE_SEEN["$msg"]=1
  ISSUES+=("$msg")
  COUNT_ISSUES=$((COUNT_ISSUES + 1))
  debug "Incidencia: $msg"
}
add_fix() {
  local msg="$1"
  FIXES+=("$msg")
  COUNT_FIXES=$((COUNT_FIXES + 1))
  ok "$msg"
}
add_planned() {
  local msg="$1"
  FIXES+=("$msg")
  COUNT_PLANNED=$((COUNT_PLANNED + 1))
  ok "[SIMULACIÓN] $msg"
}

confirm() {
  local prompt="$1"
  [[ $ASSUME_YES -eq 1 ]] && return 0
  [[ $DRY_RUN -eq 1 ]] && return 0
  [[ -t 0 ]] || return 1
  local answer
  read -r -p "$prompt [s/N] " answer || return 1
  [[ "$answer" =~ ^[sSyY]$ ]]
}

# ------------------------------------------------------------------------------
# Ayuda
# ------------------------------------------------------------------------------
usage() {
  cat <<'EOF'
repara-apt's 4000 — Detector y reparador de errores comunes de APT y Ubuntu

USO
  sudo ./repara-apt.sh [OPCIONES]

OPCIONES
  -n, --dry-run, --check   Solo diagnostica; no modifica el sistema.
  -y, --yes                Responde "sí" a todas las preguntas (no interactivo).
  -f, --force              Fuerza reparaciones arriesgadas y desactiva repos
                           que sigan rotos después de intentar arreglarlos.
      --fix-suites         Migra repositorios de terceros a la suite/codename
                           actual de Ubuntu si el repositorio la publica.
      --fix-arch           Añade arch=amd64 a repos que no soportan i386.
      --add-ubuntu-sources Crea /etc/apt/sources.list.d/ubuntu.sources si no
                           existe ninguna fuente oficial de Ubuntu.
      --wait[=SEGUNDOS]    Espera a que terminen apt/dpkg (por defecto 120 s).
      --offline            No hace comprobaciones HTTP ni descarga claves.
      --no-backup          No crea copia de seguridad (NO recomendado).
  -v, --verbose            Muestra más detalle y la salida completa de APT.
  -q, --quiet              Reduce la salida al mínimo.
  -h, --help               Muestra esta ayuda.
  -V, --version            Muestra la versión.

EJEMPLOS
  sudo ./repara-apt.sh --dry-run
  sudo ./repara-apt.sh --yes
  sudo ./repara-apt.sh --yes --fix-suites
  sudo ./repara-apt.sh --yes --fix-suites --add-ubuntu-sources

QUÉ REPARA
  · Bloqueos obsoletos de apt/dpkg y transacciones interrumpidas.
  · Dependencias rotas, paquetes a medio configurar y estado de dpkg.
  · Listas de APT corruptas, hash sum mismatch y caché de paquetes.
  · Fuentes duplicadas, mal formadas, con CRLF/BOM o permisos incorrectos.
  · Repositorios con codename obsoleto, 404 o sin Release.
  · Claves GPG ausentes, caducadas o incorrectas (NO_PUBKEY, EXPKEYSIG,
    BADSIG, KEYEXPIRED), con keyrings modernos en /etc/apt/keyrings.
  · Rutas Signed-By inexistentes, claves inline y claves globales heredadas.
  · Problemas de DNS, reloj, certificados TLS, proxy y espacio en disco.

SEGURIDAD
  Antes de modificar nada se guarda una copia en:
      /var/backups/repara-apt/<fecha-hora>/
  Los repositorios desactivados se mueven a:
      /etc/apt/sources.list.d/repara-apt-disabled/
  El registro completo se guarda en:
      /var/log/repara-apt.log

CÓDIGOS DE SALIDA
  0  Sin incidencias o todas reparadas.
  1  Quedaron incidencias sin resolver.
  2  Error de uso.
  3  Sin permisos, sin copia de seguridad o abortado por seguridad.
EOF
}

# ------------------------------------------------------------------------------
# Argumentos e inicialización
# ------------------------------------------------------------------------------
parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -n|--dry-run|--check) DRY_RUN=1; shift ;;
      -y|--yes) ASSUME_YES=1; shift ;;
      -f|--force) FORCE=1; shift ;;
      --no-backup) NO_BACKUP=1; shift ;;
      --fix-suites) FIX_SUITES=1; shift ;;
      --fix-arch) FIX_ARCH=1; shift ;;
      --add-ubuntu-sources) ADD_UBUNTU_SOURCES=1; shift ;;
      --offline) OFFLINE=1; shift ;;
      --wait) WAIT_SECONDS=120; shift ;;
      --wait=*) WAIT_SECONDS="${1#*=}"; shift ;;
      -v|--verbose) VERBOSE=1; shift ;;
      -q|--quiet) QUIET=1; shift ;;
      -h|--help) usage; exit 0 ;;
      -V|--version) printf '%s %s\n' "$PROJECT_NAME" "$SCRIPT_VERSION"; exit 0 ;;
      *) usage >&2; err "Opción desconocida: $1"; exit 2 ;;
    esac
  done
  [[ "$WAIT_SECONDS" =~ ^[0-9]+$ ]] || die "--wait requiere un número de segundos"
}

init() {
  WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/repara-apt.XXXXXX")" || die "No se pudo crear el directorio temporal"
  chmod 700 "$WORKDIR"
  trap cleanup EXIT
  trap 'cleanup; exit 130' INT TERM

  if [[ $EUID -eq 0 ]]; then
    LOG_FILE="${REPARA_APT_LOG:-$LOG_FILE_DEFAULT}"
  else
    LOG_FILE="${REPARA_APT_LOG:-${XDG_CACHE_HOME:-$HOME/.cache}/repara-apt.log}"
  fi
  mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
  touch "$LOG_FILE" 2>/dev/null || LOG_FILE="$WORKDIR/repara-apt.log"
  : >"$LOG_FILE" 2>/dev/null || true

  command -v curl >/dev/null 2>&1 && HAVE_CURL=1
  command -v gpg  >/dev/null 2>&1 && HAVE_GPG=1

  log "=== $PROJECT_NAME $SCRIPT_VERSION ==="
  log "Invocación: $SCRIPT_PATH ${ORIG_ARGS[*]:-}"
}

cleanup() {
  [[ -n "${WORKDIR:-}" && -d "$WORKDIR" ]] && rm -rf "$WORKDIR"
}

require_root() {
  [[ $EUID -eq 0 ]] && return 0
  if [[ $DRY_RUN -eq 1 ]]; then
    warn "Modo simulación sin root: algunas comprobaciones requieren privilegios."
    return 0
  fi
  if command -v sudo >/dev/null 2>&1; then
    info "Se requieren privilegios de root. Reejecutando con sudo..."
    exec sudo -E bash "$SCRIPT_PATH" "${ORIG_ARGS[@]}"
  fi
  err "Ejecuta este script como root: sudo $SCRIPT_PATH"
  exit 3
}

# ------------------------------------------------------------------------------
# Copia de seguridad
# ------------------------------------------------------------------------------
backup_state() {
  section "Copia de seguridad"
  if [[ $DRY_RUN -eq 1 ]]; then
    info "Simulación: no se crea copia de seguridad."
    return 0
  fi
  if [[ $NO_BACKUP -eq 1 ]]; then
    warn "Copia de seguridad desactivada con --no-backup."
    return 0
  fi
  BACKUP_DIR="$BACKUP_ROOT/$(date '+%Y%m%d-%H%M%S')"
  mkdir -p "$BACKUP_DIR" || { err "No se pudo crear $BACKUP_DIR"; exit 3; }
  chmod 700 "$BACKUP_DIR"

  local item
  for item in \
    "$SOURCES_LIST" "$SOURCES_DIR" "$APT_ETC/trusted.gpg" "$TRUSTED_DIR" \
    "$KEYRINGS_DIR" "$APT_ETC/preferences.d" "$APT_ETC/apt.conf.d" \
    /var/lib/dpkg/status /var/lib/dpkg/available; do
    [[ -e "$item" ]] || continue
    cp -a "$item" "$BACKUP_DIR/" 2>/dev/null || warn "No se pudo copiar $item"
  done

  {
    printf 'Proyecto: %s %s\n' "$PROJECT_NAME" "$SCRIPT_VERSION"
    printf 'Fecha: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')"
    printf 'Sistema: %s %s (%s)\n' "$OS_ID" "$OS_VERSION" "$OS_CODENAME"
    printf 'Usuario: %s\n' "$(id -un)"
    printf 'Origen: %s\n' "$SCRIPT_PATH"
  } >"$BACKUP_DIR/MANIFEST.txt"

  if [[ -d "$BACKUP_DIR" ]]; then
    ok "Copia de seguridad creada en $BACKUP_DIR"
    log "Backup: $BACKUP_DIR"
  else
    err "La copia de seguridad falló; se aborta por seguridad."
    exit 3
  fi
}
# ------------------------------------------------------------------------------
# Comprobaciones del entorno
# ------------------------------------------------------------------------------
detect_os() {
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_ID="${ID:-unknown}"
    OS_VERSION="${VERSION_ID:-}"
    OS_CODENAME="${VERSION_CODENAME:-}"
  fi
  if [[ -z "$OS_CODENAME" ]] && command -v lsb_release >/dev/null 2>&1; then
    OS_CODENAME="$(lsb_release -sc 2>/dev/null || true)"
  fi
  if [[ -z "$OS_CODENAME" ]]; then
    die "No se pudo detectar el codename de la distribución."
  fi
  if [[ "$OS_ID" != "ubuntu" && "$OS_ID" != "debian" ]]; then
    warn "Distribución no reconocida ($OS_ID). El script está pensado para Ubuntu/Debian."
  fi
  log "Sistema detectado: $OS_ID $OS_VERSION ($OS_CODENAME)"
}

check_disk_space() {
  local avail
  avail="$(df -Pk /var 2>/dev/null | awk 'NR==2 {print $4}')"
  [[ "$avail" =~ ^[0-9]+$ ]] || return 0
  if (( avail < 512000 )); then
    add_issue "Poco espacio libre en /var: $((avail / 1024)) MiB"
    warn "Quedan menos de 512 MiB en /var. Libera espacio con: apt-get clean"
  else
    debug "Espacio libre en /var: $((avail / 1024)) MiB"
  fi
}

check_clock() {
  local ntp=""
  if command -v timedatectl >/dev/null 2>&1; then
    ntp="$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)"
  fi
  if [[ "$ntp" == "no" ]]; then
    add_issue "Reloj del sistema no sincronizado (puede caducar releases GPG)."
    if confirm "¿Activar la sincronización NTP ahora?"; then
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Activar NTP con timedatectl set-ntp true"
      elif command -v timedatectl >/dev/null 2>&1 && timedatectl set-ntp true 2>/dev/null; then
        add_fix "Sincronización NTP activada"
      else
        warn "No se pudo activar NTP. Revisa la hora manualmente."
      fi
    fi
  fi

  [[ $OFFLINE -eq 1 || $HAVE_CURL -eq 0 ]] && return 0
  local remote_date remote_epoch local_epoch skew
  remote_date="$(curl -sSI --max-time 8 https://archive.ubuntu.com/ubuntu/ 2>/dev/null \
    | awk 'BEGIN{IGNORECASE=1} /^date:/ {sub(/^[Dd]ate:[[:space:]]*/, ""); sub(/\r$/, ""); print; exit}')"
  [[ -z "$remote_date" ]] && return 0
  remote_epoch="$(date -u -d "$remote_date" +%s 2>/dev/null || true)"
  [[ -z "$remote_epoch" ]] && return 0
  local_epoch="$(date -u +%s)"
  skew=$(( local_epoch - remote_epoch ))
  (( skew < 0 )) && skew=$(( -skew ))
  if (( skew > 300 )); then
    add_issue "Desfase de reloj de ${skew}s respecto a archive.ubuntu.com"
    warn "Ajusta la hora: sudo timedatectl set-ntp true"
  else
    debug "Reloj sincronizado (desfase ${skew}s)."
  fi
}

check_network() {
  [[ $OFFLINE -eq 1 ]] && { info "Comprobaciones de red omitidas (--offline)."; return 0; }
  if ! getent hosts archive.ubuntu.com >/dev/null 2>&1; then
    NETWORK_DNS_FAIL=1
    add_issue "No se puede resolver archive.ubuntu.com (DNS)"
    warn "Revisa /etc/resolv.conf, systemd-resolved o tu conexión."
    return 0
  fi
  if [[ $HAVE_CURL -eq 1 ]]; then
    if ! curl -sSI --max-time 10 https://archive.ubuntu.com/ubuntu/ >/dev/null 2>&1; then
      add_issue "No hay conectividad HTTPS con archive.ubuntu.com"
      warn "Revisa proxy, firewall o certificados TLS."
    else
      debug "Conectividad con archive.ubuntu.com correcta."
    fi
  fi
  local proxy
  proxy="$(apt-config dump 2>/dev/null | grep -iE 'Acquire::.*Proxy' || true)"
  [[ -n "$proxy" ]] && info "Proxy de APT detectado: $(printf '%s' "$proxy" | head -1)"
}

check_tools() {
  [[ $HAVE_CURL -eq 0 ]] && warn "curl no está instalado: no se comprobarán suites ni se descargarán claves por HTTP."
  [[ $HAVE_GPG -eq 0 ]] && warn "gpg no está instalado: la reparación de claves GPG será limitada."
  command -v dpkg >/dev/null 2>&1 || die "dpkg no está disponible."
  command -v apt-get >/dev/null 2>&1 || die "apt-get no está disponible."
}

# ------------------------------------------------------------------------------
# Bloqueos y estado de dpkg
# ------------------------------------------------------------------------------
lock_busy() {
  local lock="$1"
  if command -v fuser >/dev/null 2>&1; then
    [[ -n "$(fuser "$lock" 2>/dev/null || true)" ]] && return 0
  elif command -v lsof >/dev/null 2>&1; then
    [[ -n "$(lsof -t "$lock" 2>/dev/null || true)" ]] && return 0
  fi
  return 1
}

package_manager_pids() {
  command -v pgrep >/dev/null 2>&1 || return 0
  local pid cmd
  for pid in $(pgrep -x 'apt|apt-get|dpkg|unattended-upgr|synaptic' 2>/dev/null || true); do
    cmd="$(ps -p "$pid" -o args= 2>/dev/null || true)"
    case "$cmd" in
      *unattended-upgrade-shutdown*--wait-for-signal*) continue ;;
    esac
    printf '%s\n' "$pid"
  done
}

package_manager_running() {
  [[ -n "$(package_manager_pids)" ]]
}

check_locks() {
  section "Bloqueos de APT/dpkg"
  local -a locks=(
    /var/lib/dpkg/lock /var/lib/dpkg/lock-frontend
    /var/lib/apt/lists/lock /var/cache/apt/archives/lock
  )
  local lock busy=0

  for lock in "${locks[@]}"; do
    [[ -e "$lock" ]] || continue
    if lock_busy "$lock"; then
      busy=1
      warn "El bloqueo $lock está en uso."
    fi
  done
  if package_manager_running; then
    busy=1
    warn "Hay un gestor de paquetes en ejecución (PIDs: $(package_manager_pids | tr '\n' ' '))."
  fi

  if [[ $busy -eq 1 ]]; then
    if (( WAIT_SECONDS > 0 )); then
      info "Esperando hasta ${WAIT_SECONDS}s a que termine el gestor de paquetes..."
      local waited=0
      while (( waited < WAIT_SECONDS )); do
        package_manager_running || break
        sleep 2
        waited=$((waited + 2))
      done
      if package_manager_running; then
        die "El gestor de paquetes sigue activo. Cierra Synaptic/apt y reintenta."
      fi
      ok "El gestor de paquetes ha terminado."
    else
      die "Cierra el gestor de paquetes o usa --wait=120. No se modifica nada."
    fi
  fi

  for lock in "${locks[@]}"; do
    [[ -e "$lock" ]] || continue
    if lock_busy "$lock" || package_manager_running; then
      continue
    fi
    # Un fichero de bloqueo sin proceso no bloquea a APT: el bloqueo real es
    # advisory (flock/fcntl). Solo se elimina si el usuario usa --force.
    if [[ $FORCE -eq 1 ]]; then
      add_issue "Bloqueo obsoleto sin proceso asociado: $lock"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Eliminar bloqueo obsoleto $lock"
      else
        rm -f "$lock" && add_fix "Bloqueo obsoleto eliminado: $lock"
      fi
    else
      debug "Fichero de bloqueo presente pero no retenido: $lock"
    fi
  done
}

check_dpkg_state() {
  section "Estado de dpkg y dependencias"
  local audit=""
  audit="$(dpkg --audit 2>&1 || true)"
  if [[ -n "$audit" ]]; then
    add_issue "dpkg --audit reporta paquetes a medio configurar"
    NEEDS_DPKG_CONFIGURE=1
    debug "$audit"
  else
    ok "dpkg --audit no reporta problemas."
  fi

  if [[ -d /var/lib/dpkg/updates ]] && find /var/lib/dpkg/updates -type f -print -quit 2>/dev/null | grep -q .; then
    add_issue "Hay actualizaciones pendientes en /var/lib/dpkg/updates"
    NEEDS_DPKG_CONFIGURE=1
  fi

  if [[ ! -s /var/lib/dpkg/status ]]; then
    add_issue "/var/lib/dpkg/status está vacío o no existe"
    local backup_status
    backup_status="$(ls -1t /var/backups/dpkg.status.* 2>/dev/null | head -1 || true)"
    if [[ -n "$backup_status" ]]; then
      if confirm "¿Restaurar $backup_status como /var/lib/dpkg/status?"; then
        if [[ $DRY_RUN -eq 1 ]]; then
          add_planned "Restaurar $backup_status en /var/lib/dpkg/status"
        else
          cp -a "$backup_status" /var/lib/dpkg/status && add_fix "Estado de dpkg restaurado desde $backup_status"
        fi
      fi
    else
      warn "No hay copia de /var/lib/dpkg/status en /var/backups. No se puede restaurar automáticamente."
    fi
  fi

  if [[ $EUID -eq 0 ]]; then
    local check_out=""
    check_out="$(apt-get check 2>&1 || true)"
    if [[ -n "$check_out" ]]; then
      add_issue "apt-get check detecta dependencias rotas"
      NEEDS_FIX_BROKEN=1
      debug "$check_out"
    else
      ok "apt-get check no detecta dependencias rotas."
    fi
  fi

  local foreign
  foreign="$(dpkg --print-foreign-architectures 2>/dev/null || true)"
  if [[ -n "$foreign" ]]; then
    info "Arquitecturas externas habilitadas: $(printf '%s' "$foreign" | tr '\n' ' ')"
    if printf '%s' "$foreign" | grep -qx 'i386'; then
      warn "i386 está habilitada; algunos repos de terceros no la soportan (verás avisos)."
    fi
  fi

  local holds
  holds="$(apt-mark showhold 2>/dev/null || true)"
  [[ -n "$holds" ]] && warn "Paquetes retenidos (hold): $(printf '%s' "$holds" | tr '\n' ' ')"
}

# ------------------------------------------------------------------------------
# Parseo de fuentes APT
# ------------------------------------------------------------------------------
parse_list_file() {
  local file="$1"
  awk -v file="$file" '
    function trim(s) { gsub(/^[ \t]+/, "", s); gsub(/[ \t]+$/, "", s); return s }
    /^[ \t]*#/ { next }
    /^[ \t]*$/ { next }
    {
      line=$0
      sub(/^[ \t]+/, "", line)
      sub(/[ \t]+#.*$/, "", line)
      if (line !~ /^deb(-src)?[ \t]/) next
      n=split(line, a, /[ \t]+/)
      type=a[1]; i=2; opts=""
      if (i<=n && a[i] ~ /^\[/) {
        while (i<=n) {
          opts = opts (opts=="" ? "" : " ") a[i]
          if (a[i] ~ /\]$/) { i++; break }
          i++
        }
        sub(/^\[/, "", opts); sub(/\]$/, "", opts)
      }
      if (i>n) next
      uri=a[i]; i++
      if (i>n) next
      suite=a[i]; i++
      comps=""
      for (; i<=n; i++) comps = comps (comps=="" ? "" : " ") a[i]
      print file "\037" NR "\037" type "\037" uri "\037" suite "\037" comps "\037" opts "\037" "" "\037" "1" "\037" "0" "\037" ""
    }
  ' "$file"
}

parse_deb822_file() {
  local file="$1"
  awk -v file="$file" '
    function reset() {
      types=""; uris=""; suites=""; comps=""; signedby=""; enabled="1"; archs=""; start=0; current=""
    }
    function emit(    nt,nu,ns,nc,ti,ui,si,ci,sb) {
      if (start==0) return
      if (types=="") types="deb"
      if (enabled=="") enabled="1"
      nt=split(types, ta, /[ \t]+/)
      nu=split(uris, ua, /[ \t]+/)
      ns=split(suites, sa, /[ \t]+/)
      nc=split(comps, ca, /[ \t]+/)
      sb=signedby; gsub(/\n/, "\036", sb)
      for (ti=1; ti<=nt; ti++)
        for (ui=1; ui<=nu; ui++)
          for (si=1; si<=ns; si++) {
            if (nc==0) {
              print file "\037" start "\037" ta[ti] "\037" ua[ui] "\037" sa[si] "\037" "" "\037" "" "\037" sb "\037" enabled "\037" start "\037" archs
            } else {
              for (ci=1; ci<=nc; ci++)
                print file "\037" start "\037" ta[ti] "\037" ua[ui] "\037" sa[si] "\037" ca[ci] "\037" "" "\037" sb "\037" enabled "\037" start "\037" archs
            }
          }
    }
    BEGIN { reset() }
    /^[ \t]*#/ { next }
    /^[ \t]*$/ { emit(); reset(); next }
    /^[^ \t].*:/ {
      if (start==0) start=NR
      key=$0; sub(/:.*/, "", key); key=tolower(key)
      val=$0; sub(/^[^:]*:[ \t]*/, "", val)
      current=key
      if (key=="types") types=val
      else if (key=="uris") uris=val
      else if (key=="suites") suites=val
      else if (key=="components") comps=val
      else if (key=="signed-by") signedby=val
      else if (key=="enabled") enabled=(tolower(val)=="no" ? "0" : "1")
      else if (key=="architectures") archs=val
      next
    }
    /^[ \t]/ {
      if (start==0) start=NR
      line=$0; sub(/^[ \t]+/, "", line)
      if (line==".") line=""
      if (current=="types") types=types " " line
      else if (current=="uris") uris=uris " " line
      else if (current=="suites") suites=suites " " line
      else if (current=="components") comps=comps " " line
      else if (current=="signed-by") signedby=signedby "\n" line
      next
    }
    END { emit() }
  ' "$file"
}

parse_sources() {
  section "Fuentes de APT"
  ENTRY_COUNT=0
  ENTRY_FILE=(); ENTRY_LINE=(); ENTRY_TYPE=(); ENTRY_URI=(); ENTRY_SUITE=()
  ENTRY_COMPS=(); ENTRY_SIGNEDBY=(); ENTRY_ENABLED=()
  ENTRY_STANZA=(); ENTRY_ARCH=()

  local f file line type uri suite comps opts signedby enabled stanza arch
  while IFS=$'\x1f' read -r file line type uri suite comps opts signedby enabled stanza arch; do
    [[ -z "${file:-}" ]] && continue
    if [[ "$file" == *.list || "$file" == "$SOURCES_LIST" ]]; then
      if [[ "$opts" =~ signed-by=([^ ]+) ]]; then signedby="${BASH_REMATCH[1]}"; fi
      if [[ "$opts" =~ arch=([^ ]+) ]]; then arch="${BASH_REMATCH[1]}"; fi
    fi
    ENTRY_FILE[ENTRY_COUNT]="$file"
    ENTRY_LINE[ENTRY_COUNT]="$line"
    ENTRY_TYPE[ENTRY_COUNT]="$type"
    ENTRY_URI[ENTRY_COUNT]="$uri"
    ENTRY_SUITE[ENTRY_COUNT]="$suite"
    ENTRY_COMPS[ENTRY_COUNT]="$comps"
    ENTRY_SIGNEDBY[ENTRY_COUNT]="${signedby//$'\036'/$'\n'}"
    ENTRY_ENABLED[ENTRY_COUNT]="$enabled"
    ENTRY_STANZA[ENTRY_COUNT]="$stanza"
    ENTRY_ARCH[ENTRY_COUNT]="$arch"
    ENTRY_COUNT=$((ENTRY_COUNT + 1))
  done < <(
    if [[ -d "$SOURCES_DIR" ]]; then
      while IFS= read -r -d '' f; do
        parse_deb822_file "$f"
      done < <(find "$SOURCES_DIR" -maxdepth 1 \( -type f -o -type l \) -name '*.sources' -print0 2>/dev/null | sort -z)
      while IFS= read -r -d '' f; do
        parse_list_file "$f"
      done < <(find "$SOURCES_DIR" -maxdepth 1 \( -type f -o -type l \) -name '*.list' -print0 2>/dev/null | sort -z)
    fi
    [[ -f "$SOURCES_LIST" ]] && parse_list_file "$SOURCES_LIST"
  )

  info "Entradas de repositorio encontradas: $ENTRY_COUNT"
  local active=0 i
  for ((i=0; i<ENTRY_COUNT; i++)); do
    [[ "${ENTRY_ENABLED[i]}" == "1" ]] && active=$((active + 1))
  done
  info "Entradas activas: $active"
}

# ------------------------------------------------------------------------------
# Utilidades de fuentes
# ------------------------------------------------------------------------------
norm_uri() {
  local u="${1:-}"
  u="${u%/}"
  printf '%s' "$u"
}

dedupe_uri() {
  norm_uri "${1:-}" | sed -E 's#^https?://##'
}

norm_comps() {
  local c="${1:-}"
  [[ -z "$c" ]] && { printf ''; return 0; }
  printf '%s' "$c" | tr ' ' '\n' | sed '/^$/d' | sort -u | paste -sd, -
}

entry_key() {
  local i="$1"
  printf '%s|%s|%s|%s|%s' \
    "${ENTRY_TYPE[i]}" "$(dedupe_uri "${ENTRY_URI[i]}")" \
    "${ENTRY_SUITE[i]}" "$(norm_comps "${ENTRY_COMPS[i]}")" "${ENTRY_ARCH[i]}"
}

entry_label() {
  local i="$1"
  printf '%s:%s' "${ENTRY_FILE[i]}" "${ENTRY_LINE[i]}"
}

is_official_uri() {
  local uri="${1:-}"
  local host
  host="$(printf '%s' "$uri" | sed -E 's#^[a-z]+://([^/]+).*#\1#')"
  case "$host" in
    archive.ubuntu.com|security.ubuntu.com|ports.ubuntu.com|esm.ubuntu.com|*.ubuntu.com) return 0 ;;
  esac
  return 1
}

is_ppa_uri() {
  local uri="${1:-}"
  [[ "$uri" =~ ppa\.launchpad(content)?\.net/ ]]
}

is_known_codename() {
  local c="$1" k
  for k in "${KNOWN_CODENAMES[@]}"; do
    [[ "$c" == "$k" ]] && return 0
  done
  return 1
}

suite_parts() {
  local s="$1" suffix=""
  case "$s" in
    *-updates) suffix="-updates" ;;
    *-security) suffix="-security" ;;
    *-backports) suffix="-backports" ;;
    *-proposed) suffix="-proposed" ;;
  esac
  printf '%s\t%s\n' "${s%"$suffix"}" "$suffix"
}

is_codename_repo() {
  local uri="$1" host path
  host="$(printf '%s' "$uri" | sed -E 's#^[a-z]+://([^/]+).*#\1#')"
  path="$(printf '%s' "$uri" | sed -E 's#^[a-z]+://[^/]+##')"
  [[ "$host" == ppa.launchpad* ]] && return 0
  [[ "$path" == *"/ubuntu"* ]] && return 0
  case "$host" in
    archive.ubuntu.com|security.ubuntu.com|ports.ubuntu.com) return 0 ;;
  esac
  return 1
}

find_entry_index() {
  local uri="$1" suite="${2:-}" i
  for ((i=0; i<ENTRY_COUNT; i++)); do
    [[ "${ENTRY_ENABLED[i]}" == "1" ]] || continue
    [[ "$(norm_uri "${ENTRY_URI[i]}")" == "$(norm_uri "$uri")" ]] || continue
    if [[ -z "$suite" || "${ENTRY_SUITE[i]}" == "$suite" ]]; then
      printf '%s' "$i"; return 0
    fi
  done
  for ((i=0; i<ENTRY_COUNT; i++)); do
    [[ "${ENTRY_ENABLED[i]}" == "1" ]] || continue
    if [[ "$(norm_uri "$uri")" == "$(norm_uri "${ENTRY_URI[i]}")"* ]]; then
      if [[ -z "$suite" || "${ENTRY_SUITE[i]}" == "$suite" ]]; then
        printf '%s' "$i"; return 0
      fi
    fi
  done
  printf '%s' "-1"
}

extract_url_suite() {
  local line="$1" url="" suite=""
  if [[ "$line" =~ (https?://[^[:space:]]+)[[:space:]]+([^[:space:]]+)[[:space:]]+(InRelease|Release) ]]; then
    url="${BASH_REMATCH[1]}"; suite="${BASH_REMATCH[2]}"
  elif [[ "$line" =~ (https?://[^[:space:]]+)/dists/([^/]+)/ ]]; then
    url="${BASH_REMATCH[1]}"; suite="${BASH_REMATCH[2]}"
  elif [[ "$line" =~ (https?://[^[:space:]]+) ]]; then
    url="${BASH_REMATCH[1]}"
  fi
  url="${url%\'}"; url="${url%\"}"
  printf '%s\t%s\n' "$url" "$suite"
}

url_exists() {
  local url="$1"
  [[ $OFFLINE -eq 1 || $HAVE_CURL -eq 0 ]] && return 1
  if [[ -n "${URL_CACHE[$url]:-}" ]]; then
    [[ "${URL_CACHE[$url]}" == "1" ]]
    return
  fi
  local code
  code="$(curl -sSL --max-time 10 -r 0-0 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || true)"
  if [[ "$code" =~ ^2 ]]; then
    URL_CACHE["$url"]=1
    return 0
  fi
  URL_CACHE["$url"]=0
  return 1
}
# ------------------------------------------------------------------------------
# Higiene de archivos de fuentes
# ------------------------------------------------------------------------------
check_source_files() {
  section "Integridad de los archivos de fuentes"
  local -a files=()
  local f
  [[ -f "$SOURCES_LIST" ]] && files+=("$SOURCES_LIST")
  if [[ -d "$SOURCES_DIR" ]]; then
    while IFS= read -r -d '' f; do files+=("$f"); done < <(
      find "$SOURCES_DIR" -maxdepth 1 \( -type f -o -type l \) \( -name '*.list' -o -name '*.sources' \) -print0 2>/dev/null | sort -z
    )
  fi

  for f in "${files[@]}"; do
    [[ -e "$f" ]] || continue
    if [[ ! -s "$f" ]]; then
      if [[ "$f" == "$SOURCES_LIST" ]] && compgen -G "$SOURCES_DIR/*.sources" >/dev/null 2>&1; then
        debug "sources.list vacío (normal cuando se usan ficheros .sources)"
      else
        add_issue "Archivo de fuentes vacío: $f"
        warn "Archivo vacío: $f"
      fi
      continue
    fi

    if LC_ALL=C grep -q $'\r' "$f" 2>/dev/null; then
      add_issue "Saltos de línea CRLF en $f"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Convertir CRLF a LF en $f"
      else
        sed -i 's/\r$//' "$f" && add_fix "CRLF convertido a LF en $f"
      fi
    fi

    if [[ "$(head -c 3 "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')" == "efbbbf" ]]; then
      add_issue "BOM UTF-8 al inicio de $f"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Eliminar BOM de $f"
      else
        sed -i '1s/^\xEF\xBB\xBF//' "$f" && add_fix "BOM eliminado de $f"
      fi
    fi

    if [[ -n "$(tail -c 1 "$f" 2>/dev/null)" ]]; then
      add_issue "Falta salto de línea final en $f"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Añadir salto de línea final a $f"
      else
        printf '\n' >>"$f" && add_fix "Salto de línea final añadido a $f"
      fi
    fi

    local mode
    mode="$(stat -c '%a' "$f" 2>/dev/null || true)"
    if [[ -n "$mode" && "$mode" != "644" && "$mode" != "664" ]]; then
      add_issue "Permisos $mode en $f (se espera 644)"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Ajustar permisos de $f a 644"
      elif chmod 644 "$f" 2>/dev/null; then
        add_fix "Permisos ajustados a 644: $f"
      fi
    fi

    if [[ "$f" == *.list || "$f" == "$SOURCES_LIST" ]]; then
      local bad_lines
      bad_lines="$(awk '
        /^[ \t]*$/ || /^[ \t]*#/ { next }
        /^[ \t]*deb(-src)?[ \t]/ { next }
        { print NR }
      ' "$f" 2>/dev/null || true)"
      local ln
      for ln in $bad_lines; do
        add_issue "Línea inválida en $f:$ln"
        if [[ $DRY_RUN -eq 1 ]]; then
          add_planned "Comentar línea inválida $f:$ln"
        else
          sed -i "${ln}s/^/# repara-apt: línea inválida $(date +%F): /" "$f" \
            && add_fix "Línea inválida comentada en $f:$ln"
        fi
      done
    fi
  done

  local dir
  for dir in "$SOURCES_DIR" "$KEYRINGS_DIR" "$TRUSTED_DIR"; do
    [[ -d "$dir" ]] || continue
    local dmode
    dmode="$(stat -c '%a' "$dir" 2>/dev/null || true)"
    if [[ -n "$dmode" && "$dmode" != "755" ]]; then
      add_issue "Permisos $dmode en el directorio $dir (se espera 755)"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Ajustar permisos de $dir a 755"
      elif chmod 755 "$dir" 2>/dev/null; then
        add_fix "Permisos ajustados a 755: $dir"
      fi
    fi
  done

  if [[ -e "$TRUSTED_DIR/../trusted.gpg" || -e "$APT_ETC/trusted.gpg" ]]; then
    warn "Existe /etc/apt/trusted.gpg (llaves globales heredadas). Es preferible usar Signed-By por repositorio."
  fi
}

# ------------------------------------------------------------------------------
# Claves GPG
# ------------------------------------------------------------------------------
slug_from_uri() {
  printf '%s' "$1" | sed -E 's#^[a-z]+://##; s#[^A-Za-z0-9._-]+#-#g; s#^-+##; s#-+$##' | cut -c1-60
}

keyring_has_key() {
  local file="$1" id="$2"
  [[ $HAVE_GPG -eq 1 && -r "$file" ]] || return 1
  gpg --batch --with-colons --show-keys "$file" 2>/dev/null \
    | awk -F: '$1=="pub"||$1=="sub"{print $5}' | grep -qi -- "$id"
}

keyring_expired() {
  local file="$1"
  [[ $HAVE_GPG -eq 1 && -r "$file" ]] || return 1
  local now
  now="$(date +%s)"
  # Una clave es válida si tiene al menos una clave de firma (pub/sub) no
  # revocada, no caducada y con capacidad de firma. Así no se marcan como
  # caducadas las claves que conservan subclaves antiguas pero tienen una
  # subclave de firma vigente.
  if gpg --batch --with-colons --show-keys "$file" 2>/dev/null \
      | awk -F: -v now="$now" '
          ($1=="pub" || $1=="sub") && $2 !~ /^[red]/ && $12 ~ /s/ {
            if ($7=="" || $7+0 >= now) valid=1
          }
          END { exit valid ? 0 : 1 }
        '; then
    return 1
  fi
  return 0
}

fetch_key_to_file() {
  local keyid="$1" dest="$2"
  [[ $HAVE_GPG -eq 1 ]] || return 1
  local home="$WORKDIR/gpg-$keyid"
  mkdir -p "$home"; chmod 700 "$home"
  if GNUPGHOME="$home" gpg --batch --keyserver hkps://keyserver.ubuntu.com \
      --keyserver-options timeout=20 --recv-keys "$keyid" >/dev/null 2>&1; then
    if GNUPGHOME="$home" gpg --batch --export "$keyid" >"$dest.tmp" 2>/dev/null && [[ -s "$dest.tmp" ]]; then
      mv "$dest.tmp" "$dest"
      return 0
    fi
  fi
  rm -f "$dest.tmp"
  if [[ $HAVE_CURL -eq 1 && $OFFLINE -eq 0 ]]; then
    if curl -fsSL --max-time 20 \
        "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x${keyid}" -o "$dest.tmp" 2>/dev/null \
        && gpg --batch --show-keys "$dest.tmp" >/dev/null 2>&1; then
      mv "$dest.tmp" "$dest"
      return 0
    fi
  fi
  rm -f "$dest.tmp"
  return 1
}

download_key_url() {
  local url="$1" dest="$2"
  [[ $HAVE_CURL -eq 1 && $OFFLINE -eq 0 ]] || return 1
  local tmp="$dest.tmp"
  if curl -fsSL --max-time 25 "$url" -o "$tmp" 2>/dev/null \
      && [[ $HAVE_GPG -eq 1 ]] && gpg --batch --show-keys "$tmp" >/dev/null 2>&1; then
    mv "$tmp" "$dest"
    return 0
  fi
  rm -f "$tmp"
  return 1
}

write_key_file() {
  local src="$1" dest="$2"
  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Instalar clave GPG en $dest"
    return 0
  fi
  mkdir -p "$(dirname "$dest")" 2>/dev/null || true
  chmod 755 "$(dirname "$dest")" 2>/dev/null || true
  if install -m 644 -o root -g root "$src" "$dest" 2>/dev/null; then
    add_fix "Clave GPG instalada en $dest"
    return 0
  fi
  warn "No se pudo instalar la clave en $dest"
  return 1
}

merge_key_into_keyring() {
  local target="$1" newkey="$2"
  [[ -e "$target" ]] || { write_key_file "$newkey" "$target"; return; }
  local real fmt home out
  real="$(readlink -f "$target" 2>/dev/null || printf '%s' "$target")"
  if [[ "$real" != /etc/apt/* ]]; then
    warn "Se omite clave fuera de /etc/apt: $target -> $real"
    return 1
  fi
  fmt="${target##*.}"
  home="$WORKDIR/gpg-merge-$RANDOM"
  mkdir -p "$home"; chmod 700 "$home"
  out="$WORKDIR/key-merged-$RANDOM"
  GNUPGHOME="$home" gpg --batch --import "$real" >/dev/null 2>&1 || true
  GNUPGHOME="$home" gpg --batch --import "$newkey" >/dev/null 2>&1 || true
  if [[ "$fmt" == "asc" ]]; then
    GNUPGHOME="$home" gpg --batch --armor --export >"$out" 2>/dev/null || true
  else
    GNUPGHOME="$home" gpg --batch --export >"$out" 2>/dev/null || true
  fi
  if [[ -s "$out" ]]; then
    if [[ $DRY_RUN -eq 1 ]]; then
      add_planned "Actualizar clave GPG existente en $target"
    else
      install -m 644 -o root -g root "$out" "$real" && add_fix "Clave GPG actualizada en $target"
    fi
  else
    warn "No se pudo fusionar la clave en $target"
  fi
}

fetch_vendor_key() {
  local uri="$1" dest="$2" host url=""
  host="$(printf '%s' "$uri" | sed -E 's#^[a-z]+://([^/]+).*#\1#')"
  case "$host" in
    packages.microsoft.com) url="https://packages.microsoft.com/keys/microsoft.asc" ;;
    download.docker.com) url="https://download.docker.com/linux/ubuntu/gpg" ;;
    dl.google.com) url="https://dl.google.com/linux/linux_signing_key.pub" ;;
    brave-browser-apt-release.s3.brave.com) url="https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg" ;;
    deb.anydesk.com) url="https://keys.anydesk.com/repos/DEB-GPG-KEY" ;;
    deb.opera.com) url="https://deb.opera.com/archive.key" ;;
    updates.signal.org) url="https://updates.signal.org/desktop/apt/keys.asc" ;;
    dl.winehq.org) url="https://dl.winehq.org/wine-builds/winehq.key" ;;
    apt.releases.hashicorp.com) url="https://apt.releases.hashicorp.com/gpg" ;;
    linux.teamviewer.com) url="https://linux.teamviewer.com/pubkey/currentkey.asc" ;;
    pkg.cloudflareclient.com) url="https://pkg.cloudflareclient.com/pubkey.gpg" ;;
    repo.steampowered.com) url="https://repo.steampowered.com/steam/archive/stable/steam.gpg" ;;
    repo.waydro.id) url="https://repo.waydro.id/waydroid.gpg" ;;
    packages.element.io) url="https://packages.element.io/debian/element-io-archive-keyring.gpg" ;;
    releases.warp.dev) url="https://releases.warp.dev/linux/keys/warp.asc" ;;
    repository.spotify.com) url="https://download.spotify.com/debian/pubkey_5384CE82BA52C83A.gpg" ;;
  esac
  if [[ -n "$url" ]]; then
    download_key_url "$url" "$dest"
    return
  fi
  if is_ppa_uri "$uri" && [[ $HAVE_CURL -eq 1 ]]; then
    local owner ppa api fp
    if [[ "$uri" =~ ppa\.launchpad(content)?\.net/([^/]+)/([^/]+)/ubuntu ]]; then
      owner="${BASH_REMATCH[2]}"; ppa="${BASH_REMATCH[3]}"
      api="https://api.launchpad.net/1.0/~${owner}/+archive/ubuntu/${ppa}"
      fp="$(curl -fsSL --max-time 15 "$api" 2>/dev/null | grep -oE '"signing_key_fingerprint"[[:space:]]*:[[:space:]]*"[^"]+"' | head -1 | sed -E 's/.*"([^"]+)"$/\1/')"
      [[ -n "$fp" ]] && fetch_key_to_file "$fp" "$dest" && return 0
    fi
  fi
  return 1
}

fetch_key_for_repo() {
  local idx="$1" dest="$2"
  local uri="${ENTRY_URI[idx]}"
  fetch_vendor_key "$uri" "$dest" && return 0
  return 1
}

reinstall_ubuntu_keyring() {
  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Reinstalar el paquete ubuntu-keyring"
    return 0
  fi
  if DEBIAN_FRONTEND=noninteractive apt-get install --reinstall -y ubuntu-keyring >/dev/null 2>&1; then
    add_fix "Paquete ubuntu-keyring reinstalado"
    return 0
  fi
  warn "No se pudo reinstalar ubuntu-keyring"
  return 1
}

check_ubuntu_keyring() {
  local keyring="/usr/share/keyrings/ubuntu-archive-keyring.gpg"
  if [[ ! -s "$keyring" ]]; then
    add_issue "No existe $keyring"
    reinstall_ubuntu_keyring
  elif ! dpkg-query -W -f='${Status}' ubuntu-keyring 2>/dev/null | grep -q 'install ok installed'; then
    add_issue "El paquete ubuntu-keyring no está correctamente instalado"
    reinstall_ubuntu_keyring
  else
    debug "ubuntu-keyring presente y correcto."
  fi
}

check_signed_by_paths() {
  section "Rutas Signed-By y claves GPG"
  check_ubuntu_keyring
  local i sb first dest tmp
  for ((i=0; i<ENTRY_COUNT; i++)); do
    [[ "${ENTRY_ENABLED[i]}" == "1" ]] || continue
    sb="${ENTRY_SIGNEDBY[i]}"
    [[ -z "$sb" ]] && continue

    if [[ "$sb" == -----BEGIN* ]]; then
      tmp="$WORKDIR/inline-key-$i.asc"
      printf '%s\n' "$sb" >"$tmp"
      if [[ $HAVE_GPG -eq 1 ]] && ! gpg --batch --show-keys "$tmp" >/dev/null 2>&1; then
        add_issue "Clave inline inválida en $(entry_label "$i")"
        warn "Clave inline inválida en $(entry_label "$i")"
      elif keyring_expired "$tmp"; then
        add_issue "Clave inline caducada en $(entry_label "$i")"
        warn "Clave inline caducada en $(entry_label "$i")"
      fi
      continue
    fi

    first="${sb%%[[:space:]]*}"
    first="${first#file:}"
    if [[ ! -e "$first" ]]; then
      add_issue "Signed-By apunta a una ruta inexistente: $first ($(entry_label "$i"))"
      dest="$first"
      tmp="$WORKDIR/vendor-key-$i"
      if [[ "$dest" != /etc/apt/* ]]; then
        dest="$KEYRINGS_DIR/repara-apt-$(slug_from_uri "${ENTRY_URI[i]}")-$(date +%s).gpg"
      fi
      if fetch_key_for_repo "$i" "$tmp"; then
        if write_key_file "$tmp" "$dest"; then
          if [[ "$dest" != "$first" ]]; then
            set_entry_signed_by "$i" "$dest"
          fi
        fi
      else
        warn "No se pudo obtener automáticamente la clave para $(entry_label "$i")."
        if [[ $FORCE -eq 1 ]] && confirm "¿Desactivar el repositorio $(entry_label "$i")?"; then
          disable_entry "$i" "Signed-By inexistente"
        fi
      fi
      continue
    fi

    if [[ ! -r "$first" ]]; then
      add_issue "Clave GPG no legible: $first"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Ajustar permisos de $first a 644"
      elif chmod 644 "$first" 2>/dev/null; then
        add_fix "Permisos ajustados a 644: $first"
      fi
    fi

    if [[ "$first" == "$TRUSTED_DIR"/* ]]; then
      warn "Clave global heredada en $first; considera migrarla a /etc/apt/keyrings y usar Signed-By."
    fi

    if [[ $HAVE_GPG -eq 1 ]] && keyring_expired "$first"; then
      add_issue "Clave GPG caducada: $first ($(entry_label "$i"))"
      local kid refreshed=0
      for kid in $(gpg --batch --with-colons --show-keys "$first" 2>/dev/null | awk -F: '$1=="pub"{print $5}'); do
        tmp="$WORKDIR/refresh-$kid"
        if fetch_key_to_file "$kid" "$tmp"; then
          merge_key_into_keyring "$first" "$tmp"
          refreshed=1
        fi
      done
      if [[ $refreshed -eq 0 ]]; then
        warn "No se pudo refrescar la clave caducada $first. Contacta con el proveedor del repositorio."
        if [[ $FORCE -eq 1 ]] && confirm "¿Desactivar el repositorio $(entry_label "$i")?"; then
          disable_entry "$i" "clave GPG caducada"
        fi
      fi
    fi
  done
}
# ------------------------------------------------------------------------------
# Modificación de fuentes
# ------------------------------------------------------------------------------
deb822_set_field() {
  local file="$1" start="$2" field="$3" value="$4"
  local tmp="$WORKDIR/deb822-$RANDOM"
  awk -v start="$start" -v field="$field" -v value="$value" '
    BEGIN { in_stanza=0; found=0; skipping=0 }
    NR==start { in_stanza=1 }
    {
      if (!in_stanza) { print; next }
      if ($0 ~ /^[ \t]*$/) {
        if (!found) print field ": " value
        print
        in_stanza=0; found=0; skipping=0
        next
      }
      if ($0 ~ /^[^ \t].*:/) {
        key=$0; sub(/:.*/, "", key); key=tolower(key)
        if (key == tolower(field)) {
          print field ": " value
          found=1; skipping=1
          next
        }
        skipping=0
      } else if (skipping && $0 ~ /^[ \t]/) {
        next
      }
      print
    }
    END { if (in_stanza && !found) print field ": " value }
  ' "$file" >"$tmp" || return 1

  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Actualizar $field en $file (stanza línea $start)"
    return 0
  fi
  install -m 644 -o root -g root "$tmp" "$file" && add_fix "Campo $field actualizado en $file"
}

deb822_field_line() {
  local file="$1" start="$2" field="$3"
  awk -v start="$start" -v field="$field" '
    NR < start { next }
    NR > start && /^[ \t]*$/ { exit }
    {
      key=$0; sub(/:.*/, "", key); key=tolower(key)
      if (key==tolower(field)) { print NR; exit }
    }
  ' "$file"
}

deb822_replace_token() {
  local file="$1" start="$2" field="$3" old="$4" new="$5"
  local line
  line="$(deb822_field_line "$file" "$start" "$field")"
  if [[ -z "$line" ]]; then
    warn "No se encontró el campo $field en $file (stanza $start)"
    return 1
  fi
  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Cambiar $field $old por $new en $file:$line"
    return 0
  fi
  sed -i "${line}s/\\b${old}\\b/${new}/g" "$file" \
    && add_fix "Campo $field: $old -> $new en $file:$line"
}

set_list_signed_by() {
  local file="$1" line="$2" path="$3"
  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Añadir signed-by=$path en $file:$line"
    return 0
  fi
  local current
  current="$(sed -n "${line}p" "$file")"
  if [[ "$current" == *"signed-by="* ]]; then
    sed -i "${line}s#signed-by=[^] ]*#signed-by=${path}#" "$file"
  elif [[ "$current" == *"["* ]]; then
    sed -i "${line}s#\[#[signed-by=${path} #" "$file"
  else
    sed -i "${line}s#^\([[:space:]]*deb\(-src\)\?[[:space:]]\+\)#\1[signed-by=${path}] #" "$file"
  fi
  add_fix "Signed-By añadido en $file:$line"
}

set_entry_signed_by() {
  local i="$1" path="$2"
  local file="${ENTRY_FILE[i]}"
  if [[ "$file" == *.sources ]]; then
    deb822_set_field "$file" "${ENTRY_STANZA[i]}" "Signed-By" "$path"
  else
    set_list_signed_by "$file" "${ENTRY_LINE[i]}" "$path"
  fi
  ENTRY_SIGNEDBY[i]="$path"
}

disable_entry() {
  local i="$1" reason="$2"
  local file="${ENTRY_FILE[i]}" line="${ENTRY_LINE[i]}"
  add_issue "Repositorio desactivado: $(entry_label "$i") ($reason)"
  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Desactivar repositorio $(entry_label "$i") ($reason)"
    ENTRY_ENABLED[i]=0
    return 0
  fi
  if [[ "$file" == *.sources ]]; then
    deb822_set_field "$file" "${ENTRY_STANZA[i]}" "Enabled" "no"
  else
    sed -i "${line}s/^/# repara-apt: desactivado $(date +%F): /" "$file"
  fi
  add_fix "Repositorio desactivado: $(entry_label "$i") ($reason)"
  ENTRY_ENABLED[i]=0
}

disable_source_file() {
  local file="$1" reason="$2"
  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Desactivar archivo de fuentes $file ($reason)"
    return 0
  fi
  if [[ "$file" == "$SOURCES_LIST" ]]; then
    sed -i "s/^\([[:space:]]*deb\)/# repara-apt: desactivado $(date +%F): \1/" "$file"
  else
    mkdir -p "$DISABLED_DIR"; chmod 755 "$DISABLED_DIR"
    local base
    base="$(basename "$file")"
    mv "$file" "$DISABLED_DIR/${base}.disabled-$(date +%Y%m%d-%H%M%S)"
  fi
  add_fix "Archivo de fuentes desactivado: $file ($reason)"
}

# ------------------------------------------------------------------------------
# Duplicados
# ------------------------------------------------------------------------------
dedupe_sources() {
  section "Duplicados en las fuentes"
  local -A seen=()
  local -A file_total=()
  local -A file_dup=()
  local -A file_disabled=()
  local -a dup_of=()
  local i key f

  for ((i=0; i<ENTRY_COUNT; i++)); do
    [[ "${ENTRY_ENABLED[i]}" == "1" ]] || continue
    key="$(entry_key "$i")"
    f="${ENTRY_FILE[i]}"
    file_total["$f"]=$(( ${file_total["$f"]:-0} + 1 ))
    if [[ -n "${seen[$key]:-}" ]]; then
      dup_of[i]="${seen[$key]}"
      file_dup["$f"]=$(( ${file_dup["$f"]:-0} + 1 ))
    else
      seen["$key"]="$i"
    fi
  done

  for f in "${!file_total[@]}"; do
    if (( ${file_total[$f]} > 0 && ${file_dup[$f]:-0} == ${file_total[$f]} )); then
      add_issue "Archivo de fuentes duplicado: $f"
      disable_source_file "$f" "todas sus entradas están duplicadas"
      file_disabled["$f"]=1
    fi
  done

  for ((i=0; i<ENTRY_COUNT; i++)); do
    [[ -n "${dup_of[i]:-}" ]] || continue
    f="${ENTRY_FILE[i]}"
    [[ -n "${file_disabled[$f]:-}" ]] && continue
    if [[ "$f" == *.list || "$f" == "$SOURCES_LIST" ]]; then
      add_issue "Entrada duplicada en $(entry_label "$i")"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Comentar entrada duplicada $(entry_label "$i")"
      else
        sed -i "${ENTRY_LINE[i]}s/^/# repara-apt: duplicado $(date +%F): /" "$f"
        add_fix "Entrada duplicada comentada: $(entry_label "$i")"
      fi
      ENTRY_ENABLED[i]=0
    else
      warn "Duplicado parcial en $(entry_label "$i"); revísalo manualmente."
    fi
  done

  if [[ $COUNT_ISSUES -eq 0 ]]; then
    ok "No se han detectado fuentes duplicadas."
  fi
}

# ------------------------------------------------------------------------------
# Suites/codenames obsoletos
# ------------------------------------------------------------------------------
try_fix_suite_for_entry() {
  local i="$1"
  local base current target old suffix official=0
  old="${ENTRY_SUITE[i]}"
  current="$OS_CODENAME"
  read -r base suffix < <(suite_parts "$old")
  [[ "$base" == "$current" ]] && return 1
  is_known_codename "$base" || return 1
  is_codename_repo "${ENTRY_URI[i]}" || return 1
  target="${current}${suffix}"
  local uri
  uri="$(norm_uri "${ENTRY_URI[i]}")"
  if url_exists "$uri/dists/$target/Release" || url_exists "$uri/dists/$target/InRelease"; then
    add_issue "Suite obsoleta $old en $(entry_label "$i") (actual: $target)"
    is_official_uri "${ENTRY_URI[i]}" && official=1
    if [[ $FIX_SUITES -eq 1 || $official -eq 1 ]]; then
      if confirm "¿Migrar $(entry_label "$i") de $old a $target?"; then
        if [[ "${ENTRY_FILE[i]}" == *.sources ]]; then
          deb822_replace_token "${ENTRY_FILE[i]}" "${ENTRY_STANZA[i]}" "Suites" "$old" "$target"
        else
          sed -i "${ENTRY_LINE[i]}s#\\([[:space:]]\\)${old}\\([[:space:]]\\|$\\)#\\1${target}\\2#" "${ENTRY_FILE[i]}"
          add_fix "Suite $old -> $target en $(entry_label "$i")"
        fi
        ENTRY_SUITE[i]="$target"
        return 0
      fi
    else
      warn "Usa --fix-suites para migrar $(entry_label "$i") de $old a $target."
    fi
  fi
  return 1
}

check_suites() {
  section "Suites y codenames"
  if [[ $OFFLINE -eq 1 ]]; then
    info "Comprobación de suites omitida (--offline)."
    return 0
  fi
  if [[ $HAVE_CURL -eq 0 ]]; then
    warn "Sin curl no se pueden comprobar las suites."
    return 0
  fi

  local i suite base suffix target uri official
  for ((i=0; i<ENTRY_COUNT; i++)); do
    [[ "${ENTRY_ENABLED[i]}" == "1" ]] || continue
    suite="${ENTRY_SUITE[i]}"
    [[ "$suite" == "$OS_CODENAME" ]] && continue
    [[ "$suite" == "./" || "$suite" == "/" || "$suite" == "n/a" ]] && continue
    is_known_codename "$suite" || continue
    is_codename_repo "${ENTRY_URI[i]}" || continue

    read -r base suffix < <(suite_parts "$suite")
    [[ "$base" == "$OS_CODENAME" ]] && continue
    target="${OS_CODENAME}${suffix}"
    uri="$(norm_uri "${ENTRY_URI[i]}")"

    if url_exists "$uri/dists/$target/Release" || url_exists "$uri/dists/$target/InRelease"; then
      add_issue "Suite desactualizada $suite en $(entry_label "$i") (disponible: $target)"
      official=0
      is_official_uri "${ENTRY_URI[i]}" && official=1
      if [[ $FIX_SUITES -eq 1 || $official -eq 1 ]]; then
        if confirm "¿Migrar $(entry_label "$i") de $suite a $target?"; then
          if [[ "${ENTRY_FILE[i]}" == *.sources ]]; then
            deb822_replace_token "${ENTRY_FILE[i]}" "${ENTRY_STANZA[i]}" "Suites" "$suite" "$target"
          else
            sed -i "${ENTRY_LINE[i]}s#\\([[:space:]]\\)${suite}\\([[:space:]]\\|$\\)#\\1${target}\\2#" "${ENTRY_FILE[i]}"
            add_fix "Suite $suite -> $target en $(entry_label "$i")"
          fi
          ENTRY_SUITE[i]="$target"
        fi
      else
        warn "Suite $suite en $(entry_label "$i") no es la actual ($target). Usa --fix-suites."
      fi
    elif ! url_exists "$uri/dists/$suite/Release" && ! url_exists "$uri/dists/$suite/InRelease"; then
      add_issue "Repositorio sin Release válido: $(entry_label "$i") ($suite)"
      if is_official_uri "${ENTRY_URI[i]}"; then
        warn "Repositorio oficial de Ubuntu con suite no válida: $(entry_label "$i"). Revisa la URL."
      elif confirm "¿Desactivar el repositorio $(entry_label "$i")?"; then
        disable_entry "$i" "suite $suite sin Release"
      fi
    else
      debug "Suite $suite sigue publicada en $(entry_label "$i")."
    fi
  done
}

# ------------------------------------------------------------------------------
# Fuentes oficiales de Ubuntu
# ------------------------------------------------------------------------------
ensure_ubuntu_sources() {
  local found=0 i
  for ((i=0; i<ENTRY_COUNT; i++)); do
    [[ "${ENTRY_ENABLED[i]}" == "1" ]] || continue
    if is_official_uri "${ENTRY_URI[i]}"; then found=1; break; fi
  done
  [[ $found -eq 1 ]] && return 0

  add_issue "No se han encontrado fuentes oficiales de Ubuntu"
  if [[ $ADD_UBUNTU_SOURCES -eq 0 ]]; then
    warn "No hay fuentes oficiales. Usa --add-ubuntu-sources para crearlas."
    return 0
  fi
  if ! confirm "¿Crear /etc/apt/sources.list.d/ubuntu.sources con las fuentes oficiales?"; then
    return 0
  fi
  local target="$SOURCES_DIR/ubuntu.sources"
  if [[ -e "$target" ]]; then
    warn "$target ya existe pero no contiene fuentes oficiales reconocidas; no se sobrescribe."
    return 0
  fi
  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Crear $target con archive/security de Ubuntu"
    return 0
  fi
  cat >"$target" <<EOF
Types: deb
URIs: http://archive.ubuntu.com/ubuntu
Suites: ${OS_CODENAME} ${OS_CODENAME}-updates ${OS_CODENAME}-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://security.ubuntu.com/ubuntu
Suites: ${OS_CODENAME}-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
  chmod 644 "$target"
  add_fix "Fuentes oficiales de Ubuntu creadas en $target"
}

# ------------------------------------------------------------------------------
# Correcciones de sistema
# ------------------------------------------------------------------------------
fix_dpkg() {
  section "Reparación de dpkg y dependencias"
  if [[ $NEEDS_DPKG_CONFIGURE -eq 1 || $NEEDS_FIX_BROKEN -eq 1 ]]; then
    if [[ $DRY_RUN -eq 1 ]]; then
      add_planned "Ejecutar dpkg --configure -a"
    else
      info "Ejecutando dpkg --configure -a..."
      if DEBIAN_FRONTEND=noninteractive dpkg --configure -a; then
        add_fix "dpkg --configure -a completado"
      else
        warn "dpkg --configure -a devolvió errores; revisa el log."
      fi
    fi
  fi

  if [[ $NEEDS_FIX_BROKEN -eq 1 ]]; then
    if confirm "¿Ejecutar apt-get --fix-broken install para reparar dependencias?"; then
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Ejecutar apt-get --fix-broken install -y"
      else
        info "Ejecutando apt-get --fix-broken install..."
        if DEBIAN_FRONTEND=noninteractive apt-get --fix-broken install -y; then
          add_fix "Dependencias rotas reparadas"
        else
          warn "apt-get --fix-broken install no pudo reparar todo."
        fi
      fi
    fi
  fi
}

fix_lists_and_cache() {
  section "Listas y caché de APT"
  local partial
  for partial in /var/lib/apt/lists/partial /var/cache/apt/archives/partial; do
    [[ -d "$partial" ]] || continue
    local owner mode
    owner="$(stat -c '%U:%G' "$partial" 2>/dev/null || true)"
    mode="$(stat -c '%a' "$partial" 2>/dev/null || true)"
    if [[ "$owner" != "_apt:root" || "$mode" != "700" ]]; then
      add_issue "Permisos incorrectos en $partial ($owner $mode)"
      if [[ $DRY_RUN -eq 1 ]]; then
        add_planned "Ajustar $partial a _apt:root 700"
      elif chown _apt:root "$partial" 2>/dev/null && chmod 700 "$partial" 2>/dev/null; then
        add_fix "Permisos ajustados: $partial (_apt:root 700)"
      fi
    fi
  done

  if [[ $NEEDS_LISTS_CLEAN -eq 1 ]]; then
    add_issue "Listas de APT corruptas o con hash mismatch"
    if [[ $DRY_RUN -eq 1 ]]; then
      add_planned "Limpiar /var/lib/apt/lists y /var/cache/apt/archives/partial"
    else
      find /var/lib/apt/lists -mindepth 1 -maxdepth 1 ! -name lock ! -name partial -exec rm -rf {} + 2>/dev/null || true
      find /var/lib/apt/lists/partial -mindepth 1 -delete 2>/dev/null || true
      find /var/cache/apt/archives/partial -mindepth 1 -delete 2>/dev/null || true
      apt-get clean >/dev/null 2>&1 || true
      add_fix "Listas y caché de APT limpiadas"
    fi
  fi
}

fix_ca_certificates() {
  [[ $NEEDS_CA_FIX -eq 1 ]] || return 0
  section "Certificados TLS"
  add_issue "Falló la verificación de certificados TLS"
  if confirm "¿Reinstalar ca-certificates y actualizar el almacén TLS?"; then
    if [[ $DRY_RUN -eq 1 ]]; then
      add_planned "Reinstalar ca-certificates y ejecutar update-ca-certificates --fresh"
    else
      if DEBIAN_FRONTEND=noninteractive apt-get install --reinstall -y ca-certificates >/dev/null 2>&1; then
        update-ca-certificates --fresh >/dev/null 2>&1 || true
        add_fix "ca-certificates reinstalado y almacén TLS actualizado"
      else
        warn "No se pudo reinstalar ca-certificates."
      fi
    fi
  fi
}
# ------------------------------------------------------------------------------
# Actualización de índices y análisis de errores
# ------------------------------------------------------------------------------
run_update_isolated() {
  local tag="$1"
  local out="$WORKDIR/apt-update-$tag.out"
  local lists="$WORKDIR/lists-$tag"
  local cache="$WORKDIR/cache-$tag"
  mkdir -p "$lists/partial" "$cache/archives/partial"

  local -a cmd=(
    apt-get update
    -o "Dir::State::Lists=$lists"
    -o "Dir::Cache=$cache"
    -o "Debug::NoLocking=1"
    -o "Acquire::Retries=1"
    -o "Acquire::http::Timeout=20"
    -o "Acquire::https::Timeout=20"
    -o "APT::Get::List-Cleanup=0"
  )
  [[ $EUID -eq 0 ]] && cmd+=(-o "APT::Sandbox::User=root")
  LC_ALL=C "${cmd[@]}" >"$out" 2>&1 || true
  printf '%s\n' "$out"
}

run_update_system() {
  local out="$WORKDIR/apt-update-final.out"
  LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get update \
    -o "Acquire::Retries=2" \
    -o "Acquire::http::Timeout=20" \
    -o "Acquire::https::Timeout=20" >"$out" 2>&1 || true
  printf '%s\n' "$out"
}

show_update_errors() {
  local out="$1"
  cat "$out" >>"$LOG_FILE" 2>/dev/null || true
  if [[ $VERBOSE -eq 1 ]]; then
    cat "$out"
  else
    grep -E '^(W|E):' "$out" 2>/dev/null || true
  fi
}

set_list_arch() {
  local file="$1" line="$2" arch="$3"
  if [[ $DRY_RUN -eq 1 ]]; then
    add_planned "Añadir arch=$arch en $file:$line"
    return 0
  fi
  local current
  current="$(sed -n "${line}p" "$file")"
  if [[ "$current" == *"arch="* ]]; then
    sed -i "${line}s#arch=[^] ]*#arch=${arch}#" "$file"
  elif [[ "$current" == *"["* ]]; then
    sed -i "${line}s#\[#[arch=${arch} #" "$file"
  else
    sed -i "${line}s#^\([[:space:]]*deb\(-src\)\?[[:space:]]\+\)#\1[arch=${arch}] #" "$file"
  fi
  add_fix "Arquitectura $arch añadida en $file:$line"
}

set_entry_arch() {
  local i="$1" arch="$2"
  if [[ "${ENTRY_FILE[i]}" == *.sources ]]; then
    deb822_set_field "${ENTRY_FILE[i]}" "${ENTRY_STANZA[i]}" "Architectures" "$arch"
  else
    set_list_arch "${ENTRY_FILE[i]}" "${ENTRY_LINE[i]}" "$arch"
  fi
  ENTRY_ARCH[i]="$arch"
}

handle_gpg_error() {
  local line="$1"
  local kind keyid
  kind="$(printf '%s' "$line" | grep -oE '(NO_PUBKEY|EXPKEYSIG|BADSIG|KEYEXPIRED)' | head -1 || true)"
  keyid="$(printf '%s' "$line" | grep -oE '(NO_PUBKEY|EXPKEYSIG|BADSIG|KEYEXPIRED)[[:space:]]+[0-9A-Fa-f]{8,40}' | awk '{print $2}' | head -1 || true)"
  [[ -z "$kind" || -z "$keyid" ]] && return 0

  local url suite idx target tmp
  read -r url suite < <(extract_url_suite "$line")
  idx="$(find_entry_index "$url" "$suite")"
  if (( idx >= 0 )); then
    add_issue "Clave GPG $kind $keyid requerida por $(entry_label "$idx")"
  else
    add_issue "Clave GPG $kind $keyid requerida por un repositorio no identificado"
  fi

  if [[ "$kind" == "BADSIG" ]]; then
    target="$KEYRINGS_DIR/repara-apt-$(slug_from_uri "${url:-unknown}")-${keyid}.gpg"
  elif (( idx >= 0 )); then
    target="${ENTRY_SIGNEDBY[idx]}"
    if [[ "$target" == -----BEGIN* ]]; then target=""; fi
    target="${target%%[[:space:]]*}"
    [[ "$target" == "file:"* ]] && target="${target#file:}"
    if [[ -z "$target" || "$target" == "$APT_ETC/trusted.gpg" ]]; then
      target="$KEYRINGS_DIR/repara-apt-$(slug_from_uri "${ENTRY_URI[idx]}")-${keyid}.gpg"
    fi
  else
    target="$TRUSTED_DIR/repara-apt-${keyid}.gpg"
  fi

  tmp="$WORKDIR/key-${keyid}.gpg"
  if ! fetch_key_to_file "$keyid" "$tmp"; then
    if is_official_uri "$url"; then
      reinstall_ubuntu_keyring
      KEY_FIXED["$(norm_uri "$url")|$suite"]=1
    else
      warn "No se pudo descargar la clave $keyid desde keyserver.ubuntu.com."
    fi
    return 0
  fi

  local installed=0
  if [[ "$kind" == "BADSIG" ]]; then
    write_key_file "$tmp" "$target" && installed=1
  elif [[ -e "$target" ]]; then
    merge_key_into_keyring "$target" "$tmp" && installed=1
  else
    write_key_file "$tmp" "$target" && installed=1
  fi
  if [[ $installed -eq 0 ]]; then
    warn "No se pudo instalar/actualizar la clave $keyid en $target."
    return 0
  fi

  if (( idx >= 0 )); then
    if [[ "${ENTRY_SIGNEDBY[idx]}" == -----BEGIN* || -z "${ENTRY_SIGNEDBY[idx]}" || "${ENTRY_SIGNEDBY[idx]}" != "$target" ]]; then
      set_entry_signed_by "$idx" "$target"
    fi
  fi

  if [[ $HAVE_GPG -eq 1 && -e "$target" ]] && keyring_expired "$target"; then
    add_issue "La clave $keyid sigue caducada tras refrescarla"
    warn "La clave $keyid sigue caducada. El repositorio puede fallar hasta que el proveedor la renueve."
    if (( idx >= 0 )) && [[ $FORCE -eq 1 ]] && confirm "¿Desactivar $(entry_label "$idx")?"; then
      disable_entry "$idx" "clave $keyid caducada"
    fi
  fi

  KEY_FIXED["$(norm_uri "$url")|$suite"]=1
}

handle_repo_error() {
  local line="$1"
  local url suite idx key
  read -r url suite < <(extract_url_suite "$line")
  if [[ -z "$url" ]]; then
    warn "No se pudo identificar la URL del error: $line"
    return 0
  fi
  idx="$(find_entry_index "$url" "$suite")"
  if (( idx < 0 )); then
    debug "Error de repo sin entrada asociada: $line"
    return 0
  fi
  key="$(norm_uri "$url")|$suite"
  [[ -n "${KEY_FIXED[$key]:-}" ]] && return 0

  local reason="error de APT"
  case "$line" in
    *"doesn't support architecture"*) reason="arquitectura no soportada" ;;
    *"Release file expired"*|*"is expired"*) reason="Release caducado" ;;
    *"404"*|*"does not have a Release file"*|*"Failed to fetch"*) reason="404/Release inexistente" ;;
    *"is not signed"*) reason="repositorio sin firmar" ;;
  esac

  if [[ -n "${REPO_ERROR_SEEN[$key|$reason]:-}" ]]; then
    return 0
  fi
  REPO_ERROR_SEEN["$key|$reason"]=1
  add_issue "Error de repositorio en $(entry_label "$idx"): $reason"

  if [[ "$reason" == "arquitectura no soportada" ]]; then
    if [[ $FIX_ARCH -eq 1 ]]; then
      if confirm "¿Añadir arch=amd64 a $(entry_label "$idx")?"; then
        set_entry_arch "$idx" "amd64"
      fi
    else
      warn "Usa --fix-arch para añadir arch=amd64 a $(entry_label "$idx")."
    fi
    return 0
  fi

  if [[ "$reason" == "404/Release inexistente" ]]; then
    if try_fix_suite_for_entry "$idx"; then
      return 0
    fi
  fi

  if [[ "$reason" == "Release caducado" ]]; then
    check_clock
    warn "El Release de $(entry_label "$idx") está caducado. Comprueba la hora y contacta con el proveedor."
  fi

  if is_official_uri "${ENTRY_URI[idx]}"; then
    warn "Repositorio oficial de Ubuntu con error ($reason). No se desactiva automáticamente."
    return 0
  fi

  if [[ $FORCE -eq 1 ]] || [[ $ASSUME_YES -eq 1 ]] || [[ $DRY_RUN -eq 1 ]]; then
    if confirm "¿Desactivar el repositorio $(entry_label "$idx") ($reason)?"; then
      disable_entry "$idx" "$reason"
    fi
  else
    warn "Repositorio roto: $(entry_label "$idx") ($reason). Usa --force para desactivarlo."
  fi
}

analyze_update_output() {
  local out="$1" line
  while IFS= read -r line; do
    case "$line" in
      *NO_PUBKEY*|*EXPKEYSIG*|*BADSIG*|*KEYEXPIRED*)
        handle_gpg_error "$line"
        continue
        ;;
    esac

    case "$line" in
      *"Hash Sum mismatch"*)
        NEEDS_LISTS_CLEAN=1
        add_issue "Hash Sum mismatch en los índices de APT"
        ;;
      *"Certificate verification failed"*|*"certificate verification failed"*)
        NEEDS_CA_FIX=1
        ;;
      *"Temporary failure resolving"*|*"Could not resolve"*)
        NETWORK_DNS_FAIL=1
        add_issue "Fallo de resolución DNS durante apt-get update"
        ;;
      *"Could not get lock"*|*"Unable to acquire the dpkg frontend lock"*)
        add_issue "Bloqueo de APT/dpkg durante la actualización"
        ;;
      *"dpkg was interrupted"*)
        NEEDS_DPKG_CONFIGURE=1
        add_issue "dpkg fue interrumpido"
        ;;
      *"unmet dependencies"*)
        NEEDS_FIX_BROKEN=1
        add_issue "Dependencias incumplidas detectadas por APT"
        ;;
      *"Sub-process /usr/bin/dpkg returned an error code"*)
        NEEDS_DPKG_CONFIGURE=1
        add_issue "dpkg devolvió un error al procesar paquetes"
        ;;
      *"Unable to parse package file"*|*"could not be parsed"*)
        NEEDS_LISTS_CLEAN=1
        add_issue "Archivo de índices de APT corrupto"
        ;;
      *"Conflicting values set for option Signed-By"*)
        NEEDS_DEDUPE=1
        add_issue "Valores Signed-By en conflicto (fuentes duplicadas)"
        ;;
      *"is not signed"*|*"does not have a Release file"*|*"404"*|*"Failed to fetch"*|*"Release file expired"*|*"is expired"*|*"doesn't support architecture"*)
        handle_repo_error "$line"
        ;;
      E:*)
        add_issue "APT reporta: $line"
        ;;
      W:*)
        debug "APT aviso: $line"
        ;;
    esac
  done <"$out"
}

# ------------------------------------------------------------------------------
# Verificación final y resumen
# ------------------------------------------------------------------------------
REMAINING_ERRORS=0

final_verification() {
  [[ $DRY_RUN -eq 1 ]] && return 0
  section "Verificación final"
  local out
  out="$(run_update_system)"
  show_update_errors "$out"
  REMAINING_ERRORS="$(grep -cE '^E:' "$out" 2>/dev/null || true)"
  [[ -z "$REMAINING_ERRORS" ]] && REMAINING_ERRORS=0

  if [[ $EUID -eq 0 ]]; then
    local check_out
    check_out="$(apt-get check 2>&1 || true)"
    if [[ -n "$check_out" ]]; then
      warn "apt-get check sigue reportando problemas:"
      printf '%s\n' "$check_out" | tail -20 >&2
      REMAINING_ERRORS=$((REMAINING_ERRORS + 1))
    else
      ok "apt-get check final correcto."
    fi
    local audit
    audit="$(dpkg --audit 2>&1 || true)"
    if [[ -n "$audit" ]]; then
      warn "dpkg --audit sigue reportando problemas:"
      printf '%s\n' "$audit" | tail -20 >&2
      REMAINING_ERRORS=$((REMAINING_ERRORS + 1))
    else
      ok "dpkg --audit final correcto."
    fi
  fi
}

summary() {
  section "Resumen"
  printf '  Incidencias detectadas : %s\n' "$COUNT_ISSUES"
  printf '  Reparaciones aplicadas : %s\n' "$COUNT_FIXES"
  if [[ $DRY_RUN -eq 1 ]]; then
    printf '  Reparaciones previstas : %s\n' "$COUNT_PLANNED"
  fi
  printf '  Advertencias           : %s\n' "$COUNT_WARN"
  [[ -n "$BACKUP_DIR" ]] && printf '  Copia de seguridad     : %s\n' "$BACKUP_DIR"
  printf '  Registro               : %s\n' "$LOG_FILE"
  if [[ $NETWORK_DNS_FAIL -eq 1 ]]; then
    printf '  %s\n' "${C_YELLOW}Hay fallos de DNS: revisa la red antes de reintentar.${C_RESET}"
  fi

  if [[ $DRY_RUN -eq 1 ]]; then
    printf '\n%s\n' "${C_YELLOW}Simulación: no se ha modificado el sistema.${C_RESET}"
    return 0
  fi

  if (( REMAINING_ERRORS > 0 )); then
    printf '\n%s\n' "${C_RED}Quedan $REMAINING_ERRORS error(es) sin resolver. Revisa $LOG_FILE.${C_RESET}"
    return 1
  fi
  printf '\n%s\n' "${C_GREEN}Todo correcto: no quedan errores críticos de APT.${C_RESET}"
  return 0
}

banner() {
  [[ $QUIET -eq 1 ]] && return 0
  printf '%b\n' "${C_BOLD}${C_CYAN}"
  cat <<'EOF'
  ┌─────────────────────────────────────────────────────────────┐
  │  repara-apt's 4000                                          │
  │  Detector y reparador de errores de APT y repos de Ubuntu   │
  └─────────────────────────────────────────────────────────────┘
EOF
  printf '%b\n' "${C_RESET}"
  printf '  Versión %s · %s (%s)\n' "$SCRIPT_VERSION" "$OS_ID" "$OS_CODENAME"
  [[ $DRY_RUN -eq 1 ]] && printf '  %bMODO SIMULACIÓN: no se modificará nada.%b\n' "$C_YELLOW" "$C_RESET"
}

# ------------------------------------------------------------------------------
# Main
# ------------------------------------------------------------------------------
main() {
  parse_args "$@"
  init
  require_root
  detect_os
  banner
  backup_state
  check_tools
  check_disk_space
  check_clock
  check_network
  check_locks
  check_dpkg_state
  parse_sources
  check_source_files
  check_signed_by_paths
  dedupe_sources
  check_suites
  ensure_ubuntu_sources

  section "Diagnóstico de apt-get update"
  local before
  before="$(run_update_isolated before)"
  show_update_errors "$before"
  analyze_update_output "$before"

  fix_dpkg
  fix_lists_and_cache
  fix_ca_certificates

  if [[ $NEEDS_DEDUPE -eq 1 ]]; then
    dedupe_sources
  fi

  final_verification

  if summary; then
    exit 0
  else
    exit 1
  fi
}

main "$@"

