#!/usr/bin/env bash
# Genera listado restaurable de programas instalados y herramientas por usuario.
# No requiere root. Las listas se guardan en un directorio que luego Restic respalda.
# Uso: backup-programas.sh DIRECTORIO_SALIDA

set -Eeuo pipefail

OUT="${1:?Uso: backup-programas.sh DIRECTORIO_SALIDA}"
HOME_DIR="${HOME:-/home/santiago}"

umask 077
mkdir -p "$OUT"
chmod 700 "$OUT" 2>/dev/null || true

log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

write_if_cmd() {
    local cmd="$1" out="$2"
    shift 2
    if command -v "$cmd" >/dev/null 2>&1; then
        "$cmd" "$@" > "$OUT/$out" 2>/dev/null || true
    else
        : > "$OUT/$out"
    fi
}

STAMP="$(date +%Y-%m-%d-%H%M%S)"
{
    printf 'fecha=%s\n' "$STAMP"
    printf 'usuario=%s\n' "${USER:-santiago}"
    printf 'home=%s\n' "$HOME_DIR"
    hostname
    uname -a
} > "$OUT/sistema.txt" 2>/dev/null || true

if [[ -r /etc/os-release ]]; then
    cat /etc/os-release > "$OUT/os-release.txt" 2>/dev/null || true
fi

# APT / Nala
if command -v apt-mark >/dev/null 2>&1; then
    apt-mark showmanual > "$OUT/apt-manual.txt" 2>/dev/null || true
    apt-mark showauto > "$OUT/apt-auto.txt" 2>/dev/null || true
    apt-mark showhold > "$OUT/apt-hold.txt" 2>/dev/null || true
fi
write_if_cmd dpkg dpkg-selections.txt --get-selections
if command -v dpkg-query >/dev/null 2>&1; then
    dpkg-query -W -f='${binary:Package}\t${Version}\n' > "$OUT/dpkg-packages.tsv" 2>/dev/null || true
    dpkg-query -W -f='${binary:Package}\t${Version}\t${Architecture}\n' > "$OUT/dpkg-packages-full.tsv" 2>/dev/null || true
fi

# Cron del usuario
if command -v crontab >/dev/null 2>&1; then
    crontab -l > "$OUT/crontab.txt" 2>/dev/null || true
fi

# Flatpak
if command -v flatpak >/dev/null 2>&1; then
    flatpak list --app --columns=application,name,version,origin > "$OUT/flatpak-apps.txt" 2>/dev/null || true
    flatpak list --runtime --columns=application,name,version,origin > "$OUT/flatpak-runtimes.txt" 2>/dev/null || true
    flatpak list --columns=application,name,version,origin,installation > "$OUT/flatpak-all.txt" 2>/dev/null || true
    flatpak remotes > "$OUT/flatpak-remotes.txt" 2>/dev/null || true
    flatpak remotes --show-disabled > "$OUT/flatpak-remotes-all.txt" 2>/dev/null || true
fi

# Snap, si existe
if command -v snap >/dev/null 2>&1; then
    snap list > "$OUT/snap-list.txt" 2>/dev/null || true
fi

# Node con nvm. nvm es una función de shell y no es compatible con `set -u`:
# se carga con -u desactivado y cada llamada pasa por nvm_safe. Cargarlo aquí también
# deja node/npm en PATH cuando corre desde systemd (sin shell de login).
nvm_safe() {
    set +u
    nvm "$@"
    local rc=$?
    set -u
    return "$rc"
}

if [[ -s "$HOME_DIR/.nvm/nvm.sh" ]]; then
    export NVM_DIR="$HOME_DIR/.nvm"
    set +u
    # shellcheck disable=SC1091
    . "$NVM_DIR/nvm.sh" >/dev/null 2>&1 || true
    set -u
    if type nvm >/dev/null 2>&1; then
        # Sin `nvm ls-remote`: haría una petición de red en cada backup.
        {
            nvm_safe list --no-colors 2>/dev/null || true
            nvm_safe current 2>/dev/null || true
            nvm_safe alias --no-colors 2>/dev/null || true
        } > "$OUT/nvm.txt" 2>/dev/null || true
        nvm_safe use default --silent >/dev/null 2>&1 || true
    fi
