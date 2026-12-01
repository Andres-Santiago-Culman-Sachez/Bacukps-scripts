# Backup Santiago: Restic + rclone Drive + systemd

Scripts generados para Linux Mint 22.3, Bash, Neovim `lazy.nvim`, tmux, XFCE, Docker, Flatpak, NVM/pnpm/Rust/pipx.

No modifican `~/.config/nvim`, `~/.tmux.conf`, XFCE ni Docker. Solo leen fuentes y escriben en `/home/santiago/Documentos/Backups`, `/tmp`, `~/.cache/restic`, `~/.config/restic`, `~/.config/rclone`, `~/.config/systemd/user` al instalar timers.

## Instalación

```bash
cd "/home/santiago/Documentos/Copias de seguridad/Scripts"
chmod +x *.sh
bash setup.sh
```

`setup.sh`:

1. Instala `restic` + `rclone` con APT si faltan.
2. Crea `/home/santiago/Documentos/Backups`.
3. Crea clave `~/.config/restic/password` si no existe; no la imprime.
4. Inicializa `/home/santiago/Documentos/Backups/restic`.
5. Si existe remote `gdrive`, inicializa `rclone:gdrive:Personal/HP G7 PC Mint/Copias de seguridad/restic`.
6. Instala timers `systemd --user`.
7. `loginctl enable-linger`.

Las plantillas de systemd van en `systemd/` (ignorado por `.gitignore`). Si no existe en un clon nuevo, `install-systemd.sh` genera unidades equivalentes por defecto.

### Google Drive una sola vez

`setup.sh` no puede completar OAuth de Google por ti. Ejecuta:

```bash
rclone config
```

Remote recomendado:

```text
name=gdrive
type=drive
scope=drive
client_id=...      # OAuth propio recomendado
client_secret=...  # OAuth propio recomendado
token=...          # navegador
```

Prueba:

```bash
rclone listremotes
rclone lsd gdrive:
```

Vuelve a ejecutar `bash setup.sh`.

## Qué respalda

Ver `sources.txt`. Incluye:

- Neovim: `~/.config/nvim`, `~/.local/share/nvim`, `~/.local/state/nvim`, `~/.local/bin`, `lazy-lock.json`.
- Terminal: Bash, tmux, XFCE, GTK/dconf, autostart, fuentes, iconos, temas, lazygit/lazydocker/joshuto si existen.
- Configuración XDG `~/.config`, `~/.local/share`, `~/.local/state`.
- Secretos en backup **cifrado**: `~/.ssh`, `~/.gnupg`, keyrings, `~/.docker`, `~/.kube`, `~/.aws`, `~/.azure`, `~/.config/gcloud`, `~/.config/restic`, `~/.config/rclone`, `~/.cargo/credentials*`, `~/.git-credentials`, `~/.netrc`, `~/.npmrc`, `~/.pypirc`.
- Datos solicitados:
  - `/home/santiago/Documentos`
  - `~/Imágenes` / `~/Imagenes`
  - `~/Descargas`
  - `~/Plantillas`
  - `~/pt`
  - `~/R`
  - `~/Vídeos` / `~/Videos`
  - `~/docker`
- Docker: `~/docker`, `~/.docker`, Docker lists/inspect + `docker save images.tar`, `/etc/docker`, `/etc/containerd`, `/var/lib/docker`, `/var/lib/containerd` en `backup-system.sh`.
- Flatpak: listado + remotes + `~/.local/share/flatpak`, `~/.var/app`; `/var/lib/flatpak` en root/system.
- Programas instalados: `backup-programas.sh`.
- Red/personalización: `~/.config/NetworkManager`, `/etc/NetworkManager`, `/etc/netplan`, `/etc/network`, `/etc/hosts`, `/etc/hostname`, `/etc/resolv.conf`, `/etc/fonts`, `/usr/share/fonts`, `/usr/share/icons`, `/usr/share/themes`; root en `backup-system.sh`.

## No respalda por defecto

- `~/.cache`, `**/Cache`, `**/cache`, `~/.local/share/Trash`, `**/node_modules`, `**/target`, `**/__pycache__`, `*.pyc`, sockets, swap, logs Neovim, `~/.local/share/nvim/lazy/*/.git`, `~/.npm/_cacache`, `~/.cargo/registry`, `~/.rustup/downloads`, `~/.nvm/.cache`.
- Toolchains completas no por defecto. `BACKUP_TOOLCHAINS=1` incluye `~/.cargo`, `~/.rustup`, `~/.nvm`, `~/.local/share/pnpm`, `~/.local/share/pipx`, `~/.m2`, `~/.java`, `~/.gradle`.
- Flatpak apps no por defecto. `BACKUP_FLATPAK=1`.
- Sistema root no por defecto. `BACKUP_SYSTEM_ROOT=1` o `sudo bash backup-system.sh`.
- `/home/santiago/Documentos/Backups` nunca se incluye dentro del backup.
- `~/Documentos/Copias de seguridad/2026-10-02-backup.tar` excluido por defecto para no duplicar; quita línea en `excludes.txt` si quieres incluirlo.

