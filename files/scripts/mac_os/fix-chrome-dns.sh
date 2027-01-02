#!/usr/bin/env bash
# ==============================================================================
# Script Name: fix-chrome-dns.sh
# Description: Configures macOS system-level enterprise policies for Chrome to:
#              1. Disable Chrome's built-in async DNS (force native macOS resolver)
#              2. Apply URL allowlists for internal .int domains
#              3. Clear DNS cache / socket pools via graceful browser reset
# ==============================================================================

set -euo pipefail

PLIST_PATH="/Library/Preferences/com.google.Chrome.plist"
DRY_RUN=0
RESTART_CHROME=1
ALLOWLIST=()

# URLAllowlist matches a host and its subdomains by default; a leading dot limits it to the exact host.
DEFAULT_ALLOWLIST=(
    "admin.johnson.int"
    "media.johnson.int"
    "johnson.int"
)

usage() {
    printf 'Usage: %s [--allowlist FILTER]... [--no-restart] [--dry-run]\n' "$0"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --allowlist)
            [[ $# -ge 2 && -n "$2" ]] || { usage >&2; exit 2; }
            ALLOWLIST+=("$2")
            shift 2
            ;;
        --no-restart)
            RESTART_CHROME=0
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            RESTART_CHROME=0
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            printf 'Unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ ${#ALLOWLIST[@]} -eq 0 ]]; then
    ALLOWLIST=("${DEFAULT_ALLOWLIST[@]}")
fi

for index in "${!ALLOWLIST[@]}"; do
    case "${ALLOWLIST[${index}]}" in
        '[*.]'*) ALLOWLIST[${index}]="${ALLOWLIST[${index}]:4}" ;;
        \*.*) ALLOWLIST[${index}]="${ALLOWLIST[${index}]:2}" ;;
    esac
    [[ -n "${ALLOWLIST[${index}]}" ]] || {
        printf 'Invalid empty URLAllowlist filter after wildcard normalization.\n' >&2
        exit 2
    }
done

if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf 'DRY RUN: defaults write %s URLAllowlist -array' "${PLIST_PATH}"
    printf ' %s' "${ALLOWLIST[@]}"
    printf '\n'
    exit 0
fi

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo -e "${BLUE}=== Chrome Homelab & Resolver Fixer ===${NC}"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo -e "${RED}[ERROR] This policy script is supported only on macOS.${NC}" >&2
    exit 1
fi

# Ensure system-level preference plist writes run with administrator privileges.
if [[ ${EUID} -ne 0 ]]; then
    echo -e "${RED}[ERROR] This script must be run with sudo privileges to update /Library/Preferences/.${NC}" >&2
    echo "Usage: sudo $0" >&2
    exit 1
fi

echo -e "\n${YELLOW}[1/3] Applying System-Level Chrome Enterprise Policies...${NC}"

# Disable built-in async DNS client (Forces Chrome to use macOS getaddrinfo / scutil)
defaults write "${PLIST_PATH}" BuiltInDnsClientEnabled -bool false
echo "  ✔ Disabled Chrome Built-In Async DNS Client"

# Host filters contain no plist syntax characters, so pass them as plain strings.
defaults write "${PLIST_PATH}" URLAllowlist -array "${ALLOWLIST[@]}"
echo "  ✔ Configured URLAllowlist: ${ALLOWLIST[*]}"

# Flush macOS preference cache
killall cfprefsd 2>/dev/null || true
echo "  ✔ Flushed macOS preference daemon cache"

echo -e "\n${YELLOW}[2/3] Handling DNS Cache & Socket Reset...${NC}"

# Check if Google Chrome is currently running
if pgrep -xq "Google Chrome"; then
    echo -e "  ℹ Google Chrome is currently running."
    if [[ "${RESTART_CHROME}" -eq 0 ]]; then
        echo "  ℹ Restart Chrome to apply the updated policies and clear DNS/socket pools."
    else
        read -rp "Do you want to gracefully restart Chrome now to clear DNS/socket pools? (y/N) " response
        if [[ "${response}" =~ ^([yY][eS]|[yY])$ ]]; then
            echo "  → Quitting Google Chrome gracefully..."
            osascript -e 'quit app "Google Chrome"'

            # Wait for process to terminate
            while pgrep -xq "Google Chrome"; do
                sleep 0.5
            done

            echo "  → Launching Google Chrome..."
            open -a "Google Chrome"
            echo "  ✔ Chrome restarted successfully with fresh DNS/socket pools."
        else
            echo "  ℹ Skipped restart. Remember to visit chrome://net-internals/#dns to clear host cache manually if needed."
        fi
    fi
else
    echo "  ✔ Chrome is not running. Next launch will use fresh DNS cache."
fi

echo -e "\n${YELLOW}[3/3] Verification Instructions${NC}"
echo -e "  • Open Chrome and navigate to: ${BLUE}chrome://policy${NC}"
echo -e "  • Click ${BLUE}'Reload policies'${NC} to confirm 'BuiltInDnsClientEnabled' is false and 'URLAllowlist' has no parsing error."
echo -e "  • Navigate to your internal endpoint: ${GREEN}https://kanban.admin.johnson.int${NC}"

echo -e "\n${GREEN}=== Chrome fix configuration complete! ===${NC}"
