#!/usr/bin/env bash
# Prueba semanal de restauración SIN tocar el sistema real.
# Uso:
#   restore-test.sh [local|cloud] [SNAPSHOT]
#
# Ejemplos:
#   restore-test.sh local latest
#   restore-test.sh cloud latest
#   RESTORE_TEST_MODE=quick restore-test.sh local latest
#   KEEP_RESTORE_TEST=0 restore-test.sh local latest
#   READ_DATA_SUBSET=0 restore-test.sh cloud latest   # sin descargar datos extra
#
# Modos:
#   RESTORE_TEST_MODE=full   -> restaurar snapshot completo a directorio temporal
#   RESTORE_TEST_MODE=quick  -> restaurar solo rutas críticas + paquetes
#
# La prueba no restaura sobre $HOME ni /etc. Nunca sobrescribe datos reales.
# Requiere restic >= 0.14 (usa `restore --verify`).

set -Eeuo pipefail
umask 077

HOME_DIR="${HOME:-/home/santiago}"

MODE="${1:-local}"
SNAPSHOT="${2:-${SNAPSHOT:-latest}}"

BACKUP_ROOT="${BACKUP_ROOT:-${HOME_DIR}/Documentos/Backups}"
LOCAL_REPO="${LOCAL_REPO:-${BACKUP_ROOT}/restic}"
RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
RCLONE_REMOTE_PATH="${RCLONE_REMOTE_PATH:-Personal/HP G7 PC Mint/Copias de seguridad/restic}"
CLOUD_REPO="${CLOUD_REPO:-rclone:${RCLONE_REMOTE}:${RCLONE_REMOTE_PATH}}"

case "$MODE" in
    local) REPO="${REPO:-$LOCAL_REPO}" ;;
    cloud) REPO="${REPO:-$CLOUD_REPO}" ;;
    *) printf 'ERROR: modo debe ser local o cloud.\n' >&2; exit 2 ;;
esac

RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-${HOME_DIR}/.config/restic/password}"
export RESTIC_PASSWORD_FILE
export RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${HOME_DIR}/.cache/restic}"
export RCLONE_CONFIG="${RCLONE_CONFIG:-${HOME_DIR}/.config/rclone/rclone.conf}"

RESTORE_TEST_MODE="${RESTORE_TEST_MODE:-full}"
KEEP_RESTORE_TEST="${KEEP_RESTORE_TEST:-1}"
KEEP_LAST_TESTS="${KEEP_LAST_TESTS:-2}"      # cuántas pruebas conservar por modo
READ_DATA_SUBSET="${READ_DATA_SUBSET:-10%}"  # "0" o vacío = solo chequeo estructural
LOCK_FILE="${LOCK_FILE:-/tmp/restic-restore-test-${USER:-santiago}-${MODE}.lock}"

STAMP="$(date +%Y-%m-%d-%H%M%S)"
TESTS_DIR="${BACKUP_ROOT}/restore-tests"
TEST_ROOT="${TEST_ROOT:-${TESTS_DIR}/${MODE}-${STAMP}}"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

need_cmd() { command -v "$1" >/dev/null 2>&1 || die "No se encuentra '$1' en PATH."; }

case "$RESTORE_TEST_MODE" in
    full|quick) ;;
    *) die "RESTORE_TEST_MODE debe ser 'full' o 'quick' (recibido: '$RESTORE_TEST_MODE')." ;;
esac

need_cmd restic
need_cmd flock
[[ "$MODE" == "cloud" ]] && need_cmd rclone
[[ -f "$RESTIC_PASSWORD_FILE" ]] || die "No existe RESTIC_PASSWORD_FILE: $RESTIC_PASSWORD_FILE"
if [[ "$MODE" == "local" ]]; then
    [[ -d "$REPO" ]] || die "No existe el repositorio local: $REPO"
fi

# Borrado seguro del directorio de prueba (nunca /, $HOME ni vacío).
safe_rm_test_root() {
    case "$TEST_ROOT" in
        ""|"/"|"$HOME_DIR"|"$HOME_DIR/") log "AVISO: TEST_ROOT inseguro; no se borra."; return 0 ;;
    esac
    rm -rf -- "$TEST_ROOT"
    log "Directorio temporal eliminado."
}

DIFF_FILE="$(mktemp /tmp/restic-nvim-diff.XXXXXX)"

cleanup() {
    local rc=$?
    rm -f "$DIFF_FILE"
    if [[ $rc -ne 0 ]]; then
        log "PRUEBA FALLIDA (código $rc). Revisa el directorio: $TEST_ROOT" >&2
    fi
    if [[ "$KEEP_RESTORE_TEST" == "0" && -d "$TEST_ROOT" ]]; then
        safe_rm_test_root
    fi
    return $rc
}
trap cleanup EXIT
trap 'log "ERROR en la línea $LINENO: $BASH_COMMAND" >&2' ERR

exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    log "Ya hay una prueba de restauración en curso; saliendo."
    exit 0
fi

mkdir -p "$TEST_ROOT" "$RESTIC_CACHE_DIR"
chmod 700 "$TEST_ROOT" "$RESTIC_CACHE_DIR" 2>/dev/null || true

log "Modo repositorio: $MODE"
log "Repositorio: $REPO"
log "Snapshot: $SNAPSHOT"
log "Modo de prueba: $RESTORE_TEST_MODE"
log "Directorio temporal de prueba: $TEST_ROOT"
log "NO se restaura sobre $HOME_DIR ni /etc."

