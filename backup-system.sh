#!/usr/bin/env bash
# Backup root/system con Restic local + cloud. NO es necesario para usuario.
# Ejecutar con sudo. Separado de backup.sh para no romper systemd user por permisos.
#
# Uso:
#   sudo RESTIC_PASSWORD_FILE=/home/santiago/.config/restic/password bash backup-system.sh
#
# Incluye sistema, paquetes, Flatpak root, Docker root, redes, fuentes, iconos, temas.
# No incluye /home ni /mnt ni /tmp; eso ya lo hace backup.sh.

set -Eeuo pipefail

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    printf 'ERROR: ejecuta con sudo.\n' >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_USER="${SUDO_USER:-santiago}"
HOME_DIR="$(getent passwd "$HOME_USER" | cut -d: -f6)"
HOME_DIR="${HOME_DIR:-/home/santiago}"

BACKUP_ROOT="${BACKUP_ROOT:-${HOME_DIR}/Documentos/Backups}"
LOCAL_REPO="${LOCAL_REPO:-${BACKUP_ROOT}/restic-system}"
RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
RCLONE_REMOTE_PATH="${RCLONE_REMOTE_PATH:-Personal/HP G7 PC Mint/Copias de seguridad/restic-system}"
CLOUD_REPO="${CLOUD_REPO:-rclone:${RCLONE_REMOTE}:${RCLONE_REMOTE_PATH}}"

RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-${HOME_DIR}/.config/restic/password}"
export RESTIC_PASSWORD_FILE
export RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/root/.cache/restic}"
export RESTIC_COMPRESSION="${RESTIC_COMPRESSION:-auto}"
export RCLONE_CONFIG="${RCLONE_CONFIG:-${HOME_DIR}/.config/rclone/rclone.conf}"

SKIP_LOCAL="${SKIP_LOCAL:-0}"
SKIP_CLOUD="${SKIP_CLOUD:-0}"
RETENTION_LAST="${RETENTION_LAST:-1}"
RETENTION_WEEKLY="${RETENTION_WEEKLY:-4}"
RETENTION_MONTHLY="${RETENTION_MONTHLY:-16}"

STAGING_DIR="${STAGING_DIR:-/root/restic-staging-system}"
EXCLUDES_FILE="${EXCLUDES_FILE:-${SCRIPT_DIR}/excludes-system.txt}"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

command -v restic >/dev/null 2>&1 || die "restic no está instalado."
command -v flock >/dev/null 2>&1 || die "flock no está disponible."
[[ -f "$RESTIC_PASSWORD_FILE" ]] || die "No existe RESTIC_PASSWORD_FILE."
[[ -f "$EXCLUDES_FILE" ]] || die "No existe $EXCLUDES_FILE."

umask 077
mkdir -p "$LOCAL_REPO" "$STAGING_DIR" "$RESTIC_CACHE_DIR"

# Evitar dos backups de sistema simultáneos.
exec 9>"${LOCK_FILE:-/run/restic-system-backup.lock}"
if ! flock -n 9; then
    log "Ya hay un backup de sistema en curso; saliendo."
    exit 0
fi

# Listas de sistema/paquetes para reconstrucción.
mkdir -p "$STAGING_DIR/programas"
"$SCRIPT_DIR/backup-programas.sh" "$STAGING_DIR/programas" || true

SOURCES=(
    /etc
    /usr/local
    /opt
    /var/lib/dpkg
    /var/lib/apt
    /var/lib/flatpak
    /var/lib/docker
    /var/lib/containerd
    /var/spool/cron
    /var/backups
    /root
    /etc/NetworkManager
    /etc/netplan
    /etc/network
    /etc/systemd
    /etc/fonts
    /usr/share/fonts
    /usr/share/icons
    /usr/share/themes
    "$STAGING_DIR/programas"
)

# Omitir inexistentes y fuentes ya contenidas en otra (/etc ya cubre /etc/NetworkManager, /etc/apt, etc.).
FILTERED_SOURCES=()
for p in "${SOURCES[@]}"; do
    if [[ ! -e "$p" ]]; then
        log "Omitiendo inexistente: $p"
        continue
    fi
    nested=0
    for q in "${SOURCES[@]}"; do
        [[ "$p" == "$q" ]] && continue
        if [[ "$p" == "$q"/* && -e "$q" ]]; then nested=1; break; fi
    done
    [[ "$nested" -eq 0 ]] && FILTERED_SOURCES+=("$p")
done

ensure_repo() {
    local repo="$1"
    if restic -r "$repo" snapshots >/dev/null 2>&1; then
        return 0
    fi
    restic -r "$repo" init
}

restic_backup_to() {
    local repo="$1" rc=0
    restic -r "$repo" backup \
        --exclude-file="$EXCLUDES_FILE" \
        --tag "system" \
        --tag "root" \
        --host "$(hostname)" \
        -- "${FILTERED_SOURCES[@]}" || rc=$?
    # Código 3 = snapshot creado pero con archivos ilegibles/cambiantes (normal en /var/lib/docker).
    if [[ "$rc" -eq 3 ]]; then
        log "AVISO: restic terminó con código 3; el snapshot se creó."
        return 0
    fi
    return "$rc"
}

apply_retention_to() {
    local repo="$1"
    restic -r "$repo" forget \
        --keep-last "$RETENTION_LAST" \
        --keep-weekly "$RETENTION_WEEKLY" \
        --keep-monthly "$RETENTION_MONTHLY" \
        --prune || return 1
    restic -r "$repo" check || return 1
}

FAILED=()

backup_target() {
    local repo="$1"
    ensure_repo "$repo" || return 1
    restic_backup_to "$repo" || return 1
    apply_retention_to "$repo" || return 1
}

if [[ "$SKIP_LOCAL" != "1" ]]; then
    log "=== Backup system local: $LOCAL_REPO ==="
    ( backup_target "$LOCAL_REPO" ) || FAILED+=("local")
fi

if [[ "$SKIP_CLOUD" != "1" ]]; then
    if command -v rclone >/dev/null 2>&1 && rclone listremotes 2>/dev/null | grep -qx "${RCLONE_REMOTE}:"; then
        log "=== Backup system cloud: $CLOUD_REPO ==="
        ( backup_target "$CLOUD_REPO" ) || FAILED+=("cloud")
    else
        log "ERROR: no existe remote rclone '${RCLONE_REMOTE}' (o rclone no está instalado)." >&2
        FAILED+=("cloud")
    fi
fi

if [[ "${#FAILED[@]}" -gt 0 ]]; then
    die "Backup system con errores en: ${FAILED[*]}"
fi

log "Backup system terminado."
