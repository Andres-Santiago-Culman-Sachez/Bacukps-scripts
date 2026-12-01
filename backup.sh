#!/usr/bin/env bash
# Backup diario versionado con Restic en local + cloud (rclone Drive).
# Uso:
#   backup.sh
#
# Variables de entorno principales:
#   LOCAL_REPO=/home/santiago/Documentos/Backups/restic
#   CLOUD_REPO=rclone:gdrive:Personal/HP G7 PC Mint/Copias de seguridad/restic
#   RCLONE_REMOTE=gdrive
#   RCLONE_REMOTE_PATH=Personal/HP G7 PC Mint/Copias de seguridad/restic
#   RESTIC_PASSWORD_FILE=$HOME/.config/restic/password
#   SKIP_CLOUD=1                 # solo local
#   SKIP_LOCAL=1                 # solo cloud (no recomendado)
#   BACKUP_TOOLCHAINS=1          # incluir ~/.cargo, ~/.rustup, ~/.nvm, pnpm, pipx
#   BACKUP_FLATPAK=1             # incluir apps/datos Flatpak, no solo listado
#   BACKUP_SYSTEM_ROOT=1         # incluir rutas root si puedes leerlas
#   BACKUP_DOCKER_IMAGES=1       # generar docker images.tar (default)
#   RETENTION_LAST=1
#   RETENTION_WEEKLY=4
#   RETENTION_MONTHLY=16

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${HOME:-/home/santiago}"
STAMP="$(date +%Y-%m-%d-%H%M%S)"

BACKUP_ROOT="${BACKUP_ROOT:-${HOME_DIR}/Documentos/Backups}"
LOCAL_REPO="${LOCAL_REPO:-${BACKUP_ROOT}/restic}"
RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
RCLONE_REMOTE_PATH="${RCLONE_REMOTE_PATH:-Personal/HP G7 PC Mint/Copias de seguridad/restic}"
CLOUD_REPO="${CLOUD_REPO:-rclone:${RCLONE_REMOTE}:${RCLONE_REMOTE_PATH}}"

RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-${HOME_DIR}/.config/restic/password}"
export RESTIC_PASSWORD_FILE
export RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${HOME_DIR}/.cache/restic}"
export RESTIC_COMPRESSION="${RESTIC_COMPRESSION:-auto}"
export RCLONE_CONFIG="${RCLONE_CONFIG:-${HOME_DIR}/.config/rclone/rclone.conf}"

SOURCES_FILE="${SOURCES_FILE:-${SCRIPT_DIR}/sources.txt}"
EXCLUDES_FILE="${EXCLUDES_FILE:-${SCRIPT_DIR}/excludes.txt}"
STAGING_DIR="${STAGING_DIR:-/tmp/restic-staging-${USER:-santiago}}"
PROGRAM_LISTS_DIR="${PROGRAM_LISTS_DIR:-${STAGING_DIR}/programas}"
DOCKER_BACKUP_DIR="${DOCKER_BACKUP_DIR:-${STAGING_DIR}/docker}"
LOCK_FILE="${LOCK_FILE:-/tmp/restic-backup-${USER:-santiago}.lock}"

SKIP_LOCAL="${SKIP_LOCAL:-0}"
SKIP_CLOUD="${SKIP_CLOUD:-0}"
BACKUP_TOOLCHAINS="${BACKUP_TOOLCHAINS:-0}"
BACKUP_FLATPAK="${BACKUP_FLATPAK:-0}"
BACKUP_SYSTEM_ROOT="${BACKUP_SYSTEM_ROOT:-0}"
BACKUP_DOCKER_IMAGES="${BACKUP_DOCKER_IMAGES:-1}"
export BACKUP_DOCKER_IMAGES

RETENTION_LAST="${RETENTION_LAST:-1}"
RETENTION_WEEKLY="${RETENTION_WEEKLY:-4}"
RETENTION_MONTHLY="${RETENTION_MONTHLY:-16}"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

need_cmd() { command -v "$1" >/dev/null 2>&1 || die "No se encuentra '$1' en PATH."; }

