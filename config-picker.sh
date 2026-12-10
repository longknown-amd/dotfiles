#!/usr/bin/env bash
# Pick up dotfiles configs on a fresh Ubuntu machine.
#
# Usage (one-liner on a new box):
#   curl -fsSL https://raw.githubusercontent.com/longknown-amd/dotfiles/main/config-picker.sh | bash
# or:
#   bash config-picker.sh

set -euo pipefail

# Make every apt-get call below truly unattended:
#   DEBIAN_FRONTEND=noninteractive  — suppresses dpkg's interactive prompts
#       (config-file change dialogs, service-restart confirmations, etc.)
#   NEEDRESTART_SUSPEND=1           — makes needrestart a no-op for this run.
#       On Ubuntu 22.04+ needrestart fires after every apt install and pops
#       a whiptail dialog about pending kernel upgrades / services to restart.
#       That dialog blocks `curl … | bash` invocations indefinitely.
#   NEEDRESTART_MODE=a              — belt-and-suspenders: if SUSPEND is
#       ignored (some sudoers/needrestart configs), force fully-automatic
#       mode so no dialog renders even when needrestart does run.
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_SUSPEND=1
export NEEDRESTART_MODE=a

# sudo defaults to env_reset, which drops the variables above. Wrap apt-get
# so we explicitly propagate them across the sudo boundary on every call.
#
# On a fresh server the package lists are often empty or stale, and every
# install fails with "Unable to locate package". So if an install fails, refresh
# the lists ONCE (`apt-get update` only re-reads the indexes; it never upgrades
# anything) and retry. A box whose cache is fine never triggers the update.
APT_LISTS_REFRESHED=0
apt_get() {
    sudo \
        DEBIAN_FRONTEND=noninteractive \
        NEEDRESTART_SUSPEND=1 \
        NEEDRESTART_MODE=a \
        apt-get "$@"
}
apt_install() {
    apt_get install -y "$@" && return 0
    (( APT_LISTS_REFRESHED )) && return 1
    APT_LISTS_REFRESHED=1
    printf '\033[1;33m!! \033[0m %s\n' "apt-get install $* failed; refreshing package lists once and retrying" >&2
    apt_get update && apt_get install -y "$@"
}

# PATH as the caller had it, before ensure_path_local_bin() prepends
# ~/.local/bin; the yazi shadow check in 5d needs the user's real lookup order.
ORIG_PATH="$PATH"

REPO_URL="git@github.com:longknown-amd/dotfiles.git"
REPO_URL_HTTPS="https://github.com/longknown-amd/dotfiles.git"
DOT_DIR="$HOME/.dotfiles"
BACKUP_DIR="$HOME/.dotfiles-backup-$(date +%Y%m%d-%H%M%S)"

