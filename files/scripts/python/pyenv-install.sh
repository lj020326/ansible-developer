#!/usr/bin/env bash

# shellcheck disable=SC2034
VERSION="2026.12.18"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM_OS=$(uname -s | tr '[:upper:]' '[:lower:]')

# Python 3
PYTHON_VERSION_DEFAULT="3.13.18"

PYTHON3_RH_LIBS="readline-devel bzip2-devel libffi-devel ncurses-devel sqlite-devel openssl-devel"
PYTHON3_DEB_LIBS="libreadline-dev libbz2-dev libffi-dev libncurses-dev libsqlite3-dev liblzma-dev libssl-dev"

PYTHON_VERSION="${1:-${PYTHON_VERSION_DEFAULT}}"

PYENV_INSTALL_URL="https://github.com/pyenv/pyenv-installer/raw/master/bin/pyenv-installer"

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
    for KEY in "${!ARRAY_SOURCE_REF[@]}"; do
        VALUE="${ARRAY_SOURCE_REF[$KEY]}"
        # shellcheck disable=SC2034
        REVERSED_ARRAY_REF["$VALUE"]="$KEY"
    done
}

declare -A LOGLEVELSTR_TO_LEVEL
reverse_array LOGLEVEL_TO_STR LOGLEVELSTR_TO_LEVEL

LOG_LEVEL=${LOG_INFO}

function log_error() {
    if [ "$LOG_LEVEL" -ge "$LOG_ERROR" ]; then
        logMessage "${LOG_ERROR}" "${1}"
    fi
}

function log_warn() {
    if [ "$LOG_LEVEL" -ge "$LOG_WARN" ]; then
        logMessage "${LOG_WARN}" "${1}"
    fi
}

function log_info() {
    if [ "$LOG_LEVEL" -ge "$LOG_INFO" ]; then
        logMessage "${LOG_INFO}" "${1}"
    fi
}

function log_trace() {
    if [ "$LOG_LEVEL" -ge "$LOG_TRACE" ]; then
        logMessage "${LOG_TRACE}" "${1}"
    fi
}

function log_debug() {
    if [ "$LOG_LEVEL" -ge "$LOG_DEBUG" ]; then
        logMessage "${LOG_DEBUG}" "${1}"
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
    error "$@"
    exit 1
}