restic_repo() {
    local repo="$1"
    shift
    restic -r "$repo" "$@"
}

ensure_repo() {
    local repo="$1"
    if restic_repo "$repo" snapshots >/dev/null 2>&1; then
        return 0
    fi
    log "Inicializando repositorio Restic: $repo"
    restic_repo "$repo" init || return 1
}

ensure_rclone_remote() {
    if ! command -v rclone >/dev/null 2>&1; then
        die "rclone no está instalado. Ejecuta setup.sh o instala rclone."
    fi
    if ! rclone listremotes 2>/dev/null | grep -qx "${RCLONE_REMOTE}:"; then
        die "No existe el remote rclone '${RCLONE_REMOTE}'. Ejecuta: rclone config"
    fi
}

add_source() {
    local p="$1"
    [[ -n "$p" ]] || return 0
    if [[ -e "$p" ]]; then
        SOURCES+=("$p")
    else
        log "AVISO: fuente inexistente, se omite: $p"
    fi
}

read_sources() {
    local line
    SOURCES=()

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        # Quitar espacios al inicio/final (las rutas internas con espacios se conservan).
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        case "$line" in
            ''|'#'*) continue ;;
        esac
        line="${line//\$HOME/$HOME_DIR}"
        line="${line//\~/$HOME_DIR}"
        add_source "$line"
    done < "$SOURCES_FILE"
}

need_cmd restic
need_cmd flock
[[ -f "$RESTIC_PASSWORD_FILE" ]] || die "No existe RESTIC_PASSWORD_FILE: $RESTIC_PASSWORD_FILE"
[[ -f "$SOURCES_FILE" ]] || die "No existe sources file: $SOURCES_FILE"
[[ -f "$EXCLUDES_FILE" ]] || die "No existe excludes file: $EXCLUDES_FILE"

if [[ "$SKIP_LOCAL" == "1" && "$SKIP_CLOUD" == "1" ]]; then
    die "SKIP_LOCAL=1 y SKIP_CLOUD=1: no hay ningún destino."
fi

umask 077
mkdir -p "$RESTIC_CACHE_DIR"
chmod 700 "$RESTIC_CACHE_DIR" 2>/dev/null || true

# Evitar dos backups simultáneos.
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    log "Ya hay un backup en curso; saliendo."
    exit 0
fi

# Staging limpio en cada ejecución: evita respaldar listas/imágenes obsoletas de una corrida anterior.
rm -rf -- "$PROGRAM_LISTS_DIR" "$DOCKER_BACKUP_DIR"
mkdir -p "$PROGRAM_LISTS_DIR" "$DOCKER_BACKUP_DIR"
chmod 700 "$PROGRAM_LISTS_DIR" "$DOCKER_BACKUP_DIR" 2>/dev/null || true

read_sources

# Si se piden toolchains completas, añadirlas. Por defecto solo se guardan listados + config.
if [[ "$BACKUP_TOOLCHAINS" == "1" ]]; then
    add_source "$HOME_DIR/.cargo"
    add_source "$HOME_DIR/.rustup"
    add_source "$HOME_DIR/.nvm"
    add_source "$HOME_DIR/.local/share/pnpm"
    add_source "$HOME_DIR/.local/share/pipx"
    add_source "$HOME_DIR/.m2"
    add_source "$HOME_DIR/.java"
    add_source "$HOME_DIR/.gradle"
fi

if [[ "$BACKUP_FLATPAK" == "1" ]]; then
    add_source "$HOME_DIR/.local/share/flatpak"
    add_source "$HOME_DIR/.var/app"
    add_source "/var/lib/flatpak"
fi

if [[ "$BACKUP_SYSTEM_ROOT" == "1" ]]; then
    add_source "/etc"
    add_source "/usr/local"
    add_source "/opt"
    add_source "/var/lib/dpkg"
    add_source "/var/lib/apt"
    add_source "/var/lib/flatpak"
    add_source "/var/lib/docker"
    add_source "/var/lib/containerd"
    add_source "/root"
