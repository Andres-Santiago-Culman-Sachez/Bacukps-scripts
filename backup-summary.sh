#!/usr/bin/env bash
# Resumen tabla de snapshots Restic locales + cloud.
# Uso:
#   backup-summary.sh [day|week|month]
#   PERIOD=day backup-summary.sh
#   PERIOD=week backup-summary.sh
#   PERIOD=month backup-summary.sh
#
# Valores permitidos: day | week | month
# Default: PERIOD=month
#
# Estilo: systemctl --user list-timers 'restic-*'
# No borra ni modifica snapshots. Restic `snapshots --no-lock`.
#
# Variables:
#   PERIOD=month
#   BACKUP_ROOT=/home/santiago/Documentos/Backups
#   LOCAL_REPO=/home/santiago/Documentos/Backups/restic
#   CLOUD_REPO=rclone:gdrive:Personal/HP G7 PC Mint/Copias de seguridad/restic
#   RCLONE_REMOTE=gdrive
#   RCLONE_REMOTE_PATH=Personal/HP G7 PC Mint/Copias de seguridad/restic
#   RESTIC_PASSWORD_FILE=$HOME/.config/restic/password
#   RCLONE_CONFIG=$HOME/.config/rclone/rclone.conf
#   SKIP_LOCAL=0
#   SKIP_CLOUD=0
#   SHOW_TIMERS=1
#   RETENTION_LAST=1
#   RETENTION_WEEKLY=4
#   RETENTION_MONTHLY=16

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${HOME:-/home/santiago}"

PERIOD="${1:-${PERIOD:-month}}"
case "$PERIOD" in
    day|week|month) ;;
    *) printf 'ERROR: PERIOD debe ser day, week o month.\n' >&2; exit 2 ;;
esac

BACKUP_ROOT="${BACKUP_ROOT:-${HOME_DIR}/Documentos/Backups}"
LOCAL_REPO="${LOCAL_REPO:-${BACKUP_ROOT}/restic}"
RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
RCLONE_REMOTE_PATH="${RCLONE_REMOTE_PATH:-Personal/HP G7 PC Mint/Copias de seguridad/restic}"
CLOUD_REPO="${CLOUD_REPO:-rclone:${RCLONE_REMOTE}:${RCLONE_REMOTE_PATH}}"

RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-${HOME_DIR}/.config/restic/password}"
RCLONE_CONFIG="${RCLONE_CONFIG:-${HOME_DIR}/.config/rclone/rclone.conf}"
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${HOME_DIR}/.cache/restic}"
export RESTIC_PASSWORD_FILE RCLONE_CONFIG RESTIC_CACHE_DIR

SKIP_LOCAL="${SKIP_LOCAL:-0}"
SKIP_CLOUD="${SKIP_CLOUD:-0}"
SHOW_TIMERS="${SHOW_TIMERS:-1}"
RETENTION_LAST="${RETENTION_LAST:-1}"
RETENTION_WEEKLY="${RETENTION_WEEKLY:-4}"
RETENTION_MONTHLY="${RETENTION_MONTHLY:-16}"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >&2; }

need_cmd() { command -v "$1" >/dev/null 2>&1; }

if ! need_cmd restic; then
    printf 'ERROR: restic no está instalado.\n' >&2
    exit 1
fi
if ! need_cmd python3; then
    printf 'ERROR: python3 no está instalado.\n' >&2
    exit 1
fi
if [[ ! -f "$RESTIC_PASSWORD_FILE" ]]; then
    printf 'ERROR: no existe RESTIC_PASSWORD_FILE: %s\n' "$RESTIC_PASSWORD_FILE" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d /tmp/restic-summary.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Escribe el JSON de snapshots en $2. Si el repo no se puede leer, avisa (no lo confunde con "sin snapshots").