dot() { git --git-dir="$DOT_DIR" --work-tree="$HOME" "$@"; }

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!! \033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx \033[0m %s\n' "$*" >&2; exit 1; }

# 0. Raise FD limit ----------------------------------------------------------
# Default Ubuntu soft limit (1024) is too low for rustc's parallel codegen on
# large dep graphs — yazi triggers EMFILE in rustix's build script. Bump the
# soft limit for this script's process tree only (hard limit is unchanged).
fd_hard=$(ulimit -Hn)
fd_target=65536
(( fd_hard < fd_target )) && fd_target=$fd_hard
if ulimit -Sn "$fd_target" 2>/dev/null; then
    log "FD soft limit raised to $(ulimit -Sn) (hard: $fd_hard)"
else
    warn "Could not raise FD limit (current: $(ulimit -Sn))"
fi

# 1. Prerequisites -----------------------------------------------------------
log "Checking prerequisites"
need_pkgs=()
command -v git >/dev/null    || need_pkgs+=(git)
command -v zsh >/dev/null    || need_pkgs+=(zsh)
command -v curl >/dev/null   || need_pkgs+=(curl)
# tmux is handled separately in section 5g (apt's tmux is too old for our
# config — Ubuntu 22.04 ships 3.2a, 24.04 ships 3.4; we need >= 3.5).
command -v xclip >/dev/null  || need_pkgs+=(xclip)
command -v xsel >/dev/null   || need_pkgs+=(xsel)
command -v axel >/dev/null   || need_pkgs+=(axel)
command -v fzf >/dev/null    || need_pkgs+=(fzf)
command -v unzip >/dev/null  || need_pkgs+=(unzip)
command -v lldb-dap >/dev/null || need_pkgs+=(lldb)
# Terminfo for the common $TERM values most SSH clients send. On minimal
# Ubuntu images (cloud / container bases) ncurses-base may be missing or
# truncated, and tmux then bails with "missing or unsuitable terminal:
# xterm-256color" before it even attaches. ncurses-base owns xterm-256color
# on Ubuntu; ncurses-term ships the extended set (rxvt, alacritty, foot,
# wezterm, st, etc.) so users with non-default terminal emulators also work.
if ! infocmp xterm-256color >/dev/null 2>&1; then
    need_pkgs+=(ncurses-base ncurses-term)
fi
# (neovim is handled separately below — apt's version is too old.)
if (( ${#need_pkgs[@]} )); then
    log "Installing: ${need_pkgs[*]}"
    # No up-front `apt-get update`: apt_install refreshes the package lists
    # only if an install actually fails (empty/stale cache on a fresh box).
    apt_install "${need_pkgs[@]}"
fi

# Belt-and-suspenders fallback: even after apt, some sandboxed/minimal
# environments still miss xterm-256color (e.g. distroless containers,
# read-only /usr, non-Debian distros where apt isn't reachable). Compile a
# user-local copy into ~/.terminfo from the description the running ncurses
# already knows, so tmux can find it via the standard $HOME search path.
if ! infocmp xterm-256color >/dev/null 2>&1; then
    if command -v tic >/dev/null && infocmp -x xterm >/dev/null 2>&1; then
        warn "xterm-256color still missing — compiling a user-local fallback into ~/.terminfo"
        mkdir -p "$HOME/.terminfo"
        # Inherit xterm's caps and bump colors to 256; sufficient for tmux startup.
        # The first line of `infocmp` is a comment; the declaration line begins
        # with `xterm|`, so target it by pattern rather than line number.
        { infocmp -x xterm | sed 's/^xterm|/xterm-256color|/; s/colors#8/colors#256/'; } \
            | tic -x -o "$HOME/.terminfo" - 2>/dev/null \
            || warn "tic failed; tmux may still complain — try: TERM=xterm tmux new"
    else
        warn "xterm-256color terminfo missing and no tic available — set TERM=xterm before tmux"
    fi
fi

# 2. Clone or update the bare repo ------------------------------------------
# Done early (before optional tool installs) so the dotfiles checkout in
# step 4 can restore configs BEFORE we probe tools like `yazi --version`,
# which loads the user's config and would otherwise scream against a stale
# on-disk copy from a prior run.
#
# For an existing local repo, fast-forward `main` to origin/main so re-runs
# pick up new commits pushed from another machine. The `+` refspec prefix
# force-updates if needed; in normal operation this is a fast-forward and
# no local commits exist to lose. If the user has unpushed local commits,
# they should push via the dotfiles-sync workflow first.
if [[ -d "$DOT_DIR" ]]; then
    log "$DOT_DIR already exists — fetching latest from origin"
    # Two-step fetch: into refs/remotes/origin/main first, then advance
    # local main via update-ref. A direct `+main:refs/heads/main` refspec
    # is blocked by git when --work-tree=$HOME is set (git sees main as
    # the "currently checked out" branch). update-ref bypasses that guard.
    if dot fetch origin main:refs/remotes/origin/main 2>/dev/null; then
        dot update-ref refs/heads/main refs/remotes/origin/main 2>/dev/null \
            || warn "Could not advance local main to origin/main"
    else
        warn "Could not fetch from origin; proceeding with stale local HEAD"
    fi
else
    log "Cloning dotfiles into $DOT_DIR"
    if ! git clone --bare "$REPO_URL" "$DOT_DIR" 2>/dev/null; then
        warn "SSH clone failed, falling back to HTTPS (read-only)"
        git clone --bare "$REPO_URL_HTTPS" "$DOT_DIR"
    fi
fi

# 3. Local repo config -------------------------------------------------------
log "Configuring repo (hide untracked, set ignore file)"
dot config --local status.showUntrackedFiles no
dot config --local core.excludesFile "$HOME/.config/git/dot-ignore"

# 4. Restore tracked files into $HOME ---------------------------------------
# Use `checkout HEAD -- :/` (unambiguous pathspec from work-tree root) to
# actually populate / restore tracked files. Plain `dot checkout` with no
# pathspec only prints status — it does NOT restore deleted files.
# Force-overwrites local modifications to tracked files; back them up first
# so the user doesn't silently lose anything.
log "Checking for locally modified tracked files"
modified=$(dot diff --name-only HEAD 2>/dev/null || true)
if [[ -n "$modified" ]]; then
    warn "Local modifications detected — backing up to $BACKUP_DIR"
    mkdir -p "$BACKUP_DIR"
    while IFS= read -r f; do
        [[ -e "$HOME/$f" ]] || continue
        dest="$BACKUP_DIR/$f"
        mkdir -p "$(dirname "$dest")"
        cp -a "$HOME/$f" "$dest"
    done <<< "$modified"
    log "Backed-up originals are in $BACKUP_DIR"
fi
log "Restoring tracked files from HEAD into \$HOME"
dot checkout HEAD -- :/

# 5a. Neovim (from upstream release if missing or too old) ------------------
# Distro-packaged nvim lags badly: Ubuntu 22.04 ships 0.6, 24.04 ships 0.9,
# but our nvim config (treesitter `main` branch, etc.) needs >= 0.11. So we
# pull the official tarball from GitHub releases and install per-user under
# ~/.local — no sudo, no host package state changes.
NVIM_MIN="0.12.0"
NVIM_PREFIX="$HOME/.local/share/neovim"
mkdir -p "$HOME/.local/bin" "$NVIM_PREFIX"
ensure_path_local_bin() { case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac; }
ensure_path_local_bin
nvim_cur=""
if command -v nvim >/dev/null; then
    nvim_cur=$(nvim --version | head -1 | awk '{print $2}' | sed 's/^v//')
fi
# version_ge "a" "b" → 0 if a >= b
version_ge() { [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" == "$2" ]]; }
if [[ -z "$nvim_cur" ]] || ! version_ge "$nvim_cur" "$NVIM_MIN"; then
    case "$(uname -m)" in
        x86_64)  nv_asset="nvim-linux-x86_64.tar.gz" ;;
        aarch64) nv_asset="nvim-linux-arm64.tar.gz"  ;;
        *)       die "Unsupported arch for nvim binary release: $(uname -m)" ;;
    esac
    log "Installing latest nvim from upstream ($nv_asset; current: ${nvim_cur:-none}, need >= $NVIM_MIN)"
    nv_url="https://github.com/neovim/neovim/releases/latest/download/$nv_asset"
    nv_tmp=$(mktemp -d)
    curl -fsSL "$nv_url" -o "$nv_tmp/nvim.tar.gz"
    tar -xzf "$nv_tmp/nvim.tar.gz" -C "$nv_tmp"
    nv_extracted=$(find "$nv_tmp" -maxdepth 1 -mindepth 1 -type d -name 'nvim-linux-*' | head -1)
    [[ -d "$nv_extracted" ]] || die "Could not find extracted nvim dir under $nv_tmp"
    nv_dest="$NVIM_PREFIX/$(basename "$nv_extracted")"
    rm -rf "$nv_dest"
    mv "$nv_extracted" "$nv_dest"
    ln -sfn "$nv_dest" "$NVIM_PREFIX/current"
    ln -sfn "$NVIM_PREFIX/current/bin/nvim" "$HOME/.local/bin/nvim"
    rm -rf "$nv_tmp"
    log "Installed $("$HOME/.local/bin/nvim" --version | head -1) → ~/.local/bin/nvim"
else
    log "neovim $nvim_cur is recent enough (>= $NVIM_MIN)"
fi

# 5b. Node.js / npm (for mason to install pyright et al.) ------------------
# Mason installs npm-based LSPs (pyright, bash-language-server) via npm.
# Distro nodejs lags badly (Ubuntu 22.04 ships v12, too old for current
# pyright). Pull the official Linux tarball from nodejs.org per-user.
NODE_MIN="18.0.0"
NODE_PREFIX="$HOME/.local/share/node"
# The official Node binary links libatomic.so.1, which minimal Ubuntu images
# (containers, cloud bases) lack: node then dies with "libatomic.so.1: cannot
# open shared object file", and under `set -e` the version probe below kills
# the whole script. Install it before probing.
if ! ldconfig -p 2>/dev/null | grep -q 'libatomic\.so\.1'; then
    log "Installing libatomic1 (needed by the Node.js binary)"
    apt_install libatomic1
fi
node_cur=""
if command -v node >/dev/null; then
    node_cur=$(node --version | sed 's/^v//')
fi
if [[ -z "$node_cur" ]] || ! version_ge "$node_cur" "$NODE_MIN"; then
    case "$(uname -m)" in
        x86_64)  nd_arch="linux-x64" ;;
        aarch64) nd_arch="linux-arm64" ;;
        *)       die "Unsupported arch for Node.js binary: $(uname -m)" ;;
    esac
    # `xz` is needed to extract Node's .tar.xz; install if missing.
    command -v xz >/dev/null || apt_install xz-utils
    log "Resolving latest Node.js LTS from nodejs.org"
    nd_lts=$(curl -fsSL https://nodejs.org/dist/index.json \
        | python3 -c "import json,sys; print(next(x for x in json.load(sys.stdin) if x['lts'])['version'])")
    log "Installing Node.js $nd_lts ($nd_arch; current: ${node_cur:-none}, need >= $NODE_MIN)"
    nd_tmp=$(mktemp -d)
    curl -fsSL "https://nodejs.org/dist/$nd_lts/node-$nd_lts-$nd_arch.tar.xz" -o "$nd_tmp/node.tar.xz"
    tar -xJf "$nd_tmp/node.tar.xz" -C "$nd_tmp"
    nd_extracted=$(find "$nd_tmp" -maxdepth 1 -mindepth 1 -type d -name "node-*" | head -1)
    [[ -d "$nd_extracted" ]] || die "Could not find extracted node dir under $nd_tmp"
    mkdir -p "$NODE_PREFIX"
    nd_dest="$NODE_PREFIX/$(basename "$nd_extracted")"
    rm -rf "$nd_dest"
    mv "$nd_extracted" "$nd_dest"
    ln -sfn "$nd_dest" "$NODE_PREFIX/current"
    for b in node npm npx corepack; do
        [[ -e "$NODE_PREFIX/current/bin/$b" ]] && \
            ln -sfn "$NODE_PREFIX/current/bin/$b" "$HOME/.local/bin/$b"
    done
    rm -rf "$nd_tmp"
    log "Installed $("$HOME/.local/bin/node" --version) → ~/.local/bin/{node,npm,npx}"