# 'restic check --read-data-subset' ya incluye el chequeo estructural,
# así que no hace falta ejecutar 'restic check' por separado.
if [[ -n "$READ_DATA_SUBSET" && "$READ_DATA_SUBSET" != "0" ]]; then
    log "1) Verificar integridad del repositorio y una muestra de datos ($READ_DATA_SUBSET)"
    restic -r "$REPO" check --read-data-subset="$READ_DATA_SUBSET"
else
    log "1) Verificar integridad del repositorio (solo estructura)"
    restic -r "$REPO" check
fi

log "2) Listar snapshots"
restic -r "$REPO" snapshots

# --verify relee los archivos restaurados y comprueba su contenido.
RESTORE_ARGS=(restore "$SNAPSHOT" --target "$TEST_ROOT" --verify)

if [[ "$RESTORE_TEST_MODE" == "quick" ]]; then
    log "3) Restauración rápida de rutas críticas"
    RESTORE_ARGS+=(
        --include "$HOME_DIR/.config/nvim"
        --include "$HOME_DIR/.local/share/nvim"
        --include "$HOME_DIR/.local/state/nvim"
        --include "$HOME_DIR/.local/bin"
        --include "$HOME_DIR/.bashrc"
        --include "$HOME_DIR/.profile"
        --include "$HOME_DIR/.tmux.conf"
        --include "$HOME_DIR/.config/tmux"
        --include "$HOME_DIR/.config/xfce4"
        --include "$HOME_DIR/docker"
        --include "$HOME_DIR/.docker"
        --include "$HOME_DIR/Documentos"
        --include "$HOME_DIR/Descargas"
        --include "$HOME_DIR/Imágenes"
        --include "$HOME_DIR/Imagenes"
        --include "$HOME_DIR/Vídeos"
        --include "$HOME_DIR/Videos"
        --include "$HOME_DIR/Plantillas"
        --include "$HOME_DIR/pt"
        --include "$HOME_DIR/R"
        --include "/tmp/restic-staging-*"   # listados de programas y docker generados por backup.sh
    )
else
    log "3) Restauración completa del snapshot a directorio temporal"
fi

# Evitar restaurar pruebas anteriores (si quedaron dentro de algún backup).
RESTORE_ARGS+=(--exclude "$TESTS_DIR")

restic -r "$REPO" "${RESTORE_ARGS[@]}"

log "4) Comprobaciones mínimas"
FILE_COUNT="$(find "$TEST_ROOT" -type f 2>/dev/null | wc -l | tr -d '[:space:]')"
[[ "${FILE_COUNT:-0}" -gt 0 ]] || die "No se restauró ningún archivo."

RESTORED_HOME="$TEST_ROOT${HOME_DIR}"

# Estas comprobaciones aplican a full y quick (quick incluye todas estas rutas).
[[ -d "$RESTORED_HOME" ]] || die "No se restauró $HOME_DIR"
[[ -f "$RESTORED_HOME/.bashrc" ]] || die "No se restauró ~/.bashrc"
[[ -f "$RESTORED_HOME/.config/nvim/init.lua" ]] || die "No se restauró ~/.config/nvim/init.lua"
[[ -f "$RESTORED_HOME/.config/nvim/lazy-lock.json" ]] || die "No se restauró lazy-lock.json"
[[ -f "$RESTORED_HOME/.tmux.conf" ]] || die "No se restauró ~/.tmux.conf"
[[ -d "$RESTORED_HOME/Documentos" ]] || die "No se restauró ~/Documentos"
[[ -d "$RESTORED_HOME/docker" ]] || log "AVISO: no se restauró ~/docker"

# Listados de programas generados por backup-programas.sh.
if [[ -n "$(find "$TEST_ROOT" -name apt-manual.txt -print -quit 2>/dev/null)" ]]; then
    log "OK: apt-manual.txt presente."
else
    die "No se encontró apt-manual.txt en la restauración."
fi
if [[ -n "$(find "$TEST_ROOT" -name flatpak-apps.txt -print -quit 2>/dev/null)" ]]; then
    log "OK: flatpak-apps.txt presente."
else
    log "AVISO: no se encontró flatpak-apps.txt."
fi

# Comparar un subconjunto estable: Neovim. No comparar carpetas que puedan cambiar durante backup.
if [[ -d "$RESTORED_HOME/.config/nvim" && -d "$HOME_DIR/.config/nvim" ]]; then
    if diff -qr "$HOME_DIR/.config/nvim" "$RESTORED_HOME/.config/nvim" >"$DIFF_FILE" 2>&1; then
        log "OK: ~/.config/nvim restaurado idéntico en esta prueba."
    else
        log "AVISO: ~/.config/nvim difiere; puede haber cambiado desde el backup."
        head -50 "$DIFF_FILE" || true
    fi
fi

log "OK: prueba de restauración completada. Archivos restaurados: $FILE_COUNT"
log "Directorio temporal: $TEST_ROOT"

# Retención: conservar solo las últimas N pruebas de este modo (solo en el directorio por defecto).
if [[ "$KEEP_RESTORE_TEST" != "0" && "$KEEP_LAST_TESTS" =~ ^[0-9]+$ && "$TEST_ROOT" == "$TESTS_DIR/"* ]]; then
    mapfile -t OLD_TESTS < <(
        find "$TESTS_DIR" -mindepth 1 -maxdepth 1 -type d -name "${MODE}-*" -printf '%f\n' 2>/dev/null \
            | sort -r | tail -n +"$((KEEP_LAST_TESTS + 1))"
    )
    for d in "${OLD_TESTS[@]}"; do
        [[ -n "$d" ]] || continue
        rm -rf -- "${TESTS_DIR:?}/$d"
        log "Prueba antigua eliminada: $d"
    done
fi

log "Prueba semanal OK."