restic_json() {
    local repo="$1" out="$2" err="$TMP_DIR/err.txt"
    # `--no-lock` evita bloqueos de lectura; no modifica nada.
    if restic -r "$repo" snapshots --json --no-lock >"$out" 2>"$err"; then
        return 0
    fi
    printf '[]' > "$out"
    printf 'AVISO: no se pudo leer el repositorio %s\n' "$repo" >&2
    head -3 "$err" | sed 's/^/       /' >&2
    return 0
}

print_summary_header() {
    # printf (no heredoc sin comillas): los backticks de una heredoc se ejecutarían como comandos.
    printf 'PERIOD=%s LOOKBACK=%s\n' "$PERIOD" "$1"
    printf 'RETENTION keep-last=%s keep-weekly=%s keep-monthly=%s prune=yes\n' \
        "$RETENTION_LAST" "$RETENTION_WEEKLY" "$RETENTION_MONTHLY"
    printf '%s\n' 'NOTA: Restic no marca snapshots como daily/weekly/monthly; TYPE/KEEP son inferidos. La retención real se aplica con: restic forget --keep-last N --keep-weekly N --keep-monthly N --prune'
}

render_table() {
    local repo_label="$1"
    local repo="$2"
    local json_file="$3"
    python3 - "$repo_label" "$repo" "$PERIOD" "$json_file" <<'PY'
import json
import sys
from datetime import datetime, timezone, timedelta

label, repo, period, json_file = sys.argv[1:5]

try:
    with open(json_file, encoding="utf-8") as fh:
        snaps = json.load(fh)
except Exception:
    snaps = []

if not isinstance(snaps, list):
    snaps = []

def parse_time(s):
    if not s:
        return None
    try:
        return datetime.fromisoformat(str(s).replace("Z", "+00:00"))
    except Exception:
        return None

def age(dt):
    if dt is None:
        return "-"
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    sec = int((datetime.now(timezone.utc) - dt).total_seconds())
    if sec < 0:
        sec = 0
    d, rem = divmod(sec, 86400)
    h, rem = divmod(rem, 3600)
    m, _ = divmod(rem, 60)
    if d:
        return f"{d}d{h}h"
    if h:
        return f"{h}h{m}m"
    return f"{m}m"

def size(n):
    if n is None:
        return "-"
    try:
        n = int(n)
    except Exception:
        return "-"
    units = ["B", "K", "M", "G", "T", "P"]
    val = float(n)
    for u in units:
        if val < 1024 or u == units[-1]:
            return f"{val:.1f}{u}" if u != "B" else f"{int(val)}B"
        val /= 1024
    return "-"

def short_id(s):
    return (s.get("short_id") or s.get("id") or "-")[:8]

def snap_size(s):
    if s.get("size") is not None:
        return s.get("size")
    summary = s.get("summary") or {}
    return summary.get("total_bytes_processed")

def snap_files(s):
    summary = s.get("summary") or {}
    return summary.get("total_files_processed", summary.get("files_processed", "-"))

def tags(s):
    t = s.get("tags") or []
    return ",".join(t) if t else "-"

def infer_type(s):
    dt = parse_time(s.get("time"))
    if dt is None:
        return "daily"
    tags_l = [x.lower() for x in (s.get("tags") or [])]
    kinds = []
    # Nuestro script no añade tags daily/weekly/monthly. Inferimos calendario.
    kinds.append("daily")
    if dt.weekday() == 6:  # domingo
        kinds.append("weekly")
    if dt.day == 1:
        kinds.append("monthly")
    for k in ("daily", "weekly", "monthly"):
        if k in tags_l or k.replace("ly", "") in tags_l:
            if k not in kinds:
                kinds.append(k)
    return "+".join(kinds)

def keep_reason(s):
    kinds = infer_type(s).split("+")
    # `keep-last` se aplica por grupo; mostramos inferencia, no garantía de no borrado.
    if "monthly" in kinds:
        return "last+weekly+monthly?"
    if "weekly" in kinds:
        return "last+weekly?"
    return "last+daily"

now = datetime.now(timezone.utc)
lookback = {"day": 1, "week": 7, "month": 30}[period]
since = now - timedelta(days=lookback)

rows = []
for s in snaps:
    dt = parse_time(s.get("time"))
    if dt is not None:
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        if dt < since:
            continue
    rows.append(s)

rows.sort(key=lambda s: s.get("time") or "", reverse=True)

# Conteos persistentes dentro del periodo. No promete pruning real.
daily_keys = {(parse_time(s.get("time")) or now).date().isoformat() for s in rows}
weekly_keys = set()
monthly_keys = set()
for s in rows:
    dt = parse_time(s.get("time")) or now
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    iso = dt.isocalendar()
    weekly_keys.add(f"{iso[0]}-W{iso[1]:02d}")
    monthly_keys.add(dt.strftime("%Y-%m"))

# Totales del repo completo, no solo periodo.
all_daily = {(parse_time(s.get("time")) or now).date().isoformat() for s in snaps}
all_weekly = set()
all_monthly = set()
for s in snaps:
    dt = parse_time(s.get("time")) or now
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    iso = dt.isocalendar()
    all_weekly.add(f"{iso[0]}-W{iso[1]:02d}")
    all_monthly.add(dt.strftime("%Y-%m"))

print(f"\nREPO {label}: {repo}")
print(f"TOTAL={len(snaps)} PERIOD={period} SHOWING={len(rows)} DAILY={len(daily_keys)} WEEKLY={len(weekly_keys)} MONTHLY={len(monthly_keys)} PERSISTENT_ALL={len(all_daily)}d/{len(all_weekly)}w/{len(all_monthly)}m")

headers = ["REPO", "SNAPSHOT", "TIME", "AGE", "TYPE", "KEEP", "FILES", "SIZE", "HOST", "TAGS"]
widths = [7, 10, 19, 7, 25, 24, 10, 9, 14, 24]
print("  ".join(h.ljust(widths[i]) for i, h in enumerate(headers)))
print("  ".join("-" * widths[i] for i in range(len(headers))))

for s in rows:
    dt = parse_time(s.get("time"))
    when = dt.astimezone().strftime("%Y-%m-%d %H:%M:%S") if dt else "-"
    host = (s.get("hostname") or s.get("host") or "-")[:14]
    vals = [
        label,
        short_id(s),
        when,
        age(dt),
        infer_type(s)[:25],
        keep_reason(s)[:24],
        str(snap_files(s))[:10],
        size(snap_size(s)),
        host,
        tags(s)[:24],
    ]
    print("  ".join(str(v).ljust(widths[i]) for i, v in enumerate(vals)))

if not rows:
    print("(no hay snapshots en este periodo)")
PY
}