else
    log "node $node_cur is recent enough (>= $NODE_MIN)"
fi

# 5c. Python CLI tools -------------------------------------------------------
# rich-cli: invoked by yazi's rich-preview plugin (markdown/json/csv/etc).
# debugpy:  imported by nvim DAP-Python (`python -m debugpy.adapter`).
# rich-cli is a CLI app — install via pipx (isolated venv on $PATH).
# debugpy is a library nvim's `python` must `import` — prefer the apt
# package (puts it in system python's site-packages, which the user's
# `python` typically still resolves via stdlib path); fall back to
# `pip install --user` with PEP 668 escape hatch on bare Ubuntu 24.04+.
if ! command -v pipx >/dev/null; then
    log "Installing pipx (for rich-cli)"
    apt_install pipx
    pipx ensurepath >/dev/null 2>&1 || true
fi
if ! pipx list 2>/dev/null | grep -qE '^[[:space:]]*package rich-cli '; then
    log "Installing rich-cli via pipx"
    pipx install rich-cli
else
    log "rich-cli already installed (pipx)"
fi
if ! python3 -c 'import debugpy' 2>/dev/null; then
    log "Installing debugpy (python3-debugpy via apt, pip --user fallback)"
    apt_install python3-debugpy 2>/dev/null \
        || python3 -m pip install --user --break-system-packages debugpy \
        || python3 -m pip install --user debugpy
