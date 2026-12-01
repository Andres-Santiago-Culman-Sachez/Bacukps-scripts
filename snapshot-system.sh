#!/usr/bin/env bash
# Snapshot del sistema con Timeshift (no es reemplazo de backup externo).
# Ejecutar con sudo. No modifica configuración de Neovim ni Docker.
#
# Uso:
#   sudo bash snapshot-system.sh "antes de actualizar"

set -Eeuo pipefail

COMMENT="${1:-snapshot automatico $(date +%Y-%m-%d-%H%M%S)}"

if ! command -v timeshift >/dev/null 2>&1; then
    printf 'ERROR: timeshift no está instalado.\n' >&2
    exit 1
fi

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    printf 'ERROR: ejecuta con sudo.\n' >&2
    exit 1
fi

timeshift --create --comments "$COMMENT" --tags D --scripted --yes