## Backup manual

```bash
bash backup.sh
SKIP_CLOUD=1 bash backup.sh
SKIP_LOCAL=1 bash backup.sh
BACKUP_TOOLCHAINS=1 BACKUP_FLATPAK=1 bash backup.sh
BACKUP_DOCKER_IMAGES=0 bash backup.sh
```

## Listado de programas

```bash
bash backup-programas.sh /tmp/restic-staging-santiago/programas
```

## Docker

```bash
bash backup-docker.sh /tmp/restic-staging-santiago/docker
```

Consistencia de bases de datos: **no** se hace dump MySQL automáticamente. `~/docker/biblioteca` raw MySQL + `~/docker` se copia, pero para DB consistente usa `mysqldump`/`mariadb-dump`, `docker compose stop`, `docker commit`, `docker volume` backup con DB parada, o `PERCONA`/XtraBackup según caso. `docker inspect`/`docker save` no reemplazan dump lógico.

## Prueba de restauración semanal

```bash
bash restore-test.sh local latest
bash restore-test.sh cloud latest
RESTORE_TEST_MODE=quick bash restore-test.sh local latest
KEEP_RESTORE_TEST=0 bash restore-test.sh local latest
```

Qué hace:

1. `restic check --read-data-subset=10%` (incluye el chequeo estructural; `READ_DATA_SUBSET=0` revisa solo la estructura).
2. `restic snapshots`.
3. `restic restore latest --verify --target /home/santiago/Documentos/Backups/restore-tests/...` (`--verify` relee los archivos restaurados; requiere restic ≥ 0.14).
4. Verifica (en `full` y `quick`) `~/.bashrc`, `~/.config/nvim/init.lua`, `lazy-lock.json`, `~/.tmux.conf`, `~/Documentos`, `~/docker`, `apt-manual.txt`, `flatpak-apps.txt`.
5. Compara `~/.config/nvim` con lo restaurado y avisa si difiere.
6. Conserva solo las últimas 2 pruebas por modo (`KEEP_LAST_TESTS`).
7. **No toca `$HOME` ni `/etc`.**

Timers:

```text
restic-backup.timer                 daily 03:00 local + cloud
restic-restore-test-local.timer     Sunday 04:30 local full
restic-restore-test-cloud.timer     Sunday 06:00 cloud full
```

## Restauración real

```bash
restic -r /home/santiago/Documentos/Backups/restic snapshots
restic -r /home/santiago/Documentos/Backups/restic check
restic -r /home/santiago/Documentos/Backups/restic restore latest --target /tmp/restic-restore
restic -r /home/santiago/Documentos/Backups/restic restore latest --target /tmp/restic-restore --include /home/santiago/.config/nvim
restic -r /home/santiago/Documentos/Backups/restic diff latest~1 latest
restic -r /home/santiago/Documentos/Backups/restic mount /mnt/restic-mount
```

Cloud:

```bash
restic -r rclone:gdrive:Personal/HP G7 PC Mint/Copias de seguridad/restic snapshots
restic -r rclone:gdrive:Personal/HP G7 PC Mint/Copias de seguridad/restic restore latest --target /tmp/restic-restore
```

Con `RESTIC_PASSWORD_FILE=~/.config/restic/password`. Sin clave Restic no se puede descifrar. Private GitHub no cifra; no uses GitHub como único backup de secretos.

Neovim:

```bash
nvim --headless "+Lazy! restore" +qa
nvim --headless "+TSUpdateSync" +qa
```

Reinstalar paquetes: ver listas en `programas/`, `apt-manual.txt`, `dpkg-selections.txt` (se restaura con `sudo dpkg --set-selections < dpkg-selections.txt`), `flatpak-apps.txt`, `flatpak-remotes.txt`, `nvm.txt`, `npm-global.json`, `pnpm-global.json`, `pipx.json`, `cargo-install.txt`, `rustup-toolchains.txt`, `nvim-version.txt`, `lazy-lock.json.copy`.

## Backup system root opcional

```bash
sudo RESTIC_PASSWORD_FILE=/home/santiago/.config/restic/password bash backup-system.sh
sudo bash snapshot-system.sh "antes de actualizar"
```

`backup-system.sh` usa `/home/santiago/Documentos/Backups/restic-system` + `rclone:gdrive:Personal/HP G7 PC Mint/Copias de seguridad/restic-system`. No reemplaza Timeshift/imagen completa.

`INSTALL_SYSTEM=1 bash setup.sh` instala `restic-system-backup.timer` root. Requiere sudo.

## Cifrado

Restic cifra repositorio; cloud provider no puede leer contenido sin clave. No se necesita `rclone crypt` adicional. No se recomienda Git+GitHub como backup de secretos ni DB raw.

Clave: `~/.config/restic/password`. Guarda **copia segura fuera de este PC**. No la subas a GitHub. No pongas clave en `sources.txt`, `excludes.txt`, units ni `README`.