fi

if command -v node >/dev/null 2>&1; then
    node --version > "$OUT/node-version.txt" 2>/dev/null || true
fi
if command -v npm >/dev/null 2>&1; then
    npm --version > "$OUT/npm-version.txt" 2>/dev/null || true
    npm ls -g --depth=0 --json > "$OUT/npm-global.json" 2>/dev/null || true
    npm root -g > "$OUT/npm-global-root.txt" 2>/dev/null || true
fi
if command -v pnpm >/dev/null 2>&1; then
    pnpm --version > "$OUT/pnpm-version.txt" 2>/dev/null || true
    pnpm list -g --depth=0 --json > "$OUT/pnpm-global.json" 2>/dev/null || true
    pnpm root -g > "$OUT/pnpm-global-root.txt" 2>/dev/null || true
fi

# pipx
if command -v pipx >/dev/null 2>&1; then
    pipx list > "$OUT/pipx.txt" 2>/dev/null || true
    pipx list --json > "$OUT/pipx.json" 2>/dev/null || true
fi

# Python pip
if python3 -m pip --version >/dev/null 2>&1; then
    python3 -m pip list --format=freeze > "$OUT/pip-list.txt" 2>/dev/null || true
fi

# Rust
if command -v cargo >/dev/null 2>&1; then
    cargo install --list > "$OUT/cargo-install.txt" 2>/dev/null || true
fi
if command -v rustup >/dev/null 2>&1; then
    rustup toolchain list > "$OUT/rustup-toolchains.txt" 2>/dev/null || true
    rustup component list > "$OUT/rustup-components.txt" 2>/dev/null || true
    rustup target list > "$OUT/rustup-targets.txt" 2>/dev/null || true
    rustup show > "$OUT/rustup-show.txt" 2>/dev/null || true
fi

# Neovim y Lazy/Mason si existen
if command -v nvim >/dev/null 2>&1; then
    nvim --version > "$OUT/nvim-version.txt" 2>/dev/null || true
fi
for f in \
    "$HOME_DIR/.config/nvim/lazy-lock.json" \
    "$HOME_DIR/.config/nvim/mason-lock.json" \
    "$HOME_DIR/.config/nvim/package.json"; do
    if [[ -f "$f" ]]; then
        cp -f "$f" "$OUT/$(basename "$f").copy" 2>/dev/null || true
    fi
done

# Flatpak user/system lists
if command -v flatpak >/dev/null 2>&1; then
    flatpak list --app --columns=application > "$OUT/flatpak-app-ids.txt" 2>/dev/null || true
fi

# Binarios por usuario
{
    find "$HOME_DIR/.local/bin" -maxdepth 1 \( -type f -o -type l \) -printf '%p\n' 2>/dev/null || true
    find "$HOME_DIR/.cargo/bin" -maxdepth 1 \( -type f -o -type l \) -printf '%p\n' 2>/dev/null || true
    find "$HOME_DIR/.local/share/pnpm/bin" -maxdepth 1 \( -type f -o -type l \) -printf '%p\n' 2>/dev/null || true
} | sort -u > "$OUT/user-binaries.txt" 2>/dev/null || true

# Herramientas importantes en PATH
for x in \
    nvim tmux bash zsh fish nu starship xfce4-terminal gnome-terminal kitty alacritty wezterm foot \
    git lazygit lazydocker joshuto yazi ranger fzf fd fdfind rg bat batcat eza exa ouch \
    restic rclone rsync timeshift topgrade nala apt dpkg flatpak snap docker podman \
    pyright clangd clang-format jdtls typescript-language-server prettier black shfmt r_language_server styler \
    tree-sitter node npm pnpm cargo rustup python3 pipx nvm; do
    command -v "$x" 2>/dev/null || true
done | sort -u > "$OUT/path-tools.txt"

log "Listado de programas guardado en: $OUT"
