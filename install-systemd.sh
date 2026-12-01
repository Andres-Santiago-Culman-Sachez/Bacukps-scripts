#!/usr/bin/env bash
# Instala systemd user timers para backup diario + pruebas semanales.
# No requiere root. Requiere systemd user.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${HOME:-/home/santiago}"
UNIT_DIR="${HOME_DIR}/.config/systemd/user"
SCRIPTS_DIR="$SCRIPT_DIR"

BACKUP_ROOT="${BACKUP_ROOT:-/home/santiago/Documentos/Backups}"
LOCAL_REPO="${LOCAL_REPO:-${BACKUP_ROOT}/restic}"
RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
RCLONE_REMOTE_PATH="${RCLONE_REMOTE_PATH:-Personal/HP G7 PC Mint/Copias de seguridad/restic}"
CLOUD_REPO="${CLOUD_REPO:-rclone:${RCLONE_REMOTE}:${RCLONE_REMOTE_PATH}}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-${HOME_DIR}/.config/restic/password}"
RCLONE_CONFIG="${RCLONE_CONFIG:-${HOME_DIR}/.config/rclone/rclone.conf}"

mkdir -p "$UNIT_DIR"

# systemd no expande ~ en todas las directivas; usar rutas absolutas.
SCRIPTS_DIR_ESC="${SCRIPTS_DIR// /\\x20}"
HOME_DIR_ESC="${HOME_DIR// /\\x20}"

# Copiar unidades plantilla y adaptar rutas. En Linux Mint, espacios en rutas se escapan \x20.
for unit in \
    restic-backup.service restic-backup.timer \
    restic-restore-test-local.service restic-restore-test-local.timer \
    restic-restore-test-cloud.service restic-restore-test-cloud.timer; do
    src="$SCRIPT_DIR/systemd/$unit"
    dst="$UNIT_DIR/$unit"
    sed \
        -e "s|@SCRIPTS_DIR@|$SCRIPTS_DIR_ESC|g" \
        -e "s|@HOME@|$HOME_DIR_ESC|g" \
        -e "s|@BACKUP_ROOT@|$BACKUP_ROOT|g" \
        -e "s|@LOCAL_REPO@|$LOCAL_REPO|g" \
        -e "s|@CLOUD_REPO@|$CLOUD_REPO|g" \
        -e "s|@RCLONE_REMOTE@|$RCLONE_REMOTE|g" \
        -e "s|@RCLONE_REMOTE_PATH@|$RCLONE_REMOTE_PATH|g" \
        -e "s|@RESTIC_PASSWORD_FILE@|$RESTIC_PASSWORD_FILE|g" \
        -e "s|@RCLONE_CONFIG@|$RCLONE_CONFIG|g" \
        "$src" > "$dst"
done

systemctl --user daemon-reload
systemctl --user enable --now restic-backup.timer
systemctl --user enable --now restic-restore-test-local.timer
systemctl --user enable --now restic-restore-test-cloud.timer

# Para que corra sin sesión gráfica/inicio de sesión:
if command -v loginctl >/dev/null 2>&1; then
    loginctl enable-linger "${USER:-santiago}" 2>/dev/null || true
fi

printf 'Timers instalados en %s\n' "$UNIT_DIR"
systemctl --user list-timers 'restic-*' || true
