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

BACKUP_ROOT="${BACKUP_ROOT:-/home/santiago/Documentos/Backups}"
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
[[ -f "$RESTIC_PASSWORD_FILE" ]] || die "No existe RESTIC_PASSWORD_FILE."
[[ -f "$EXCLUDES_FILE" ]] || die "No existe $EXCLUDES_FILE."

mkdir -p "$LOCAL_REPO" "$STAGING_DIR" "$RESTIC_CACHE_DIR"
umask 077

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

# Incluir lista APT fuentes si el staging lo requiere. /etc ya cubre /etc/apt.
FILTERED_SOURCES=()
for p in "${SOURCES[@]}"; do
    if [[ -e "$p" ]]; then
        FILTERED_SOURCES+=("$p")
    else
        log "Omitiendo inexistente: $p"
    fi
done

ensure_repo() {
    local repo="$1"
    if restic -r "$repo" snapshots >/dev/null 2>&1; then
        return 0
    fi
    restic -r "$repo" init
}

restic_backup_to() {
    local repo="$1"
    restic -r "$repo" backup \
        --exclude-file="$EXCLUDES_FILE" \
        --tag "system" \
        --tag "root" \
        --host "$(hostname)" \
        -- "${FILTERED_SOURCES[@]}"
}

apply_retention_to() {
    local repo="$1"
    restic -r "$repo" forget \
        --keep-last "$RETENTION_LAST" \
        --keep-weekly "$RETENTION_WEEKLY" \
        --keep-monthly "$RETENTION_MONTHLY" \
        --prune
    restic -r "$repo" check
}

if [[ "$SKIP_LOCAL" != "1" ]]; then
    ensure_repo "$LOCAL_REPO"
    restic_backup_to "$LOCAL_REPO"
    apply_retention_to "$LOCAL_REPO"
fi

if [[ "$SKIP_CLOUD" != "1" ]]; then
    if command -v rclone >/dev/null 2>&1 && rclone listremotes 2>/dev/null | grep -qx "${RCLONE_REMOTE}:"; then
        ensure_repo "$CLOUD_REPO"
        restic_backup_to "$CLOUD_REPO"
        apply_retention_to "$CLOUD_REPO"
    else
        die "No existe remote rclone '${RCLONE_REMOTE}'."
    fi
fi

log "Backup system terminado."