printf '== Restic backups summary ==\n'
print_summary_header "$(case "$PERIOD" in day) echo 1d;; week) echo 7d;; month) echo 30d;; esac)"

if [[ "$SKIP_LOCAL" != "1" ]]; then
    restic_json "$LOCAL_REPO" "$TMP_DIR/local.json"
    render_table "LOCAL" "$LOCAL_REPO" "$TMP_DIR/local.json"
else
    printf '\nREPO LOCAL: omitido SKIP_LOCAL=1\n'
fi

if [[ "$SKIP_CLOUD" != "1" ]]; then
    if ! need_cmd rclone; then
        printf '\nREPO CLOUD: no disponible (rclone no instalado)\n'
    elif [[ ! -f "$RCLONE_CONFIG" ]]; then
        printf '\nREPO CLOUD: no disponible (falta %s)\n' "$RCLONE_CONFIG"
    else
        restic_json "$CLOUD_REPO" "$TMP_DIR/cloud.json"
        render_table "CLOUD" "$CLOUD_REPO" "$TMP_DIR/cloud.json"
    fi
else
    printf '\nREPO CLOUD: omitido SKIP_CLOUD=1\n'
fi

if [[ "$SHOW_TIMERS" == "1" ]] && need_cmd systemctl; then
    printf '\n== systemd timers ==\n'
    systemctl --user list-timers 'restic-*' --no-pager 2>/dev/null || true
fi

printf '\nREAD-ONLY: no se ejecutó restic forget/prune/check/restore.\n'