else
    log "debugpy already importable in system python3"
fi

# 5d. Yazi file manager ------------------------------------------------------
# Install from the official prebuilt zip (musl-static, ~10 MB) per the upstream
# install guide: https://yazi-rs.github.io/docs/installation. This avoids the
# Rust toolchain compile cycle (~1.5 GB and several minutes) that the previous
# `cargo install yazi-build` path required. Per-user under ~/.local — no sudo.
YAZI_PREFIX="$HOME/.local/share/yazi"

# yazi_version <binary> — print yazi's version line in a way that won't
# leak parse-error noise or block on the "Press <Enter>" prompt yazi shows
# when its config can't be parsed. Two layers of defense:
#   1. setsid -w runs the probe in a new session WITHOUT a controlling
#      terminal, so yazi's open("/dev/tty") fails — yazi can't render
#      the interactive prompt or its associated error text.
#   2. </dev/null + 2>/dev/null catches anything that does try stdin/stderr.
# Stdout is preserved so command substitution can still capture the version.
yazi_version() {
    # Releases >= 26.x print a multi-line block whose first line is just
    # "Yazi" ("    Version: 26.9.1 (hash date)" follows); older ones print
    # "yazi 25.5.31 (hash date)" on one line. Pick the first line that
    # carries a version number so both formats work.
    setsid -w "$1" --version </dev/null 2>/dev/null | grep -m1 -E '[0-9]+\.[0-9]+\.[0-9]+' || true
}

# yazi_semver <binary> — just the "26.9.1" part of the version output.
yazi_semver() { yazi_version "$1" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true; }

# Pinned, not "latest": the tracked ~/.config/yazi is written against this
# release's syntax, and upstream main periodically drops config keys (a floating
# "latest" could silently break a fresh bootstrap). Bump deliberately together
# with the config; override for a one-off with YAZI_VERSION=v26.x.y.
YAZI_VERSION="${YAZI_VERSION:-v26.9.1}"

