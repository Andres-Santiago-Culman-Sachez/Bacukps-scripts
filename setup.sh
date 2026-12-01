#!/usr/bin/env bash
# Setup idempotente de Restic + rclone Drive + systemd user timers.
# No configura OAuth de Google Drive; eso se hace una vez con `rclone config`.
#
# Uso:
#   bash setup.sh
#
# Variables:
#   RCLONE_REMOTE=gdrive
#   RCLONE_REMOTE_PATH=Personal/HP G7 PC Mint/Copias de seguridad/restic
#   LOCAL_REPO=/home/santiago/Documentos/Backups/restic
#   INSTALL_SYSTEM=1        # requiere sudo; crear backup root/systemd separado

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${HOME:-/home/santiago}"

BACKUP_ROOT="${BACKUP_ROOT:-${HOME_DIR}/Documentos/Backups}"
LOCAL_REPO="${LOCAL_REPO:-${BACKUP_ROOT}/restic}"
LOCAL_SYSTEM_REPO="${LOCAL_SYSTEM_REPO:-${BACKUP_ROOT}/restic-system}"
RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
RCLONE_REMOTE_PATH="${RCLONE_REMOTE_PATH:-Personal/HP G7 PC Mint/Copias de seguridad/restic}"
CLOUD_REPO="${CLOUD_REPO:-rclone:${RCLONE_REMOTE}:${RCLONE_REMOTE_PATH}}"
CLOUD_SYSTEM_REPO="${CLOUD_SYSTEM_REPO:-rclone:${RCLONE_REMOTE}:Personal/HP G7 PC Mint/Copias de seguridad/restic-system}"

export BACKUP_ROOT LOCAL_REPO LOCAL_SYSTEM_REPO
export RCLONE_REMOTE RCLONE_REMOTE_PATH CLOUD_REPO CLOUD_SYSTEM_REPO

RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-${HOME_DIR}/.config/restic/password}"
RCLONE_CONFIG="${RCLONE_CONFIG:-${HOME_DIR}/.config/rclone/rclone.conf}"
INSTALL_SYSTEM="${INSTALL_SYSTEM:-0}"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

need_sudo() {
    if command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        "$@"
    fi
}

if ! command -v restic >/dev/null 2>&1 || ! command -v rclone >/dev/null 2>&1; then
    log "Instalando restic y rclone con APT."
    need_sudo apt-get update
    # --no-install-recommends evita `sphinx-rtd-theme-common` innecesario.
    # --fix-missing reintenta paquetes omitidos tras fallos temporales de red.
    need_sudo apt-get install -y --no-install-recommends --fix-missing restic rclone
fi

command -v restic >/dev/null 2>&1 || { log "ERROR: restic no se pudo instalar." >&2; exit 1; }
command -v rclone >/dev/null 2>&1 || { log "ERROR: rclone no se pudo instalar." >&2; exit 1; }
command -v flock >/dev/null 2>&1 || { log "ERROR: flock no está disponible." >&2; exit 1; }

# Destino local en ~/Documentos/Backups. No usa /mnt/backup.
# NOTA: está en el mismo disco que los datos; cloud sigue siendo importante.
mkdir -p "$BACKUP_ROOT" "$LOCAL_REPO" "$BACKUP_ROOT/staging" "$BACKUP_ROOT/restore-tests"

# Password Restic. Nunca se imprime.
mkdir -p "$(dirname "$RESTIC_PASSWORD_FILE")" "$(dirname "$RCLONE_CONFIG")"
if [[ ! -f "$RESTIC_PASSWORD_FILE" ]]; then
    # Subshell: el umask restrictivo no debe afectar al resto del script.
    (
        umask 077
        if command -v openssl >/dev/null 2>&1; then
            openssl rand -base64 48 > "$RESTIC_PASSWORD_FILE"
        else
            head -c 48 /dev/urandom | base64 -w0 > "$RESTIC_PASSWORD_FILE"
        fi
    )
    log "Creada clave Restic en $RESTIC_PASSWORD_FILE (no se muestra)."
fi
[[ -s "$RESTIC_PASSWORD_FILE" ]] || { log "ERROR: la clave Restic está vacía: $RESTIC_PASSWORD_FILE" >&2; exit 1; }
chmod 600 "$RESTIC_PASSWORD_FILE"
chmod 700 "$(dirname "$RESTIC_PASSWORD_FILE")" 2>/dev/null || true

export RESTIC_PASSWORD_FILE
export RCLONE_CONFIG

# Repositorio local.
if ! restic -r "$LOCAL_REPO" snapshots >/dev/null 2>&1; then
    log "Inicializando repositorio local: $LOCAL_REPO"
    restic -r "$LOCAL_REPO" init
fi

# Repositorio cloud. Requiere remote rclone ya configurado.
if rclone listremotes 2>/dev/null | grep -qx "${RCLONE_REMOTE}:"; then
    if ! restic -r "$CLOUD_REPO" snapshots >/dev/null 2>&1; then
        log "Inicializando repositorio cloud: $CLOUD_REPO"
        restic -r "$CLOUD_REPO" init
    fi
else
    log "AVISO: no existe remote rclone '${RCLONE_REMOTE}'."
    log "Ejecuta: rclone config"
    log "Para Google Drive:"
    log "  name=${RCLONE_REMOTE}"
    log "  type=drive"
    log "  scope=drive"
    log "  client_id/client_secret=recomendado crear OAuth propio"
    log "  token=OAuth interactivo"
    log "Luego vuelve a ejecutar setup.sh."
fi

# Scripts ejecutables.
chmod +x "$SCRIPT_DIR"/*.sh

# Timers systemd user.
"$SCRIPT_DIR/install-systemd.sh"

if [[ "$INSTALL_SYSTEM" == "1" ]]; then
    if [[ ! -x "$SCRIPT_DIR/backup-system.sh" ]]; then
        log "ERROR: no se encuentra backup-system.sh." >&2
        exit 1
    fi
    log "Instalando backup systemd root. Requiere sudo."
    "$SCRIPT_DIR/install-systemd.sh" --system
fi

log "Setup listo."
log "Clave Restic: $RESTIC_PASSWORD_FILE (haz una copia segura fuera de este PC; sin ella no se puede descifrar)."
log "Rclone config: $RCLONE_CONFIG"
log "Local repo: $LOCAL_REPO"
log "Cloud repo: $CLOUD_REPO"
