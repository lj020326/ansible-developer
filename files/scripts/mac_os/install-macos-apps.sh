#!/usr/bin/env bash
set -euo pipefail

BREW="/opt/homebrew/bin/brew"
if [[ ! -x "$BREW" ]]; then
    echo "Homebrew not found at $BREW" >&2
    exit 1
fi

TAPS=(
    "immanuwell/droast"
)

FORMULAE=(
    # Core GNU & CLI utilities (from install-ansibledev.sh)
    coreutils
    binutils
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

MAS="/opt/homebrew/bin/mas"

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

echo ""
echo "Manual / non-cask items to review:"
echo "  - VMware Remote Console: moved to MAS_APPS (1230249825); if mas fails, install from the Mac App Store or Broadcom"
echo "  - unetbootin.app: no reliable current cask; verify whether you still need it or prefer balenaEtcher"
echo "  - Disk Inventory X.app: no standard cask; prefer GrandPerspective (already in list) or verify vendor binary"
echo "  - Electrum.app: verify current cask/PGP-signed release before installing (skip if unused)"
