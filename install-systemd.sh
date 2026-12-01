#!/usr/bin/env bash
# Instala systemd user timers para backup diario + pruebas semanales.
# No requiere root para el modo usuario. Requiere systemd user.
#
# Uso:
#   install-systemd.sh            # timers de usuario (backup diario + restore-test semanal)
#   install-systemd.sh --system   # timer root de backup-system.sh (pide sudo)
#
# Las plantillas viven en ./systemd/ (@VARIABLES@ se sustituyen al instalar). Si falta
# alguna (p.ej. el directorio está en .gitignore y no se clonó), se genera una plantilla
# equivalente por defecto, para que una instalación desde cero siga funcionando.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${HOME:-/home/santiago}"
UNIT_DIR="${HOME_DIR}/.config/systemd/user"
SCRIPTS_DIR="$SCRIPT_DIR"

BACKUP_ROOT="${BACKUP_ROOT:-${HOME_DIR}/Documentos/Backups}"
LOCAL_REPO="${LOCAL_REPO:-${BACKUP_ROOT}/restic}"
RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
RCLONE_REMOTE_PATH="${RCLONE_REMOTE_PATH:-Personal/HP G7 PC Mint/Copias de seguridad/restic}"
CLOUD_REPO="${CLOUD_REPO:-rclone:${RCLONE_REMOTE}:${RCLONE_REMOTE_PATH}}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-${HOME_DIR}/.config/restic/password}"
RCLONE_CONFIG="${RCLONE_CONFIG:-${HOME_DIR}/.config/rclone/rclone.conf}"

TMP_DIR="$(mktemp -d /tmp/restic-units.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Escapa un valor para usarlo como reemplazo en sed con delimitador '|'.
esc_sed() { printf '%s' "$1" | sed -e 's/[\\|&]/\\&/g'; }

# systemd no expande ~ ni acepta espacios sin escapar en todas las directivas: usar \x20.
SCRIPTS_DIR_ESC="${SCRIPTS_DIR// /\\x20}"
HOME_DIR_ESC="${HOME_DIR// /\\x20}"

render_unit() {
    local src="$1" dst="$2"
    sed \
        -e "s|@SCRIPTS_DIR@|$(esc_sed "$SCRIPTS_DIR_ESC")|g" \
        -e "s|@HOME@|$(esc_sed "$HOME_DIR_ESC")|g" \
        -e "s|@BACKUP_ROOT@|$(esc_sed "$BACKUP_ROOT")|g" \
        -e "s|@LOCAL_REPO@|$(esc_sed "$LOCAL_REPO")|g" \
        -e "s|@CLOUD_REPO@|$(esc_sed "$CLOUD_REPO")|g" \
        -e "s|@RCLONE_REMOTE@|$(esc_sed "$RCLONE_REMOTE")|g" \
        -e "s|@RCLONE_REMOTE_PATH@|$(esc_sed "$RCLONE_REMOTE_PATH")|g" \
        -e "s|@RESTIC_PASSWORD_FILE@|$(esc_sed "$RESTIC_PASSWORD_FILE")|g" \
        -e "s|@RCLONE_CONFIG@|$(esc_sed "$RCLONE_CONFIG")|g" \
        "$src" > "$dst"
}

# Plantillas por defecto (solo si no existe ./systemd/<unidad>).
write_default_template() {
    local unit="$1" out="$2"
    case "$unit" in
        restic-backup.service)
            cat > "$out" <<'EOF'
[Unit]
Description=Backup Restic (local + cloud)

[Service]
Type=oneshot
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=infinity
Environment="BACKUP_ROOT=@BACKUP_ROOT@"
Environment="LOCAL_REPO=@LOCAL_REPO@"
Environment="CLOUD_REPO=@CLOUD_REPO@"
Environment="RCLONE_REMOTE=@RCLONE_REMOTE@"
Environment="RCLONE_REMOTE_PATH=@RCLONE_REMOTE_PATH@"
Environment="RESTIC_PASSWORD_FILE=@RESTIC_PASSWORD_FILE@"
Environment="RCLONE_CONFIG=@RCLONE_CONFIG@"
ExecStart=/usr/bin/bash "@SCRIPTS_DIR@/backup.sh"
EOF
            ;;
        restic-backup.timer)
            cat > "$out" <<'EOF'
[Unit]
Description=Backup Restic diario 03:00

[Timer]
OnCalendar=*-*-* 03:00:00
Persistent=true
RandomizedDelaySec=5min