yz_cur=""
if command -v yazi >/dev/null; then
    # "    Version: 26.9.1 (8dd895c 2026-09-01)" -> "26.9.1"
    yz_cur=$(yazi_semver "$(command -v yazi)")
fi
# Install when yazi is missing, unparseable, or OLDER than the pin. A newer
# one is left alone (never downgrade).
if [[ -z "$yz_cur" ]] || ! version_ge "$yz_cur" "${YAZI_VERSION#v}"; then
    case "$(uname -m)" in
        x86_64)  yz_asset="yazi-x86_64-unknown-linux-musl.zip" ;;
        aarch64) yz_asset="yazi-aarch64-unknown-linux-musl.zip" ;;
        *)       die "Unsupported arch for yazi binary release: $(uname -m)" ;;
    esac
    # ffmpeg/7zip/jq/poppler/fd/ripgrep/zoxide/imagemagick are yazi's
    # recommended runtime deps for previews and integrations. (fzf and unzip
    # are in the top-level prereq block.)
    apt_install \
        ffmpeg p7zip-full jq poppler-utils fd-find ripgrep zoxide imagemagick
    log "Installing yazi $YAZI_VERSION from upstream prebuilt ($yz_asset; current: ${yz_cur:-none})"
    yz_url="https://github.com/sxyazi/yazi/releases/download/$YAZI_VERSION/$yz_asset"
    yz_tmp=$(mktemp -d)
    curl -fsSL "$yz_url" -o "$yz_tmp/yazi.zip"
    unzip -q "$yz_tmp/yazi.zip" -d "$yz_tmp"
    yz_extracted=$(find "$yz_tmp" -maxdepth 1 -mindepth 1 -type d -name 'yazi-*' | head -1)
    [[ -d "$yz_extracted" ]] || die "Could not find extracted yazi dir under $yz_tmp"
    mkdir -p "$YAZI_PREFIX" "$HOME/.local/bin"
    yz_dest="$YAZI_PREFIX/$(basename "$yz_extracted")"
    rm -rf "$yz_dest"
    mv "$yz_extracted" "$yz_dest"
    ln -sfn "$yz_dest" "$YAZI_PREFIX/current"
    for b in yazi ya; do
        [[ -e "$YAZI_PREFIX/current/$b" ]] && \
            ln -sfn "$YAZI_PREFIX/current/$b" "$HOME/.local/bin/$b"
    done
    rm -rf "$yz_tmp"
    hash -r  # forget any cached path of the old yazi/ya
    log "Installed yazi $(yazi_semver "$HOME/.local/bin/yazi") → ~/.local/bin/yazi"
else
    log "yazi $yz_cur is recent enough (>= ${YAZI_VERSION#v})"
fi

# A different yazi/ya earlier in PATH (e.g. an old `cargo install`ed one in
# ~/.cargo/bin) would shadow the one we just installed in ~/.local/bin. Look
# up with ORIG_PATH, since this script itself prepends ~/.local/bin.
for b in yazi ya; do
    b_first=$(PATH="$ORIG_PATH" command -v "$b" 2>/dev/null || true)
    if [[ -x "$HOME/.local/bin/$b" && -n "$b_first" && "$b_first" != "$HOME/.local/bin/$b" ]]; then
        warn "$b_first shadows ~/.local/bin/$b in PATH — remove it (e.g. cargo uninstall) or put ~/.local/bin first"
    fi
done

# 5e. tree-sitter CLI --------------------------------------------------------
# Required by nvim-treesitter `main` branch (>= 0.26.1) — the rewrite
# delegates parser compilation to this binary. Without it, parser installs
# fail silently / with ENOENT 'tree-sitter'.
#
# Strategy: try the official prebuilt binary first (single .gz, no deps).
# If it fails to execute (typically `GLIBC_2.39 not found` on Ubuntu 22.04
# — upstream builds against the latest GH-Actions Ubuntu image), fall back
# to building from source via cargo. Cargo is installed lazily and the
# rustup install is wiped after the build to keep disk usage down.
ts_bin="$HOME/.local/bin/tree-sitter"
ts_works() { "$1" --version >/dev/null 2>&1; }

if command -v tree-sitter >/dev/null && ts_works "$(command -v tree-sitter)"; then
    log "tree-sitter already installed: $(tree-sitter --version)"
