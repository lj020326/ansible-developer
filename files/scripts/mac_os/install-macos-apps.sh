#!/usr/bin/env bash
set -euo pipefail

resolve_brew_bin() {
    if [[ -n "${BREW:-}" && -x "${BREW}" ]]; then
        printf '%s\n' "${BREW}"
    elif [[ -x "/opt/homebrew/bin/brew" ]]; then
        printf '%s\n' "/opt/homebrew/bin/brew"
    elif [[ -x "/usr/local/bin/brew" ]]; then
        printf '%s\n' "/usr/local/bin/brew"
    elif command -v brew >/dev/null 2>&1; then
        command -v brew
    else
        return 1
    fi
}

BREW="$(resolve_brew_bin || true)"
if [[ -z "$BREW" || ! -x "$BREW" ]]; then
    echo "Homebrew not found in /opt/homebrew/bin/brew, /usr/local/bin/brew, or PATH" >&2
    exit 1
fi

BREW_PREFIX="$("$BREW" --prefix)"
export PATH="${BREW_PREFIX}/bin:${BREW_PREFIX}/sbin:${PATH}"

TAPS=(
    "immanuwell/droast"
)

FORMULAE=(
    # Core GNU & CLI utilities (from install-ansibledev.sh)
    coreutils
    binutils
    black
    diffutils
    ed
    findutils
    gawk
    gnutls
    gnu-indent
    gnu-getopt
    gnu-sed
    gnu-which
    gnu-tar
    grep
    gzip
    screen
    watch
    wdiff
    wget
    bash
    gpatch
    m4
    make
    nano
    file-formula
    git
    pipx
    pre-commit
    less
    openssh
    rsync
    ruff
    unzip
    vim
    hadolint

    # Toolchains & CLI helpers
    rust
    jenv
    tmux-fingers
    immanuwell/droast/droast
    dskditto
)

CASKS=(
    # Developer & API tools
    docker-desktop
    drawio
    intellij-idea
    jetbrains-toolbox
    postman
    pycharm

    # Media, publishing & creative
    balenaetcher
    calibre
    foobar2000
    libreoffice
    shotcut
    vlc

    # Notes, comms & utilities
    obsidian
    thunderbird
    whatsapp
    windows-app
    openwhispr
    onit-sidekick
    markdown-preview

    # Storage, sync & backup
    disk-drill
    synology-drive
    google-drive

    # Git, VPN & network inspection
    smartgit
    tunnelblick
    proxyman
    wireshark

    # Audio, scheduling & disk visualization
    lingon-x
    mediahuman-audio-converter
    grandperspective
)

# Mac App Store items: "<app-id>:<display-name>"
MAS_APPS=(
    "408981434:iMovie"
    "1230249825:VMware Remote Console"
)

setup_uv_tools() {
    echo ""
    echo "Installing/upgrading uv-managed CLI tools..."
    local uv_bin=""
    if command -v uv >/dev/null 2>&1; then
        uv_bin="$(command -v uv)"
    elif [[ -x "${BREW_PREFIX}/bin/uv" ]]; then
        uv_bin="${BREW_PREFIX}/bin/uv"
    elif [[ -x "${HOME}/.local/bin/uv" ]]; then
        uv_bin="${HOME}/.local/bin/uv"
    fi

    if [[ -z "$uv_bin" ]]; then
        echo "Installing uv for tau tool management..."
        curl -LsSf https://astral.sh/uv/install.sh | sh
        uv_bin="${HOME}/.local/bin/uv"
    fi

    # Migrate legacy tau-ai tool package so it stops claiming the `tau` binary
    if grep -qE '^tau-ai[[:space:]]' < <("$uv_bin" tool list 2>/dev/null); then
        echo "  [warn] Legacy tau-ai uv tool detected; uninstalling to hand ownership of 'tau' to package 'tau'."
        "$uv_bin" tool uninstall tau-ai
    fi

    # Install or upgrade tau (replaces the old twotimespi.dev/install.sh | sh call)
    "$uv_bin" tool install --upgrade --force tau

    # alai-sh provides the `alai` executable used by run-playbook.sh
    "$uv_bin" tool install --upgrade --force alai-sh
}

