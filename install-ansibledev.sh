#!/usr/bin/env bash

## ref: https://intoli.com/blog/exit-on-errors-in-bash-scripts/
# exit when any command fails
set -e
set -eE
set -o pipefail

CURRENT_STEP="initialization"

VERSION="2026.12.3"

#SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034
SCRIPT_DIR="$(dirname "$0")"
SCRIPT_NAME="$(basename "$0")"

INSTALL_BASEDIR="${HOME}/repos/ansible"
INSTALL_REPOSITORY="${INSTALL_BASEDIR}/ansible-developer"

INSTALL_GIT_REPO=1

INSTALL_GIT_REMOTE_DEFAULT="https://github.com/lj020326/ansible-developer.git"

# shellcheck disable=SC2034
CHMOD=("/bin/chmod")
MKDIR=("/bin/mkdir" "-p")

#REQUIRED_SYSTEM_PYTHON3_VERSION=3.9.1
REQUIRED_SYSTEM_PYTHON3_VERSION=3.6.1

REQUIRED_GIT_VERSION=1.8.3
#REQUIRED_GIT_VERSION=2.7.0

REQUIRED_VENV_PYTHON_VERSION="3.13.18"

REQUIRED_PYTHON_LIBS=()
REQUIRED_PYTHON_LIBS+=("ansible-core")
REQUIRED_PYTHON_LIBS+=("certifi")
REQUIRED_PYTHON_LIBS+=("bcrypt")
REQUIRED_PYTHON_LIBS+=("passlib")
REQUIRED_PYTHON_LIBS+=("requests")

function on_error() {
    local exit_code=$?
    local line_no="${BASH_LINENO[0]}"
    local failed_cmd="${BASH_COMMAND}"
    local func_stack="${FUNCNAME[*]:1}"

    log_error "============================================================"
    log_error "INSTALL FAILED during step: [${CURRENT_STEP}]"
    log_error "  Exit Code : ${exit_code}"
    log_error "  Location  : ${SCRIPT_NAME}:${line_no} (stack: ${func_stack:-main})"
    log_error "  Command   : ${failed_cmd}"
    log_error "============================================================"
}
trap on_error ERR

#### LOGGING RELATED
LOG_ERROR=0
LOG_WARN=1
LOG_INFO=2
LOG_TRACE=3
LOG_DEBUG=4

declare -A LOGLEVEL_TO_STR
LOGLEVEL_TO_STR["${LOG_ERROR}"]="ERROR"
LOGLEVEL_TO_STR["${LOG_WARN}"]="WARN"
LOGLEVEL_TO_STR["${LOG_INFO}"]="INFO"
LOGLEVEL_TO_STR["${LOG_TRACE}"]="TRACE"
LOGLEVEL_TO_STR["${LOG_DEBUG}"]="DEBUG"

# string formatters
if [[ -t 1 ]]; then
    tty_escape() { printf "\033[%sm" "$1"; }
else
    tty_escape() { :; }
fi
tty_mkbold() { tty_escape "1;$1"; }
# shellcheck disable=SC2034
tty_underline="$(tty_escape "4;39")"
tty_blue="$(tty_mkbold 34)"
tty_red="$(tty_mkbold 31)"
tty_orange="$(tty_mkbold 33)"
tty_bold="$(tty_mkbold 39)"
tty_reset="$(tty_escape 0)"

function reverse_array() {
    local -n ARRAY_SOURCE_REF=$1
    local -n REVERSED_ARRAY_REF=$2
    # Iterate over the keys of the LOGLEVEL_TO_STR array
    for KEY in "${!ARRAY_SOURCE_REF[@]}"; do
        # Get the value associated with the current key
        VALUE="${ARRAY_SOURCE_REF[$KEY]}"
        # Add the reversed key-value pair to the REVERSED_ARRAY_REF array
        # shellcheck disable=SC2034
        REVERSED_ARRAY_REF["$VALUE"]="$KEY"
    done
}

declare -A LOGLEVELSTR_TO_LEVEL
reverse_array LOGLEVEL_TO_STR LOGLEVELSTR_TO_LEVEL

#LOG_LEVEL=${LOG_DEBUG}
LOG_LEVEL=${LOG_INFO}

function log_error() {
    if [ "$LOG_LEVEL" -ge "$LOG_ERROR" ]; then
        log_message "${LOG_ERROR}" "${1}"
    fi
}

function log_warn() {
    if [ "$LOG_LEVEL" -ge "$LOG_WARN" ]; then
        log_message "${LOG_WARN}" "${1}"
    fi
}