else
    # Drop any pre-existing broken binary so the path lookup re-resolves
    # cleanly after we install/build.
    [[ -f "$ts_bin" ]] && ! ts_works "$ts_bin" && rm -f "$ts_bin"

    case "$(uname -m)" in
        x86_64)  ts_asset="tree-sitter-linux-x64.gz" ;;
        aarch64) ts_asset="tree-sitter-linux-arm64.gz" ;;
        *)       die "Unsupported arch for tree-sitter binary release: $(uname -m)" ;;
    esac
    log "Installing latest tree-sitter from upstream prebuilt ($ts_asset)"
    ts_url="https://github.com/tree-sitter/tree-sitter/releases/latest/download/$ts_asset"
    mkdir -p "$HOME/.local/bin"
    curl -fsSL "$ts_url" | gunzip > "$ts_bin"
    chmod +x "$ts_bin"

    if ts_works "$ts_bin"; then
        log "Installed $("$ts_bin" --version) → ~/.local/bin/tree-sitter"
    else
        warn "Prebuilt tree-sitter doesn't run on this host (likely glibc too old)"
        warn "Falling back to building tree-sitter-cli from source via cargo"
        rm -f "$ts_bin"

        # Install rustup (transient — cleaned up after the build).
        [[ -f "$HOME/.cargo/env" ]] && . "$HOME/.cargo/env"
        TS_INSTALLED_RUSTUP_HERE=false
        if ! command -v cargo >/dev/null || ! cargo --version >/dev/null 2>&1; then
            log "Installing Rust toolchain (transient — for tree-sitter-cli build only)"
            apt_install build-essential pkg-config libssl-dev
            curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
                | sh -s -- -y --default-toolchain stable --no-modify-path
            # shellcheck disable=SC1091
            . "$HOME/.cargo/env"
            TS_INSTALLED_RUSTUP_HERE=true
        fi
        # tree-sitter-cli depends on rquickjs-sys → bindgen, which needs
        # libclang.so at build time to generate Rust FFI bindings.
        apt_install libclang-dev
        cargo install --locked tree-sitter-cli
        ts_works "$HOME/.cargo/bin/tree-sitter" \
            && ln -sfn "$HOME/.cargo/bin/tree-sitter" "$ts_bin"
        log "Built and installed: $($ts_bin --version)"

        # Wipe the transient rustup install (~1.5 GB) — only if WE put it
        # there. Set KEEP_RUST=1 to skip cleanup. The compiled tree-sitter
        # binary in ~/.cargo/bin is preserved.
        if $TS_INSTALLED_RUSTUP_HERE && [[ "${KEEP_RUST:-0}" != "1" ]]; then
            log "Cleaning up transient Rust toolchain (set KEEP_RUST=1 to skip)"
            rm -rf "$HOME/.rustup" \
                   "$HOME/.cargo/registry" \
                   "$HOME/.cargo/git" \
                   /tmp/cargo-install* /tmp/rustup-init* 2>/dev/null || true
            for b in cargo cargo-clippy cargo-fmt cargo-miri clippy-driver rls \
                     rust-analyzer rust-gdb rust-gdbgui rust-lldb rustc rustdoc \
                     rustfmt rustup; do
                rm -f "$HOME/.cargo/bin/$b"
            done
        fi
    fi
fi

# 5f. oh-my-zsh + custom plugins ---------------------------------------------
# .zshrc sources $ZSH/oh-my-zsh.sh and references three non-bundled plugins.
export ZSH="${ZSH:-$HOME/.oh-my-zsh}"
if [[ ! -d "$ZSH" ]]; then
    log "Installing oh-my-zsh (unattended)"
    RUNZSH=no CHSH=no KEEP_ZSHRC=yes \
        sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)"
else
    log "oh-my-zsh already installed"
fi
ZSH_CUSTOM="${ZSH_CUSTOM:-$ZSH/custom}"
declare -A omz_plugins=(
    [zsh-syntax-highlighting]="https://github.com/zsh-users/zsh-syntax-highlighting.git"
    [zsh-autosuggestions]="https://github.com/zsh-users/zsh-autosuggestions.git"
    [zsh-completions]="https://github.com/zsh-users/zsh-completions.git"
)
for name in "${!omz_plugins[@]}"; do
    dest="$ZSH_CUSTOM/plugins/$name"
    if [[ ! -d "$dest" ]]; then
        log "Cloning OMZ plugin: $name"
        git clone --depth 1 "${omz_plugins[$name]}" "$dest"
    fi
done

# 5g. tmux (install prebuilt AppImage if too old) ---------------------------
# Distro tmux lags badly: Ubuntu 22.04 ships 3.2a, 24.04 ships 3.4 — both
# below the 3.5 threshold our .tmux.conf depends on. Upstream doesn't ship
# prebuilt binaries, so use the community AppImage from nelsonenzo. We
# --appimage-extract it instead of running it directly so libfuse2 isn't
# required (matters on minimal server installs). Per-user under ~/.local.
#
# Alternative if you prefer snap: `sudo snap install tmux --classic` gets
# tmux 3.6a but requires snapd, which isn't on every server image.
TMUX_MIN="3.5"
TMUX_VER="3.5a"
TMUX_PREFIX="$HOME/.local/share/tmux"
tmux_cur=""
if command -v tmux >/dev/null; then
    tmux_cur=$(tmux -V 2>/dev/null | awk '{print $2}')