setup_chrome_browser_policies() {
    [[ "${ANSIBLEDEV_CHROME_BROWSER_POLICIES:-0}" == 1 ]] || return 0

    local script_dir policy_script pattern
    local args=(--no-restart)
    local allowlist=()
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    policy_script="${script_dir}/fix-chrome-dns.sh"
    if [[ ! -f "${policy_script}" ]]; then
        echo "Chrome policy script not found: ${policy_script}" >&2
        return 1
    fi

    if [[ -n "${ANSIBLEDEV_CHROME_URL_ALLOWLIST:-}" ]]; then
        IFS=',' read -r -a allowlist <<< "${ANSIBLEDEV_CHROME_URL_ALLOWLIST}"
        for pattern in "${allowlist[@]}"; do
            pattern="${pattern#"${pattern%%[![:space:]]*}"}"
            pattern="${pattern%"${pattern##*[![:space:]]}"}"
            [[ -n "${pattern}" ]] && args+=(--allowlist "${pattern}")
        done
    fi

    echo "Applying optional system-level Chrome browser policies..."
    if [[ ${EUID} -eq 0 ]]; then
        /bin/bash "${policy_script}" "${args[@]}"
    else
        sudo /bin/bash "${policy_script}" "${args[@]}"
    fi
}

echo "Updating Homebrew metadata..."
"$BREW" update

echo "Adding Homebrew taps..."
for tap in "${TAPS[@]}"; do
    if grep -Fxq "$tap" < <("$BREW" tap); then
        echo "  [skip] tap $tap (already tapped)"
    else
        echo "  [tap] $tap"
        "$BREW" tap "$tap"
    fi
done

echo ""
echo "Installing Homebrew formulae..."
for formula in "${FORMULAE[@]}"; do
    pkg_name="${formula##*/}"
    if "$BREW" list --formula "$pkg_name" >/dev/null 2>&1; then
        echo "  [skip] $formula (already installed)"
        continue
    fi
    echo "  [install] $formula"
    "$BREW" install "$formula" || echo "  [warn] failed: $formula"
done

echo "Ensuring mas CLI is installed..."
if "$BREW" list --formula mas >/dev/null 2>&1; then
    echo "  [skip] mas (already installed)"
else
    echo "  [install] mas"
    "$BREW" install mas
fi

MAS="${BREW_PREFIX}/bin/mas"
if [[ ! -x "$MAS" ]] && command -v mas >/dev/null 2>&1; then
    MAS="$(command -v mas)"
fi

echo ""
echo "Installing/adopting casks..."
for cask in "${CASKS[@]}"; do
    if "$BREW" list --cask "$cask" >/dev/null 2>&1; then
        echo "  [skip] $cask (already tracked by Homebrew)"
        continue
    fi
    echo "  [install] $cask"
    "$BREW" install --cask --adopt "$cask" || echo "  [warn] failed: $cask"
done

echo ""
echo "Installing Mac App Store apps via mas..."
if [[ ! -x "$MAS" ]]; then
    echo "  [warn] mas not found at $MAS; skipping App Store installs" >&2
else
    for entry in "${MAS_APPS[@]}"; do
        app_id="${entry%%:*}"
        app_name="${entry#*:}"
        if "$MAS" list | awk -v id="$app_id" '$1 == id { found = 1; exit } END { exit !found }'; then
            echo "  [skip] $app_name ($app_id) (already installed)"
            continue
        fi
        echo "  [install] $app_name ($app_id)"
        "$MAS" install "$app_id" || echo "  [warn] failed: $app_name ($app_id) — ensure you are signed into the Mac App Store"
    done
fi

setup_chrome_browser_policies

setup_uv_tools

echo ""
echo "Manual / non-cask items to review:"
echo "  - VMware Remote Console: moved to MAS_APPS (1230249825); if mas fails, install from the Mac App Store or Broadcom"
echo "  - unetbootin.app: no reliable current cask; verify whether you still need it or prefer balenaEtcher"
echo "  - Disk Inventory X.app: no standard cask; prefer GrandPerspective (already in list) or verify vendor binary"
echo "  - Electrum.app: verify current cask/PGP-signed release before installing (skip if unused)"