function log_info() {
    if [ "$LOG_LEVEL" -ge "$LOG_INFO" ]; then
        log_message "${LOG_INFO}" "${1}"
    fi
}

function log_trace() {
    if [ "$LOG_LEVEL" -ge "$LOG_TRACE" ]; then
        log_message "${LOG_TRACE}" "${1}"
    fi
}

function log_debug() {
    if [ "$LOG_LEVEL" -ge "$LOG_DEBUG" ]; then
        log_message "${LOG_DEBUG}" "${1}"
    fi
}

function shell_join() {
    local arg
    printf "%s" "$1"
    shift
    for arg in "$@"; do
        printf " "
        printf "%s" "${arg// /\ }"
    done
}

function chomp() {
    printf "%s" "${1/"$'\n'"/}"
}

function ohai() {
    printf "${tty_blue}==>${tty_bold} %s${tty_reset}\n" "$(shell_join "$@")"
}

function abort() {
    trap - ERR
    log_error "$@"
    exit 1
}

function warn() {
    log_warn "$@"
}

function error() {
    log_error "$@"
}

function fail() {
    trap - ERR
    error "$@"
    exit 1
}

function log_message() {
    local LOG_MESSAGE_LEVEL="${1}"
    local LOG_MESSAGE="${2}"
    ## remove first item from FUNCNAME array
    #  local CALLING_FUNCTION_ARRAY=("${FUNCNAME[@]:2}")
    ## Get the length of the array
    local CALLING_FUNCTION_ARRAY_LENGTH=${#FUNCNAME[@]}
    local CALLING_FUNCTION_ARRAY=("${FUNCNAME[@]:2:$((CALLING_FUNCTION_ARRAY_LENGTH - 3))}")
    #  echo "CALLING_FUNCTION_ARRAY[@]=${CALLING_FUNCTION_ARRAY[@]}"

    local CALL_ARRAY_LENGTH=${#CALLING_FUNCTION_ARRAY[@]}
    local REVERSED_CALL_ARRAY=()
    for ((i = CALL_ARRAY_LENGTH - 1; i >= 0; i--)); do
        REVERSED_CALL_ARRAY+=("${CALLING_FUNCTION_ARRAY[i]}")
    done
    #  echo "REVERSED_CALL_ARRAY[@]=${REVERSED_CALL_ARRAY[@]}"

    #  local CALLING_FUNCTION_STR="${CALLING_FUNCTION_ARRAY[*]}"
    ## ref: https://stackoverflow.com/questions/1527049/how-can-i-join-elements-of-a-bash-array-into-a-delimited-string#17841619
    local SEPARATOR=":"
    local CALLING_FUNCTION_STR
    CALLING_FUNCTION_STR=$(printf "${SEPARATOR}%s" "${REVERSED_CALL_ARRAY[@]}")
    CALLING_FUNCTION_STR=${CALLING_FUNCTION_STR:${#SEPARATOR}}

    ## ref: https://stackoverflow.com/a/13221491
    if [ "${LOGLEVEL_TO_STR[${LOG_MESSAGE_LEVEL}]+abc}" ]; then
        LOG_LEVEL_STR="${LOGLEVEL_TO_STR[${LOG_MESSAGE_LEVEL}]}"
    else
        abort "Unknown log level of [${LOG_MESSAGE_LEVEL}]"
    fi

    local LOG_LEVEL_PADDING_LENGTH=5
    local PADDED_LOG_LEVEL
    PADDED_LOG_LEVEL=$(printf "%-${LOG_LEVEL_PADDING_LENGTH}s" "${LOG_LEVEL_STR}")

    local LOG_PREFIX="${CALLING_FUNCTION_STR}():"
    if [ "${LOG_MESSAGE_LEVEL}" -eq $LOG_INFO ]; then
        printf "${tty_blue}[${PADDED_LOG_LEVEL}]: ==> ${LOG_PREFIX}${tty_reset} %s\n" "${LOG_MESSAGE}" >&2
    elif [ "${LOG_MESSAGE_LEVEL}" -eq $LOG_WARN ]; then
        printf "${tty_orange}[${PADDED_LOG_LEVEL}]: ==> ${LOG_PREFIX}${tty_bold} %s${tty_reset}\n" "${LOG_MESSAGE}" >&2
    elif [ "${LOG_MESSAGE_LEVEL}" -le $LOG_ERROR ]; then
        printf "${tty_red}[${PADDED_LOG_LEVEL}]: ==> ${LOG_PREFIX}${tty_bold} %s${tty_reset}\n" "${LOG_MESSAGE}" >&2
    else
        printf "${tty_bold}[${PADDED_LOG_LEVEL}]: ==> ${LOG_PREFIX}${tty_reset} %s\n" "${LOG_MESSAGE}" >&2
    fi
}

function set_log_level() {
    LOG_LEVEL_STR=$1

    if [ "${LOGLEVELSTR_TO_LEVEL[${LOG_LEVEL_STR}]+abc}" ]; then
        LOG_LEVEL="${LOGLEVELSTR_TO_LEVEL[${LOG_LEVEL_STR}]}"
    else
        abort "Unknown log level of [${LOG_LEVEL_STR}]"
    fi
}

function execute() {
    log_info "CMD> ${*}"
    if ! "$@"; then
        abort "$(printf "Failed during: %s" "$(shell_join "$@")")"
    fi
}

function execute_eval_command() {
    local RUN_COMMAND=${*}

    log_info "CMD> ${RUN_COMMAND}"
    COMMAND_RESULT=$(eval "${RUN_COMMAND}")
    local RETURN_STATUS=$?

    if [[ $RETURN_STATUS -eq 0 ]]; then
        log_debug $'\n'"${COMMAND_RESULT}"
    else
        log_error "ERROR (${RETURN_STATUS})"
        abort "$(printf "Failed during: %s" "${RUN_COMMAND}")"
    fi
}

function is_installed() {
    command -v "${1}" >/dev/null 2>&1 || return 1
}

function check_required_commands() {
    missingCommands=""
    for currentCommand in "$@"; do
        is_installed "${currentCommand}" || missingCommands="${missingCommands} ${currentCommand}"
    done

    if [[ -n "${missingCommands}" ]]; then
        fail "Please install the following commands required by this script:${missingCommands}"
    fi
}

function test_git() {
    if [[ ! -x "$1" ]]; then
        return 1
    fi

    local git_version_output
    git_version_output="$("$1" --version 2>/dev/null)"
    if [[ "${git_version_output}" =~ "git version "([^ ]*).* ]]; then
        version_ge "$(major_minor "${BASH_REMATCH[1]}")" "$(major_minor "${REQUIRED_GIT_VERSION}")"
    else
        abort "Unexpected Git version: '${git_version_output}'!"
    fi
}

function test_python3() {
    if [[ ! -x "$1" ]]; then
        return 1
    fi

    local python3_version_output python3_name_and_version
    python3_version_output="$("$1" --version 2>/dev/null)"
    python3_name_and_version="${python3_version_output%% (*}"
    version_ge "$(major_minor "${python3_name_and_version##* }")" "$(major_minor "${REQUIRED_SYSTEM_PYTHON3_VERSION}")"
}

function which() {
    type -P "$@"
}

# Search PATH for the specified program that satisfies requirements
# function which is set above
# shellcheck disable=SC2230
function find_tool() {
    if [[ $# -ne 1 ]]; then
        return 1
    fi

    local executable
    while read -r executable; do
        if [[ "${executable}" != /* ]]; then
            warn "Ignoring ${executable} (relative paths don't work)"
        elif "test_${1}" "${executable}"; then
            echo "${executable}"
            break
        fi
    done < <(which -a "$1")
}

function major_minor() {
    echo "${1%%.*}.$(
        x="${1#*.}"
        echo "${x%%.*}"
    )"
}

function version_gt() {
    [[ "${1%.*}" -gt "${2%.*}" ]] || [[ "${1%.*}" -eq "${2%.*}" && "${1#*.}" -gt "${2#*.}" ]]
}
function version_ge() {
    [[ "${1%.*}" -gt "${2%.*}" ]] || [[ "${1%.*}" -eq "${2%.*}" && "${1#*.}" -ge "${2#*.}" ]]
}
function version_lt() {
    [[ "${1%.*}" -lt "${2%.*}" ]] || [[ "${1%.*}" -eq "${2%.*}" && "${1#*.}" -lt "${2#*.}" ]]
}

function confirm_action() {
    local prompt_msg="${1:-Continue?}"
    local default_yes="${2:-0}"

    local tty_in="/dev/tty"
    local can_prompt_tty=0
    if [[ -r "${tty_in}" ]] && (exec 3<"${tty_in}") 2>/dev/null; then
        can_prompt_tty=1
    fi

    if [[ -n "${CI-}" ]] || ([[ -n "${NONINTERACTIVE-}" ]] && [[ "${can_prompt_tty}" -eq 0 ]]); then
        if [[ "${default_yes}" -eq 1 ]]; then
            log_info "Non-interactive mode: defaulting to YES for: ${prompt_msg}"
            return 0
        else
            log_warn "Non-interactive mode: defaulting to NO for: ${prompt_msg}"
            return 1
        fi
    fi

    if [[ "${can_prompt_tty}" -eq 0 ]]; then
        tty_in="/dev/stdin"
    fi

    local reply=""

    while true; do
        if [[ "${default_yes}" -eq 1 ]]; then
            printf "${tty_orange}%s [Y/n]: ${tty_reset}" "${prompt_msg}" >&2
        else
            printf "${tty_orange}%s [y/N]: ${tty_reset}" "${prompt_msg}" >&2
        fi
        IFS= read -r reply < "${tty_in}" || return 1
        reply="$(echo "${reply}" | tr '[:upper:]' '[:lower:]' | xargs)"
        if [[ -z "${reply}" ]]; then
            [[ "${default_yes}" -eq 1 ]] && return 0 || return 1
        elif [[ "${reply}" == "y" || "${reply}" == "yes" ]]; then
            return 0
        elif [[ "${reply}" == "n" || "${reply}" == "no" ]]; then
            return 1
        else
            warn "Please answer 'y' or 'n'."
        fi
    done
}

function resolve_brew_bin() {
    if [[ -x "/opt/homebrew/bin/brew" ]]; then
        printf '%s\n' "/opt/homebrew/bin/brew"
    elif [[ -x "/usr/local/bin/brew" ]]; then
        printf '%s\n' "/usr/local/bin/brew"
    elif command -v brew >/dev/null 2>&1; then
        command -v brew
    else
        return 1
    fi
}

PINNED_BREW_FORMULAE=()
BREW_UNPINNED_BY_SCRIPT=0

function unpin_brew_formulae() {
    if [[ "${BREW_UNPINNED_BY_SCRIPT}" -eq 1 ]]; then
        return 0
    fi

    local brew_bin
    brew_bin="$(resolve_brew_bin)" || return 0

    PINNED_BREW_FORMULAE=()
    while IFS= read -r formula; do
        [[ -n "${formula}" ]] && PINNED_BREW_FORMULAE+=("${formula}")
    done < <("${brew_bin}" list --pinned 2>/dev/null || true)

    if [[ ${#PINNED_BREW_FORMULAE[@]} -eq 0 ]]; then
        log_debug "No pinned Homebrew formulae found."
        return 0
    fi

    log_warn "Pinned Homebrew formulae detected: ${PINNED_BREW_FORMULAE[*]}"
    if confirm_action "Temporarily unpin [${PINNED_BREW_FORMULAE[*]}] to allow Homebrew upgrades/installs, and re-pin them afterward?" 0; then
        execute "${brew_bin}" unpin "${PINNED_BREW_FORMULAE[@]}"
        BREW_UNPINNED_BY_SCRIPT=1
    else
        log_warn "Skipping unpin of: ${PINNED_BREW_FORMULAE[*]}. Commands dependent on pinned formulae may fail."
    fi
}

function repin_brew_formulae() {
    if [[ "${BREW_UNPINNED_BY_SCRIPT}" -ne 1 || ${#PINNED_BREW_FORMULAE[@]} -eq 0 ]]; then
        return 0
    fi

    local brew_bin
    brew_bin="$(resolve_brew_bin 2>/dev/null || true)"
    [[ -z "${brew_bin}" ]] && return 0

    CURRENT_STEP="setup_macos: brew re-pin formulae"
    log_info "Re-pinning previously pinned Homebrew formulae: ${PINNED_BREW_FORMULAE[*]}"
    if ! "${brew_bin}" pin "${PINNED_BREW_FORMULAE[@]}"; then
        warn "Failed to re-pin one or more formulae (${PINNED_BREW_FORMULAE[*]}). You may want to run: brew pin ${PINNED_BREW_FORMULAE[*]}"
    else
        BREW_UNPINNED_BY_SCRIPT=0
    fi
}

function cleanup_on_exit() {
    local exit_status=$?
    if [[ "${BREW_UNPINNED_BY_SCRIPT}" -eq 1 && ${#PINNED_BREW_FORMULAE[@]} -gt 0 ]]; then
        trap - ERR
        local brew_bin
        brew_bin="$(resolve_brew_bin 2>/dev/null || true)"
        if [[ -n "${brew_bin}" ]]; then
            log_warn "Script exiting (status=${exit_status}); restoring pinned Homebrew formulae: ${PINNED_BREW_FORMULAE[*]}"
            "${brew_bin}" pin "${PINNED_BREW_FORMULAE[@]}" >/dev/null 2>&1 || true
        fi
    fi
}
trap cleanup_on_exit EXIT

function install_git_repo() {
    log_info "This script will install:"
    echo "${INSTALL_REPOSITORY}"

    if ! [[ -d "${INSTALL_REPOSITORY}" ]]; then
        execute "${MKDIR[@]}" "${INSTALL_REPOSITORY}"
    fi

    log_info "Downloading and installing ansible-developer repo..."
    (
        cd "${INSTALL_REPOSITORY}" >/dev/null || return

        # we do it in four steps to avoid merge errors when reinstalling
        execute "${USABLE_GIT}" "-c" "init.defaultBranch=main" "init" "--quiet"

        # "git remote add" will fail if the remote is defined in the global config
        execute "${USABLE_GIT}" "config" "remote.origin.url" "${INSTALL_GIT_REMOTE}"
        execute "${USABLE_GIT}" "config" "remote.origin.fetch" "+refs/heads/*:refs/remotes/origin/*"

        # ensure we don't munge line endings on checkout
        execute "${USABLE_GIT}" "config" "--bool" "core.autocrlf" "false"

        # make sure symlinks are saved as-is
        execute "${USABLE_GIT}" "config" "--bool" "core.symlinks" "true"

        #  execute ssh-keyscan -p "${GIT_REMOTE_PORT}" "${GIT_REMOTE_HOST}" >> "${HOME}/.ssh/known_hosts"

        execute "${USABLE_GIT}" "fetch" "--force" "origin"
        execute "${USABLE_GIT}" "fetch" "--force" "--tags" "origin"

        execute "${USABLE_GIT}" "reset" "--hard" "origin/main"
        execute "${USABLE_GIT}" "branch" "--set-upstream-to=origin/main"
    ) || exit 1
}

function setup_python_env() {
    log_info "Setup pyenv and user python environment..."
    (
        PYENV_INSTALL_CMD_ARRAY=("bash")
        if [[ "${LOG_LEVEL-}" -ge $LOG_DEBUG ]]; then
            PYENV_INSTALL_CMD_ARRAY+=("-x")
        fi
        PYENV_INSTALL_CMD_ARRAY+=("${INSTALL_REPOSITORY}/files/scripts/python/pyenv-install.sh")
        PYENV_INSTALL_CMD_ARRAY+=("${REQUIRED_VENV_PYTHON_VERSION}")

        execute "${PYENV_INSTALL_CMD_ARRAY[@]}"

        PYENV_ROOT="${HOME}/.pyenv"
        [ -d "${PYENV_ROOT}" ] && export PYENV_ROOT
        log_info "PYENV_ROOT=${PYENV_ROOT}"

        local brew_bin=""
        brew_bin="$(resolve_brew_bin 2>/dev/null || true)"

        local PYENV_BIN=""
        if [[ -n "${brew_bin}" ]] && [[ -x "$("${brew_bin}" --prefix)/bin/pyenv" ]]; then
            PYENV_BIN="$("${brew_bin}" --prefix)/bin/pyenv"
        elif [[ -x "${PYENV_ROOT}/bin/pyenv" ]]; then
            PYENV_BIN="${PYENV_ROOT}/bin/pyenv"
        else
            PYENV_BIN="$(command -v pyenv || true)"
        fi

        log_info "PYENV_BIN=${PYENV_BIN}"
        if [[ -z "${PYENV_BIN}" ]] || [[ ! -x "${PYENV_BIN}" ]]; then
            fail "pyenv not found"
        fi
        log_info "pyenv setup correctly"

        export PATH="${PYENV_ROOT}/shims:$(dirname "${PYENV_BIN}"):${PATH}"

        local PYTHON_VENV_BINDIR="${PYENV_ROOT}/versions/${REQUIRED_VENV_PYTHON_VERSION}/bin"
        local PYTHON_BIN="${PYTHON_VENV_BINDIR}/python3"
        local PIP_BIN="${PYTHON_VENV_BINDIR}/pip3"
        local ANSIBLE_BIN="${PYTHON_VENV_BINDIR}/ansible"

        ## ref: https://stackoverflow.com/questions/58679742/set-default-python-with-pyenv
        execute_eval_command "\"${PYENV_BIN}\" global ${REQUIRED_VENV_PYTHON_VERSION}"
        export PATH="${PYTHON_VENV_BINDIR}:${PATH}"

        execute_eval_command "${PIP_BIN} --version"
        execute_eval_command "${PYTHON_BIN} -m pip install --upgrade pip"
        execute_eval_command "${PIP_BIN} install --upgrade ${REQUIRED_PYTHON_LIBS[*]}"

        eval "${ANSIBLE_BIN} --version"
    ) || exit 1
}

function setup_tau() {
    CURRENT_STEP="setup_tau: install/migrate tau CLI"
    local uv_bin=""
    if command -v uv >/dev/null 2>&1; then
        uv_bin="$(command -v uv)"
    elif [[ -x /opt/homebrew/bin/uv ]]; then
        uv_bin="/opt/homebrew/bin/uv"
    elif [[ -x "${HOME}/.local/bin/uv" ]]; then
        uv_bin="${HOME}/.local/bin/uv"
    fi

    if [[ -z "${uv_bin}" ]]; then
        log_info "Installing uv for tau tool management..."
        curl -LsSf https://astral.sh/uv/install.sh | sh
        uv_bin="${HOME}/.local/bin/uv"
    fi

    # Migrate legacy tau-ai tool package so it stops claiming the `tau` binary
    if "${uv_bin}" tool list 2>/dev/null | grep -qE '^tau-ai[[:space:]]'; then
        log_warn "Legacy tau-ai uv tool detected; uninstalling to hand ownership of 'tau' to package 'tau'."
        execute "${uv_bin}" tool uninstall tau-ai
    fi

    # Install or upgrade tau (replaces the old twotimespi.dev/install.sh | sh call)
    execute "${uv_bin}" tool install --upgrade --force tau

    if command -v tau >/dev/null 2>&1 || [[ -x "${HOME}/.local/bin/tau" ]]; then
        local tau_bin="${HOME}/.local/bin/tau"
        [[ -x "${tau_bin}" ]] || tau_bin="$(command -v tau)"
        log_info "tau ready: $("${tau_bin}" --version 2>/dev/null || echo "${tau_bin}")"
    fi
}

function setup_cacerts() {
    log_info "Setup CA certs..."
    local SETUP_CA_CERTS_CMD_ARRAY=("sudo ${INSTALL_REPOSITORY}/files/scripts/certs/install-cacerts.sh")
    if [[ "${LOG_LEVEL-}" -gt $LOG_INFO ]]; then
        SETUP_CA_CERTS_CMD_ARRAY+=("-L ${LOGLEVEL_TO_STR[${LOG_LEVEL}]}")
    fi
    execute_eval_command "${SETUP_CA_CERTS_CMD_ARRAY[*]}"
    echo
}

function setup_user_env() {
    log_info "Setup user bash environment..."
    (
        eval "${INSTALL_REPOSITORY}/sync-bashenv.sh"
    ) || exit 1
    echo
}

## ref: https://medium.com/@michael.schladt/bringing-gnu-linux-tools-to-windows-w-msys2-f663f89d8d08
function setup_windows() {
    log_info "Setup windows environment..."
    (
        #    yes | pacman -Syu && \
        pacman --noconfirm -Syu &&
            pacman --noconfirm -S --needed base-devel \
                mingw-w64-i686-toolchain \
                mingw-w64-x86_64-toolchain \
                git \
                mingw-w64-i686-cmake \
                mingw-w64-x86_64-cmake
    ) || exit 1
    echo
}

function setup_macos() {
    CURRENT_STEP="setup_macos: brew upgrade"
    local brew_bin brew_prefix
    brew_bin="$(resolve_brew_bin)" || fail "Homebrew not found (checked /opt/homebrew/bin/brew, /usr/local/bin/brew, PATH)"
    brew_prefix="$("${brew_bin}" --prefix)"
    export PATH="${brew_prefix}/bin:${brew_prefix}/sbin:${PATH}"

    BREW_BASH="${BREW_BASH:-${brew_prefix}/bin/bash}"

    ## ref: https://brew.sh/
    ## ref: https://docs.brew.sh/Installation#unattended-installation
    ## ref: https://github.com/Homebrew/install/issues/714
    #  yes "" | NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    #  HOMEBREW_BUILD_FROM_SOURCE=1 brew upgrade
    export HOMEBREW_NO_AUTO_UPDATE=1

    unpin_brew_formulae

    # Either fail clearly via execute, or warn and continue if pinned formulae block full upgrade:
    if ! "${brew_bin}" upgrade; then
        warn "brew upgrade returned non-zero (check pinned formulae with 'brew list --pinned'); continuing..."
    fi

    CURRENT_STEP="setup_macos: install-macos-apps.sh"
    local macos_apps_script="${INSTALL_REPOSITORY}/files/scripts/mac_os/install-macos-apps.sh"
    if [[ ! -f "${macos_apps_script}" ]]; then
        fail "macOS app installer not found: ${macos_apps_script}"
    fi
    execute "${BREW_BASH}" "${macos_apps_script}"

    repin_brew_formulae

    local FLYLINE_DYLIB="${HOME}/.local/lib/libflyline.dylib"
    if [[ -f "${FLYLINE_DYLIB}" ]] && "${BREW_BASH}" -c "enable -f '${FLYLINE_DYLIB}' flyline" &>/dev/null; then
        log_info "Flyline is already installed and functional. Skipping build."
    else
        echo "Install flyline - Inline command completion & immediate suggestion generation..."
        curl -sSfL https://github.com/HalFrgrd/flyline/releases/latest/download/install.sh | "${BREW_BASH}" -s --
    fi

    CURRENT_STEP="setup_macos: install tau"
    setup_tau
}

function setup_linux_packages() {
    PACKAGE_CMD=""
    PACKAGES_LIST=""

    if [[ -n "$(command -v dnf)" ]]; then
        PACKAGE_CMD="sudo dnf install -y"
        PACKAGES_LIST="openssl-devel"
    elif [[ -n "$(command -v yum)" ]]; then
        PACKAGE_CMD="sudo yum install -y"
        PACKAGES_LIST="openssl-devel"
    elif [[ -n "$(command -v apt-get)" ]]; then
        PACKAGE_CMD="sudo apt-get install -y"
        PACKAGES_LIST="libssl-dev"
    fi

    PACKAGE_CMD_PACKAGES="${PACKAGE_CMD} ${PACKAGES_LIST}"
    eval "${PACKAGE_CMD_PACKAGES}"
}

function usage() {
    cat <<EOS
Ansible Developer Environment Installer
Usage: [NONINTERACTIVE=1] [CI=1] ${SCRIPT_NAME} [options]
    Options:
    -L [ERROR|WARN|INFO|TRACE|DEBUG] : run with specified log level (default: '${LOGLEVEL_TO_STR[${LOG_LEVEL}]}')
    -r [GIT_REMOTE_URL] : use specified git remote url
    -G               : skip automatic git repository setup (sets INSTALL_GIT_REPO=0)
    -h, --help       Display this message.
    NONINTERACTIVE   Install without prompting for user input
    CI               Install in CI mode (e.g. do not prompt for user input)
EOS
    exit "${1:-0}"
}

function main() {
    # Fail fast with a concise message when not using bash
    # Single brackets are needed here for POSIX compatibility
    # shellcheck disable=SC2292
    if [ -z "${BASH_VERSION:-}" ]; then
        abort "Bash is required to interpret this script."
    fi

    # Check if script is run with force-interactive mode in CI
    if [[ -n "${CI-}" && -n "${INTERACTIVE-}" ]]; then
        abort "Cannot run force-interactive mode in CI."
    fi

    # Check if both `INTERACTIVE` and `NONINTERACTIVE` are set
    # Always use single-quoted strings with `exp` expressions
    # shellcheck disable=SC2016
    if [[ -n "${INTERACTIVE-}" && -n "${NONINTERACTIVE-}" ]]; then
        abort 'Both `$INTERACTIVE` and `$NONINTERACTIVE` are set. Please unset at least one variable and try again.'
    fi

    # Check if script is run in POSIX mode
    if [[ -n "${POSIXLY_CORRECT+1}" ]]; then
        abort 'Bash must not run in POSIX mode. Please unset POSIXLY_CORRECT and try again.'
    fi

    while getopts "L:r:Gvh" opt; do
        case "${opt}" in
        L) set_log_level "${OPTARG}" ;;
        r) GIT_REMOTE_URL="${OPTARG}" ;;
        G) INSTALL_GIT_REPO=0 ;;
        v) echo "${VERSION}" && exit ;;
        h | \?) usage ;;
        *)
            warn "Unrecognized option: ${opt}"
            usage 1
            ;;
        esac
    done

    INSTALL_GIT_REMOTE="${GIT_REMOTE_URL-$INSTALL_GIT_REMOTE_DEFAULT}"

    check_required_commands python3 rsync

    # Check if script is run non-interactively (e.g. CI)
    # If it is run non-interactively we should not prompt for passwords.
    # Always use single-quoted strings with `exp` expressions
    # shellcheck disable=SC2016
    if [[ -z "${NONINTERACTIVE-}" ]]; then
        if [[ -n "${CI-}" ]]; then
            warn 'Running in non-interactive mode because `$CI` is set.'
            NONINTERACTIVE=1
        elif [[ ! -t 0 ]]; then
            if [[ -r /dev/tty ]] && (exec 3</dev/tty) 2>/dev/null; then
                log_info '`stdin` is not a TTY (e.g., piped to `tee`), but `/dev/tty` is available for interactive prompts.'
            elif [[ -z "${INTERACTIVE-}" ]]; then
                warn 'Running in non-interactive mode because `stdin` is not a TTY and `/dev/tty` is unavailable.'
                NONINTERACTIVE=1
            else
                warn 'Running in interactive mode despite `stdin` not being a TTY because `$INTERACTIVE` is set.'
            fi
        fi
    else
        ohai 'Running in non-interactive mode because `$NONINTERACTIVE` is set.'
    fi

    if [[ "${LOG_LEVEL-}" -ge $LOG_INFO ]]; then
        log_info "LOG_LEVEL=${LOGLEVEL_TO_STR[${LOG_LEVEL}]}"
    fi

    # USER isn't always set so provide a fall back for the installer and subprocesses.
    if [[ -z "${USER-}" ]]; then
        USER="$(chomp "$(id -un)")"
        export USER
    fi

    echo "Initialize PLATFORM_OS"
    PLATFORM_OS=$(uname -s | tr "[:upper:]" "[:lower:]")

    case "${PLATFORM_OS}" in
    linux*)
        INSTALL_ON_LINUX=1
        ;;
    darwin*)
        INSTALL_ON_MACOS=1
        ;;
    cygwin* | mingw64* | mingw32* | msys*)
        INSTALL_ON_MSYS=1
        ;;
    *)
        abort "Install script is only supported on macOS, Linux and msys2."
        ;;
    esac

    USABLE_GIT=/usr/bin/git
    if [[ -n "${INSTALL_ON_LINUX-}" ]]; then
        USABLE_GIT="$(find_tool git)"
        if [[ -z "$(command -v git)" ]]; then
            abort "You must install Git before installing ansible-developer."
        fi
        if [[ -z "${USABLE_GIT}" ]]; then
            abort "The version of Git that was found does not satisfy requirements for install.\n
Please install Git ${REQUIRED_GIT_VERSION} or newer and add it to your PATH."
        fi
        if [[ "${USABLE_GIT}" != /usr/bin/git ]]; then
            export GIT_PATH="${USABLE_GIT}"
            log_info "Found Git: ${GIT_PATH}"
        fi
    fi

    USABLE_PYTHON3=/usr/bin/python3
    if [[ -n "${INSTALL_ON_LINUX-}" ]]; then
        USABLE_PYTHON3="$(find_tool python3)"
        if [[ -z "$(command -v python3)" ]]; then
            abort "You must install python3 before installing ansible-developer."
        fi
        if [[ -z "${USABLE_PYTHON3}" ]]; then
            abort "The version of python3 that was found does not satisfy requirements for install. Please install python3 ${REQUIRED_SYSTEM_PYTHON3_VERSION} or newer and add it to your PATH."
        fi
        if [[ "${USABLE_PYTHON3}" != /usr/bin/python3 ]]; then
            export PYTHON3_PATH="${USABLE_PYTHON3}"
            log_info "Found Git: ${PYTHON3_PATH}"
        fi
    fi

    if [[ -n "${INSTALL_ON_MACOS-}" ]]; then
        CURRENT_STEP="setup_macos"
        setup_macos
    fi

    if [[ -n "${INSTALL_ON_MSYS-}" ]]; then
        CURRENT_STEP="setup_windows"
        setup_windows
    fi

    if [[ "${INSTALL_GIT_REPO:-}" -eq 1 ]]; then
        CURRENT_STEP="install_git_repo"
        install_git_repo
    else
        log_info "Skipping git repository setup (INSTALL_GIT_REPO=${INSTALL_GIT_REPO})."
    fi

    CURRENT_STEP="setup_python_env"
    setup_python_env

    CURRENT_STEP="setup_cacerts"
    setup_cacerts

    CURRENT_STEP="setup_user_env"
    setup_user_env

    log_info "Installation successful!"
    echo
}

main "$@"