fi
if [[ -z "$tmux_cur" ]] || ! version_ge "$tmux_cur" "$TMUX_MIN"; then
    log "Installing tmux $TMUX_VER via upstream AppImage (current: ${tmux_cur:-none}, need >= $TMUX_MIN)"
    tm_url="https://github.com/nelsonenzo/tmux-appimage/releases/download/${TMUX_VER}/tmux.appimage"
    tm_tmp=$(mktemp -d)
    curl -fsSL "$tm_url" -o "$tm_tmp/tmux.appimage"
    chmod +x "$tm_tmp/tmux.appimage"
    # --appimage-extract dumps squashfs-root/ next to the AppImage. This
    # avoids the FUSE round trip on each invocation and removes libfuse2
    # as a runtime dep entirely.
    ( cd "$tm_tmp" && ./tmux.appimage --appimage-extract >/dev/null ) \
        || die "tmux AppImage extract failed"
    [[ -d "$tm_tmp/squashfs-root" ]] || die "AppImage extraction produced no squashfs-root"
    mkdir -p "$TMUX_PREFIX"
    tm_dest="$TMUX_PREFIX/$TMUX_VER"
    rm -rf "$tm_dest"
    mv "$tm_tmp/squashfs-root" "$tm_dest"
    ln -sfn "$tm_dest" "$TMUX_PREFIX/current"
    # Repair AppRun: upstream's version expands $APPDIR (set only by the
    # AppImage *runtime*, never when extracted), so post-extract it becomes
    # `export TERMINFO=/usr/share/terminfo` — pinning ncurses to a single
    # path that on Ubuntu lacks xterm-256color (which lives in /lib/terminfo).
    # Result: tmux bails with "missing or unsuitable terminal: xterm-256color"
    # even though both system and bundled terminfo DBs contain the entry.
    # Rewrite AppRun to derive APPDIR from its own location.
    cat > "$tm_dest/AppRun" <<'APPRUN_EOF'
#!/bin/bash
unset ARGV0
APPDIR="$(dirname "$(readlink -f "${0}")")"
export TERMINFO="$APPDIR/usr/share/terminfo"
exec "$APPDIR/usr/bin/tmux" ${@+"$@"}
APPRUN_EOF
    chmod +x "$tm_dest/AppRun"
    # AppRun is the entry shim that sets PATH/LD paths before exec'ing the
    # inner tmux binary. readlink -f inside it resolves through the
    # symlink, so libs are still located correctly when invoked as tmux.
    ln -sfn "$TMUX_PREFIX/current/AppRun" "$HOME/.local/bin/tmux"
    rm -rf "$tm_tmp"
    hash -r  # let the shell rediscover tmux on PATH
    log "Installed $("$HOME/.local/bin/tmux" -V) → ~/.local/bin/tmux"
else
    log "tmux $tmux_cur is recent enough (>= $TMUX_MIN)"
fi

# 6a. tmux plugins (TPM) -----------------------------------------------------
TPM_DIR="$HOME/.tmux/plugins/tpm"
if [[ ! -d "$TPM_DIR" ]]; then
    log "Installing TPM (tmux plugin manager)"
    git clone --depth 1 https://github.com/tmux-plugins/tpm "$TPM_DIR"
else
    log "TPM already present, updating"
    git -C "$TPM_DIR" pull --ff-only --quiet || true
fi
log "Installing tmux plugins headlessly"
# TPM's install_plugins reads TMUX_PLUGIN_MANAGER_PATH via
# `tmux show-environment -g` — it does NOT consult the shell env. So we need
# a running tmux server that has the variable set globally.
#
# Subtlety: `tmux start-server` alone isn't enough. tmux defaults to
# `exit-empty on`, which kills the server the moment it has zero sessions —
# so by the time install_plugins runs `show-environment`, the server is
# already gone and TPM dies with "no server running on /tmp/tmux-…/default".
# Open a detached dummy session to keep the server alive, then kill it
# after TPM finishes.
TPM_BOOT_SESSION="__dotfiles_bootstrap"
tmux new-session -d -s "$TPM_BOOT_SESSION" 2>/dev/null \
    || tmux has-session -t "$TPM_BOOT_SESSION" 2>/dev/null \
    || die "Could not start a tmux session for TPM bootstrap"
