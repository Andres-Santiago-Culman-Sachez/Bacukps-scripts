#!/usr/bin/env bash
# Guía + comandos para configurar Google Drive una vez. No guarda token en backup.
# Uso: bash rclone-setup.sh

set -Eeuo pipefail

RCLONE_REMOTE="${RCLONE_REMOTE:-gdrive}"
RCLONE_REMOTE_PATH="${RCLONE_REMOTE_PATH:-Personal/HP G7 PC Mint/Copias de seguridad/restic}"
RCLONE_CONFIG="${RCLONE_CONFIG:-$HOME/.config/rclone/rclone.conf}"

cat <<'EOF'
Google Drive + rclone + Restic
==============================

1) Crea credenciales OAuth propias (recomendado):
   - Google Cloud Console
   - APIs & Services -> Enable Google Drive API
   - OAuth consent screen
   - Credentials -> Create Credentials -> OAuth client ID
   - Application type: Desktop app
   - Guarda client_id y client_secret; no los pegues en backups sin cifrar.

2) Configura remote interactivo:
   rclone config

   name: gdrive
   Storage: drive
   client_id: <tu client id>
   client_secret: <tu client secret>
   scope: drive  (o drive.file si quieres limitar a archivos creados por rclone)
   root_folder_id: vacío
   service_account_file: vacío
   Edit advanced config: no
   Use auto config: yes -> abre navegador OAuth
   Shared drive: no salvo que aplique

3) Verifica:
   rclone listremotes
   rclone lsd gdrive:
   rclone touch "gdrive:Personal/HP G7 PC Mint/Copias de seguridad/test.txt"
   rclone delete "gdrive:Personal/HP G7 PC Mint/Copias de seguridad/test.txt"

4) Vuelve a ejecutar:
   bash setup.sh

Notas:
- `gdrive` es el nombre remote por defecto en estos scripts.
- RCLONE_REMOTE_PATH por defecto es Personal/HP G7 PC Mint/Copias de seguridad/restic.
- El repositorio Restic cloud será rclone:gdrive:Personal/HP G7 PC Mint/Copias de seguridad/restic.
- Restic ya cifra snapshots. `rclone crypt` NO es necesario si usas restic.
- El token rclone vive en ~/.config/rclone/rclone.conf; protégelo. Si está dentro
  de ~/.config, Restic lo respaldará cifrado, pero también mantén copia fuera.
- Si el token de Drive se pierde, `restic` no puede abrir el repo cloud sin
  volver a configurar rclone; la clave Restic sigue siendo obligatoria.
EOF

printf '\nConfig actual: %s\nRemote esperado: %s\nPath esperado: %s\n' "$RCLONE_CONFIG" "$RCLONE_REMOTE" "$RCLONE_REMOTE_PATH"