[Install]
WantedBy=timers.target
EOF
            ;;
        restic-restore-test-local.service|restic-restore-test-cloud.service)
            local mode="${unit#restic-restore-test-}"; mode="${mode%.service}"
            cat > "$out" <<EOF
[Unit]
Description=Prueba de restauración Restic ($mode)

[Service]
Type=oneshot
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=infinity
Environment="BACKUP_ROOT=@BACKUP_ROOT@"
Environment="LOCAL_REPO=@LOCAL_REPO@"
Environment="CLOUD_REPO=@CLOUD_REPO@"
Environment="RCLONE_REMOTE=@RCLONE_REMOTE@"
Environment="RCLONE_REMOTE_PATH=@RCLONE_REMOTE_PATH@"
Environment="RESTIC_PASSWORD_FILE=@RESTIC_PASSWORD_FILE@"
Environment="RCLONE_CONFIG=@RCLONE_CONFIG@"
ExecStart=/usr/bin/bash "@SCRIPTS_DIR@/restore-test.sh" $mode latest
EOF
            ;;
        restic-restore-test-local.timer)
            cat > "$out" <<'EOF'
[Unit]
Description=Prueba de restauración local (domingo 04:30)

[Timer]
OnCalendar=Sun *-*-* 04:30:00
Persistent=true

[Install]
WantedBy=timers.target
EOF
            ;;
        restic-restore-test-cloud.timer)
            cat > "$out" <<'EOF'
[Unit]
Description=Prueba de restauración cloud (domingo 06:00)

[Timer]
OnCalendar=Sun *-*-* 06:00:00
Persistent=true

[Install]
WantedBy=timers.target
EOF
            ;;
        restic-system-backup.service)
            cat > "$out" <<'EOF'
[Unit]
Description=Backup Restic de sistema (root)

[Service]
Type=oneshot
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=infinity
Environment="BACKUP_ROOT=@BACKUP_ROOT@"
Environment="RCLONE_REMOTE=@RCLONE_REMOTE@"
Environment="RESTIC_PASSWORD_FILE=@RESTIC_PASSWORD_FILE@"
Environment="RCLONE_CONFIG=@RCLONE_CONFIG@"
ExecStart=/usr/bin/bash "@SCRIPTS_DIR@/backup-system.sh"
EOF
            ;;
        restic-system-backup.timer)
            cat > "$out" <<'EOF'
[Unit]
Description=Backup Restic de sistema semanal (domingo 02:00)

[Timer]
OnCalendar=Sun *-*-* 02:00:00
Persistent=true
RandomizedDelaySec=10min

[Install]
WantedBy=timers.target
EOF
            ;;
        *) printf 'ERROR: unidad desconocida: %s\n' "$unit" >&2; return 1 ;;
    esac
}

# Devuelve la ruta de la plantilla a usar (la del repo o una por defecto).
template_for() {
    local unit="$1" subdir="${2:-}" src
    if [[ -n "$subdir" ]]; then
        src="$SCRIPT_DIR/systemd/$subdir/$unit"
    else
        src="$SCRIPT_DIR/systemd/$unit"
    fi
    if [[ -f "$src" ]]; then
        printf '%s' "$src"
        return 0
    fi
    printf 'AVISO: no existe %s; se usa la plantilla por defecto.\n' "$src" >&2
    write_default_template "$unit" "$TMP_DIR/$unit"
    printf '%s' "$TMP_DIR/$unit"
}

install_system() {
    local unit rendered
    for unit in restic-system-backup.service restic-system-backup.timer; do
        rendered="$TMP_DIR/rendered-$unit"
        render_unit "$(template_for "$unit" root)" "$rendered"
        sudo install -m 0644 "$rendered" "/etc/systemd/system/$unit"
    done
    sudo systemctl daemon-reload
    sudo systemctl enable --now restic-system-backup.timer
    printf 'Timer root instalado: restic-system-backup.timer\n'
}

if [[ "${1:-}" == "--system" ]]; then
    install_system
    exit 0
fi

command -v systemctl >/dev/null 2>&1 || { printf 'ERROR: systemctl no disponible.\n' >&2; exit 1; }

mkdir -p "$UNIT_DIR"

for unit in \
    restic-backup.service restic-backup.timer \
    restic-restore-test-local.service restic-restore-test-local.timer \
    restic-restore-test-cloud.service restic-restore-test-cloud.timer; do
    render_unit "$(template_for "$unit")" "$UNIT_DIR/$unit"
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
