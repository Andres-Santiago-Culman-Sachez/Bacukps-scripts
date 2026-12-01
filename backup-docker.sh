#!/usr/bin/env bash
# Backup de información Docker + imágenes. No hace `docker system prune`.
# Uso: backup-docker.sh DIRECTORIO_SALIDA
#
# BACKUP_DOCKER_IMAGES=1 -> `docker save` de todas las imágenes no <none>
# BACKUP_DOCKER_IMAGES=0 -> solo listas/inspect, no images.tar
#
# Nota: backups consistentes de bases de datos requieren dump lógico o parar DB.
# Raw bind mounts como ~/docker/biblioteca son respaldados por Restic en backup.sh,
# pero no son necesariamente consistentes si la DB está corriendo.

set -Eeuo pipefail

OUT="${1:?Uso: backup-docker.sh DIRECTORIO_SALIDA}"
BACKUP_DOCKER_IMAGES="${BACKUP_DOCKER_IMAGES:-1}"

umask 077
mkdir -p "$OUT"
chmod 700 "$OUT" 2>/dev/null || true
HOME_DIR="${HOME:-/home/santiago}"

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

if ! command -v docker >/dev/null 2>&1; then
    log "Docker no está instalado; se crea lista vacía."
    : > "$OUT/docker-no-instalado.txt"
    exit 0
fi

if ! docker info >/dev/null 2>&1; then
    log "Docker daemon no responde; se guarda configuración local disponible y se sale."
    : > "$OUT/docker-daemon-no-responde.txt"
    # No fallar todo el backup por Docker daemon apagado.
    exit 0
fi

docker version > "$OUT/docker-version.txt" 2>/dev/null || true
docker info > "$OUT/docker-info.txt" 2>/dev/null || true
docker info --format 'DockerRootDir={{.DockerRootDir}}' > "$OUT/docker-root.txt" 2>/dev/null || true

docker ps -a --no-trunc > "$OUT/containers.txt" 2>/dev/null || true
docker ps -a --no-trunc --format '{{json .}}' > "$OUT/containers.jsonl" 2>/dev/null || true
docker images --no-trunc > "$OUT/images.txt" 2>/dev/null || true
docker images --no-trunc --format '{{json .}}' > "$OUT/images.jsonl" 2>/dev/null || true
docker volume ls > "$OUT/volumes.txt" 2>/dev/null || true
docker network ls --no-trunc > "$OUT/networks.txt" 2>/dev/null || true
docker system df > "$OUT/system-df.txt" 2>/dev/null || true

# Inspect no imprime secretos en terminal; se guarda dentro del backup cifrado.
if [[ -n "$(docker ps -aq 2>/dev/null | tr -d '[:space:]')" ]]; then
    # shellcheck disable=SC2046
    docker inspect $(docker ps -aq) > "$OUT/containers-inspect.json" 2>/dev/null || true
else
    printf '[]\n' > "$OUT/containers-inspect.json"
fi

IMAGE_IDS="$(docker images -q 2>/dev/null | tr -d '[:space:]')"
if [[ -n "$IMAGE_IDS" ]]; then
    # shellcheck disable=SC2046
    docker image inspect $(docker images -q) > "$OUT/images-inspect.json" 2>/dev/null || true
else
    printf '[]\n' > "$OUT/images-inspect.json"
fi

NETWORK_IDS="$(docker network ls -q 2>/dev/null | tr -d '[:space:]')"
if [[ -n "$NETWORK_IDS" ]]; then
    # shellcheck disable=SC2046
    docker network inspect $(docker network ls -q) > "$OUT/networks-inspect.json" 2>/dev/null || true
else
    printf '[]\n' > "$OUT/networks-inspect.json"
fi

VOLUME_NAMES="$(docker volume ls -q 2>/dev/null | tr -d '[:space:]')"
if [[ -n "$VOLUME_NAMES" ]]; then
    # shellcheck disable=SC2046
    docker volume inspect $(docker volume ls -q) > "$OUT/volumes-inspect.json" 2>/dev/null || true
else
    printf '[]\n' > "$OUT/volumes-inspect.json"
fi

if docker compose version >/dev/null 2>&1; then
    docker compose version > "$OUT/docker-compose-version.txt" 2>/dev/null || true
fi

# Compose files dentro de rutas respaldadas. No modifica nada.
{
    find "$HOME_DIR/docker" "$HOME_DIR/Documentos" -type f \
        \( -name 'compose.yml' -o -name 'compose.yaml' -o -name 'docker-compose.yml' -o -name 'docker-compose.yaml' \) \
        -print 2>/dev/null || true
} | sort -u > "$OUT/compose-files.txt" 2>/dev/null || true

if [[ "$BACKUP_DOCKER_IMAGES" == "1" ]]; then
    IMAGES=()
    while IFS= read -r image; do
        case "$image" in
            ''|'<none>'*|*':<none>') continue ;;
        esac
        IMAGES+=("$image")
    done < <(docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | sort -u)

    if [[ "${#IMAGES[@]}" -gt 0 ]]; then
        if ! docker save -o "$OUT/images.tar" "${IMAGES[@]}" 2>"$OUT/docker-save-error.txt"; then
            log "AVISO: no se pudo crear images.tar (ver docker-save-error.txt)"
            rm -f "$OUT/images.tar"   # no respaldar un tar parcial/corrupto
        else
            rm -f "$OUT/docker-save-error.txt"
        fi
    else
        log "No hay imágenes Docker para docker save."
    fi
fi

log "Información Docker guardada en: $OUT"