function logMessage() {
    local LOG_MESSAGE_LEVEL="${1}"
    local LOG_MESSAGE="${2}"
    local CALLING_FUNCTION_ARRAY_LENGTH=${#FUNCNAME[@]}
    local CALLING_FUNCTION_ARRAY=("${FUNCNAME[@]:2:$((CALLING_FUNCTION_ARRAY_LENGTH - 3))}")

    local CALL_ARRAY_LENGTH=${#CALLING_FUNCTION_ARRAY[@]}
    local REVERSED_CALL_ARRAY=()
    for ((i = CALL_ARRAY_LENGTH - 1; i >= 0; i--)); do
        REVERSED_CALL_ARRAY+=("${CALLING_FUNCTION_ARRAY[i]}")
    done

    local SEPARATOR=":"
    local CALLING_FUNCTION_STR
    CALLING_FUNCTION_STR=$(printf "${SEPARATOR}%s" "${REVERSED_CALL_ARRAY[@]}")
    CALLING_FUNCTION_STR=${CALLING_FUNCTION_STR:${#SEPARATOR}}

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

function setLogLevel() {
    LOG_LEVEL_STR=$1

    if [ "${LOGLEVELSTR_TO_LEVEL[${LOG_LEVEL_STR}]+abc}" ]; then
        LOG_LEVEL="${LOGLEVELSTR_TO_LEVEL[${LOG_LEVEL_STR}]}"
    else
        abort "Unknown log level of [${LOG_LEVEL_STR}]"
    fi
}

function execute() {
    log_info "${*}"
    if ! "$@"; then
        abort "$(printf "Failed during: %s" "$(shell_join "$@")")"
    fi
}

function execute_eval_command() {
    local RUN_COMMAND=${*}

    log_info "${RUN_COMMAND}"
    COMMAND_RESULT=$(eval "${RUN_COMMAND}")
    local RETURN_STATUS=$?

    if [[ $RETURN_STATUS -eq 0 ]]; then
        log_debug $'\n'"${COMMAND_RESULT}"
        log_debug "SUCCESS!"
    else
        log_error "ERROR (${RETURN_STATUS})"
        abort "$(printf "Failed during: %s" "${RUN_COMMAND}")"
    fi
}

function check_tmp_noexec() {
    local test_file="/tmp/pyenv_exec_test_$$.sh"
    local is_noexec=0

    # Create a small dummy script in /tmp
    echo "exit 0" >"$test_file" 2>/dev/null
    chmod +x "$test_file" 2>/dev/null

    # Try to execute it. If it fails, we likely have noexec set.
    if ! "$test_file" 2>/dev/null; then
        log_warn "/tmp appears to be mounted with noexec. Falling back to /var/tmp for build."
        is_noexec=1
    fi

    rm -f "$test_file"
    return $is_noexec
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

function resolve_pyenv_bin() {
    local pyenv_root="${PYENV_ROOT:-${HOME}/.pyenv}"
    local brew_bin=""

    if [[ -n "${PYENV_BIN:-}" && -x "${PYENV_BIN}" ]]; then
        printf '%s\n' "${PYENV_BIN}"
        return 0
    fi

    if brew_bin="$(resolve_brew_bin 2>/dev/null)"; then
        local brew_prefix
        brew_prefix="$("${brew_bin}" --prefix)"
        if [[ -x "${brew_prefix}/bin/pyenv" ]]; then
            printf '%s\n' "${brew_prefix}/bin/pyenv"
            return 0
        fi
    fi

    if [[ -x "${pyenv_root}/bin/pyenv" ]]; then
        printf '%s\n' "${pyenv_root}/bin/pyenv"
        return 0
    fi

    command -v pyenv 2>/dev/null || return 1
}

function setup_pyenv_macos() {
    xcode-select --install 2>/dev/null || true

    local brew_bin
    brew_bin="$(resolve_brew_bin)" || abort "Homebrew not found"
    local brew_prefix
    brew_prefix="$("${brew_bin}" --prefix)"

    "${brew_bin}" update
    "${brew_bin}" upgrade || log_warn "brew upgrade returned non-zero; continuing..."
    "${brew_bin}" install gcc make pyenv

    export PYENV_ROOT="${HOME}/.pyenv"
    PYENV_BIN_DIR="${brew_prefix}/bin"
    PYENV_BIN="${PYENV_BIN_DIR}/pyenv"

    if [[ ! -x "${PYENV_BIN}" ]]; then
        PYENV_BIN="$(resolve_pyenv_bin || true)"
        PYENV_BIN_DIR="$(dirname "${PYENV_BIN}")"
    fi

    export PATH="${PYENV_BIN_DIR}:${PATH}"
}

function setup_pyenv_linux() {
    log_info "installing pyenv"

    if [[ -n "$(command -v dnf)" ]]; then
        sudo dnf install -y "${PYTHON3_RH_LIBS}" &&
            sudo yum group install "Development Tools"
    elif [[ -n "$(command -v yum)" ]]; then
        sudo yum install -y "${PYTHON3_RH_LIBS}" &&
            sudo yum group install "Development Tools"
    elif [[ -n "$(command -v apt-get)" ]]; then
        sudo apt-get install -y "${PYTHON3_DEB_LIBS}"
    fi

    export PYENV_ROOT="${HOME}/.pyenv"
    PYENV_BIN_DIR="${PYENV_ROOT}/bin"
    PYENV_BIN="${PYENV_BIN_DIR}/pyenv"

    if [[ -z "$(command -v "${PYENV_BIN}")" ]]; then
        log_info "installing pyenv using [${PYENV_INSTALL_URL}]"
        curl -L "${PYENV_INSTALL_URL}" | bash -s --
    fi

    export PATH="${PYENV_BIN_DIR}:${PATH}"
    eval "${PYENV_BIN} init - bash"
    eval "${PYENV_BIN} virtualenv-init -"
    mkdir -p "${PYENV_ROOT}/cache"

    if [[ -z "$(command -v "${PYENV_BIN}")" ]]; then
        abort "PYENV_BIN => ${PYENV_BIN} not found"
    fi
    if ! command -v pyenv &>/dev/null; then
        fail "pyenv not found"
    fi
    log_info "pyenv setup correctly"
}

function setup_pyenv_msys2() {
    #  # ref: https://dev.to/taijidude/execute-a-powershell-script-from-inside-the-git-bash-1enj
    #  powershell -File files\\scripts\\python\\pyenv-install.ps1
    PYENV_INSTALL_SCRIPT="${SCRIPT_DIR}/pyenv-install.ps1"
    eval "powershell.exe -noprofile -executionpolicy bypass -file ${PYENV_INSTALL_SCRIPT}"

    PYENV_ROOT="${HOME}/.pyenv/pyenv-win"
    PYENV_BIN_DIR="${PYENV_ROOT}/bin"

    export PATH="${PYENV_BIN_DIR}:${PATH}"
}

function install_python_version() {
    log_info "installing python version ${PYTHON_VERSION}"

    PYENV_BIN="$(resolve_pyenv_bin || true)"
    log_info "PYENV_BIN=${PYENV_BIN:-<empty>}"
    if [[ -z "${PYENV_BIN}" ]] || [[ ! -x "${PYENV_BIN}" ]]; then
        abort "PYENV_BIN => ${PYENV_BIN:-<empty>} not found"
    fi
    log_info "pyenv setup correctly"

    PYENV_VERSION_EXISTS="$("${PYENV_BIN}" versions --bare | grep -cx "${PYTHON_VERSION}" || true)"
    log_info "PYENV_VERSION_EXISTS=${PYENV_VERSION_EXISTS}"

    if [ "${PYENV_VERSION_EXISTS}" -ne 0 ]; then
        log_info "python version ${PYTHON_VERSION} already exists"
        exit 0
    fi

    local INSTALL_PYTHON_CMD_ARRAY=()

    ## ref: https://github.com/pyenv/pyenv/issues/2760#issuecomment-1868608898
    ## ref: https://github.com/pyenv/pyenv/issues/2416
    #    curl -Lo "$HOME/.pyenv/cache/Python-${PYTHON_VERSION}.tar.xz" \
    #        "https://registry.npmmirror.com/-/binary/python/$PYTHON_VERSION/Python-${PYTHON_VERSION}.tar.xz"
    #    #    "https://npm.taobao.org/mirrors/python/$PYTHON_VERSION/Python-$PYTHON_VERSION.tar.xz"
    #env pyenv install "${PYTHON_VERSION}"
    #env CFLAGS=-fPIC pyenv install $PYTHON_VERSION
    #env CFLAGS="-I/usr/local/openssl/include" LDFLAGS="-L/usr/local/openssl/lib" pyenv install "${PYTHON_VERSION}"
    #env CPPFLAGS="-I/usr/local/include" LDFLAGS="-L/usr/local/lib -lssl -lcrypto" CFLAGS=-fPIC pyenv install "${PYTHON_VERSION}"
    if [[ -n "${INSTALL_ON_LINUX:-}" ]]; then
        # --- Check for noexec on /tmp ---
        local TMP_PREFIX=""
        if ! check_tmp_noexec; then
            TMP_PREFIX="TMPDIR=/var/tmp "
        fi
        INSTALL_PYTHON_CMD_ARRAY+=("env ${TMP_PREFIX}")
        INSTALL_PYTHON_CMD_ARRAY+=("CPPFLAGS=\"-I/usr/include/openssl\"")
        INSTALL_PYTHON_CMD_ARRAY+=("LDFLAGS=\"-L/usr/lib64/openssl -lssl -lcrypto\"")
        INSTALL_PYTHON_CMD_ARRAY+=("CFLAGS=-fPIC ${PYENV_BIN} install -s ${PYTHON_VERSION}")
    elif [[ -n "${INSTALL_ON_MACOS:-}" ]]; then
        local brew_bin brew_prefix
        brew_bin="$(resolve_brew_bin)" || abort "Homebrew not found"
        brew_prefix="$("${brew_bin}" --prefix)"
        local build_path="${brew_prefix}/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        local readline_prefix openssl_prefix
        readline_prefix="$("${brew_bin}" --prefix readline)"
        openssl_prefix="$("${brew_bin}" --prefix openssl@3 2>/dev/null || "${brew_bin}" --prefix openssl)"

        INSTALL_PYTHON_CMD_ARRAY+=("env PATH=\"${build_path}\"")
        INSTALL_PYTHON_CMD_ARRAY+=("CFLAGS=\"-O2 -I${readline_prefix}/include -I${openssl_prefix}/include -I$(xcrun --show-sdk-path)/usr/include\"")
        INSTALL_PYTHON_CMD_ARRAY+=("LDFLAGS=\"-L${readline_prefix}/lib -L${openssl_prefix}/lib\"")
        INSTALL_PYTHON_CMD_ARRAY+=("${PYENV_BIN} install -s ${PYTHON_VERSION}")
    else
        INSTALL_PYTHON_CMD_ARRAY+=("${PYENV_BIN} install -s ${PYTHON_VERSION}")
    fi

    execute_eval_command "${INSTALL_PYTHON_CMD_ARRAY[*]}"

    mkdir -p "$HOME/.config/pip"
    [ -f "$HOME/.config/pip/pip.conf" ] && mv "$HOME/.config/pip/pip.conf" "$HOME/.config/pip/pip.conf.bak"

    log_info "Ensure pip.conf setup correctly"
    cat <<EOF >>"${HOME}/.config/pip/pip.conf"
# pip.ini (Windows)
# pip.conf (Unix, macOS)

[global]
trusted-host = pypi.org
               files.pythonhosted.org
EOF
}

function main() {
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

    if [[ -n "${INSTALL_ON_LINUX:-}" ]]; then
        setup_pyenv_linux
        log_info "update pyenv to get most recent python dist info"
        pyenv update
    fi
    if [[ -n "${INSTALL_ON_MACOS:-}" ]]; then
        setup_pyenv_macos
    fi
    if [[ -n "${INSTALL_ON_MSYS:-}" ]]; then
        setup_pyenv_msys2
        log_info "update pyenv to get most recent python dist info"
        pyenv update
    fi

    install_python_version
}

main "$@"