fi

# Generar listado de programas instalados. Un fallo aquí no debe impedir el backup de datos.
"$SCRIPT_DIR/backup-programas.sh" "$PROGRAM_LISTS_DIR" \
    || log "AVISO: backup-programas.sh falló; el backup continúa sin listas completas."

# Generar información Docker + imágenes tar si procede.
"$SCRIPT_DIR/backup-docker.sh" "$DOCKER_BACKUP_DIR" \
    || log "AVISO: backup-docker.sh falló; el backup continúa sin datos Docker completos."

SOURCES+=("$PROGRAM_LISTS_DIR" "$DOCKER_BACKUP_DIR")

# Quitar fuentes duplicadas o contenidas en otra fuente (p.ej. ~/.config/nvim dentro de ~/.config).
dedupe_sources() {
    local -a sorted=() out=()
    local p q nested
    while IFS= read -r p; do
        [[ -n "$p" ]] && sorted+=("${p%/}")
    done < <(printf '%s\n' "${SOURCES[@]}" | sort -u)
    for p in "${sorted[@]}"; do
        nested=0
        for q in "${sorted[@]}"; do
            [[ "$p" == "$q" ]] && continue
            if [[ "$p" == "$q"/* ]]; then nested=1; break; fi
        done
        [[ "$nested" -eq 0 ]] && out+=("$p")
    done
    SOURCES=("${out[@]}")
}
dedupe_sources

log "Fuentes a respaldar: ${#SOURCES[@]}"

restic_backup_to() {
    local repo="$1" rc=0
    restic_repo "$repo" backup \
        --exclude-file="$EXCLUDES_FILE" \
        --tag "santiago" \
        --tag "automatico" \
        --host "$(hostname)" \
        -- "${SOURCES[@]}" || rc=$?
    # Código 3 = snapshot creado pero algunos archivos no se pudieron leer (cambiaron/permisos).
    if [[ "$rc" -eq 3 ]]; then
        log "AVISO: restic terminó con código 3 (algunos archivos no se leyeron); el snapshot se creó."
        return 0
    fi
    return "$rc"
}

apply_retention_to() {
    local repo="$1"
    restic_repo "$repo" forget \
        --keep-last "$RETENTION_LAST" \
        --keep-weekly "$RETENTION_WEEKLY" \
        --keep-monthly "$RETENTION_MONTHLY" \
        --prune || return 1
    restic_repo "$repo" check || return 1
}

FAILED=()

backup_local() {
    log "=== Backup local: $LOCAL_REPO ==="
    # `set -e` no actúa dentro de funciones llamadas en una lista `||`: encadenar con return explícito.
    mkdir -p "$LOCAL_REPO" "$STAGING_DIR" || return 1
    ensure_repo "$LOCAL_REPO" || return 1
    restic_backup_to "$LOCAL_REPO" || return 1
    apply_retention_to "$LOCAL_REPO" || return 1
}

backup_cloud() {
    log "=== Backup cloud: $CLOUD_REPO ==="
    ensure_rclone_remote || return 1
    ensure_repo "$CLOUD_REPO" || return 1
    restic_backup_to "$CLOUD_REPO" || return 1
    apply_retention_to "$CLOUD_REPO" || return 1
}

# Cada destino es independiente: si falla uno, el otro se intenta igualmente.
if [[ "$SKIP_LOCAL" != "1" ]]; then
    ( backup_local ) || FAILED+=("local")
else
    log "SKIP_LOCAL=1: omitiendo repositorio local."
fi

if [[ "$SKIP_CLOUD" != "1" ]]; then
    ( backup_cloud ) || FAILED+=("cloud")
else
    log "SKIP_CLOUD=1: omitiendo repositorio cloud."
fi

if [[ "${#FAILED[@]}" -gt 0 ]]; then
    die "Backup con errores en: ${FAILED[*]}. ID ejecución: $STAMP"
fi

log "Backup terminado correctamente. ID ejecución: $STAMP"