tmux set-environment -g TMUX_PLUGIN_MANAGER_PATH "$HOME/.tmux/plugins/"
"$TPM_DIR/bin/install_plugins" >/dev/null || \
    warn "TPM install_plugins exited non-zero — run prefix+I inside tmux to retry"
tmux kill-session -t "$TPM_BOOT_SESSION" 2>/dev/null || true

# 6b. Yazi plugins -----------------------------------------------------------
# Tracked package.toml lists code/mime-ext/rich-preview; fetch them now.
# yazi v25+ renamed `ya pack` to `ya pkg`; install-all is now `ya pkg install`.
if command -v ya >/dev/null && [[ -f "$HOME/.config/yazi/package.toml" ]]; then
    log "Installing yazi plugins via ya pkg install"
    ya pkg install || warn "ya pkg install had issues — check ~/.config/yazi/package.toml"
fi

# 6c. Neovim plugins (lazy.nvim) ---------------------------------------------
# Pre-clone lazy.nvim from the shell rather than relying on lua/config/lazy.lua's
# self-bootstrap: that bootstrap calls getchar() on failure, which hangs in
# `--headless` mode if the clone fails. With lazy.nvim already on disk, the
# headless sync just installs the plugin specs and exits cleanly.
if command -v nvim >/dev/null && [[ -f "$HOME/.config/nvim/init.lua" ]]; then
    LAZY_DIR="$HOME/.local/share/nvim/lazy/lazy.nvim"
    if [[ ! -d "$LAZY_DIR" ]]; then
        log "Bootstrapping lazy.nvim"
        mkdir -p "$(dirname "$LAZY_DIR")"
        git clone --filter=blob:none --branch=stable \
            https://github.com/folke/lazy.nvim.git "$LAZY_DIR"
    else
        log "lazy.nvim already present"
    fi
    log "Syncing nvim plugins headlessly (this can take a minute)"
    nvim --headless "+Lazy! sync" +qa 2>&1 | tail -5 || \
        warn "Lazy sync exited non-zero — open nvim to inspect"
fi

# 6d. Claude MCP servers (user scope) ----------------------------------------
# ~/.claude.json is volatile and intentionally untracked, so the user-scope
# `mcpServers` block can't be synced via git. Register here on each setup.
# All steps are idempotent: skip if the server is already registered.
if command -v claude >/dev/null; then
    # onenote: local stdio server
    ONENOTE_MCP="$HOME/.claude/mcp/onenote/onenote-mcp.mjs"
    if command -v node >/dev/null && [[ -f "$ONENOTE_MCP" ]]; then
        if claude mcp list 2>/dev/null | grep -q '^onenote[: ]'; then
            log "claude MCP 'onenote' already registered"
        else
            log "Registering claude MCP 'onenote' at user scope"
            claude mcp add -s user onenote -- node "$ONENOTE_MCP" \
                || warn "claude mcp add for onenote failed"
        fi
    fi

    # cloud-atlassian: remote MCP via npx mcp-remote (token expanded at runtime)
    if command -v npx >/dev/null; then
        if claude mcp list 2>/dev/null | grep -q '^cloud-atlassian[: ]'; then
            log "claude MCP 'cloud-atlassian' already registered"
        else
            log "Registering claude MCP 'cloud-atlassian' at user scope"
            claude mcp add -s user cloud-atlassian -- npx -y mcp-remote \
                'https://mcp-platform.amd.com/mcp/cloud_atlassian' \
                --header 'Authorization: Basic Thomas.Huang@amd.com@${ATLASSIAN_MCP_TOKEN}' \
                || warn "claude mcp add for cloud-atlassian failed"
        fi
    fi
fi

# 7. Done --------------------------------------------------------------------
log "Done. Next steps:"
cat <<'EOF'

  • Open a new shell (or `exec zsh`) to pick up the new ~/.zshrc.
  • Use `dot` instead of `git` for dotfile changes:
        dot status -u           # list untracked too
        dot add ~/.zshrc
        dot commit -m "tweak"
        dot push
  • If your default shell isn't zsh:  chsh -s "$(command -v zsh)"
        — If `chsh` isn't available (e.g. inside a container, or you
          lack permission to edit /etc/passwd), drop this one line
          into ~/.bashrc instead so every new login becomes zsh:

              [ -z "$ZSH_VERSION" ] && [ -t 1 ] && exec /usr/bin/zsh -l

          The guards: only triggers when the current shell isn't already
          zsh ($ZSH_VERSION unset) and stdout is a TTY ($-t 1$) — so it
          stays out of the way of scripts, CI, and piped invocations.
  • Inside tmux, prefix + I re-fetches plugins; prefix + U updates them.

EOF
