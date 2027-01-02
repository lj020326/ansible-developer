#!/usr/bin/env bash

## ref: https://intoli.com/blog/exit-on-errors-in-bash-scripts/
# exit when any command fails
set -e
set -eE
set -o pipefail

CURRENT_STEP="initialization"

VERSION="2026.12.31"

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
PYENV_GLOBAL_ALIAS="${PYENV_GLOBAL_ALIAS:-global}"

REQUIRED_PYTHON_LIBS=()
#REQUIRED_PYTHON_LIBS+=("ansible-core")
REQUIRED_PYTHON_LIBS+=("ansible-core>=2.21.0,<2.22.0")
REQUIRED_PYTHON_LIBS+=("certifi")
REQUIRED_PYTHON_LIBS+=("bcrypt")
REQUIRED_PYTHON_LIBS+=("passlib")
REQUIRED_PYTHON_LIBS+=("requests")
REQUIRED_PYTHON_LIBS+=("pyyaml")
REQUIRED_PYTHON_LIBS+=("pathspec")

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

LOG_LEVEL=${LOG_INFO}

function log_error() { [ "$LOG_LEVEL" -ge "$LOG_ERROR" ] && log_message "${LOG_ERROR}" "${1}"; }
function log_warn()  { [ "$LOG_LEVEL" -ge "$LOG_WARN" ]  && log_message "${LOG_WARN}" "${1}"; }
function log_info()  { [ "$LOG_LEVEL" -ge "$LOG_INFO" ]  && log_message "${LOG_INFO}" "${1}"; }
function log_trace() { [ "$LOG_LEVEL" -ge "$LOG_TRACE" ] && log_message "${LOG_TRACE}" "${1}"; }
function log_debug() { [ "$LOG_LEVEL" -ge "$LOG_DEBUG" ] && log_message "${LOG_DEBUG}" "${1}"; }

function shell_join() {
    local arg
    printf "%s" "$1"
    shift
    for arg in "$@"; do
        printf " "
        printf "%s" "${arg// /\ }"
    done
}

function chomp() { printf "%s" "${1/"$'\n'"/}"; }
function ohai()  { printf "${tty_blue}==>${tty_bold} %s${tty_reset}\n" "$(shell_join "$@")"; }
function abort() { trap - ERR; log_error "$@"; exit 1; }
function warn()  { log_warn "$@"; }
function error() { log_error "$@"; }
function fail()  { trap - ERR; error "$@"; exit 1; }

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

    local LOG_LEVEL_STR="${LOGLEVEL_TO_STR[${LOG_MESSAGE_LEVEL}]}"
    local PADDED_LOG_LEVEL
    PADDED_LOG_LEVEL=$(printf "%-5s" "${LOG_LEVEL_STR}")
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

function is_installed() { command -v "${1}" >/dev/null 2>&1 || return 1; }

function check_required_commands() {
    missingCommands=""
    for currentCommand in "$@"; do
        is_installed "${currentCommand}" || missingCommands="${missingCommands} ${currentCommand}"
    done
    if [[ -n "${missingCommands}" ]]; then
        fail "Please install the following commands required by this script:${missingCommands}"
    fi
}

function major_minor() {
    echo "${1%%.*}.$(x="${1#*.}"; echo "${x%%.*}")"
}
function version_ge() {
    [[ "${1%.*}" -gt "${2%.*}" ]] || [[ "${1%.*}" -eq "${2%.*}" && "${1#*.}" -ge "${2#*.}" ]]
}
function test_git() {
    [[ -x "$1" ]] || return 1
    local out
    out="$("$1" --version 2>/dev/null)"
    [[ "${out}" =~ "git version "([^ ]*).* ]] && version_ge "$(major_minor "${BASH_REMATCH[1]}")" "$(major_minor "${REQUIRED_GIT_VERSION}")"
}
function test_python3() {
    [[ -x "$1" ]] || return 1
    local out ver
    out="$("$1" --version 2>/dev/null)"
    ver="${out%% (*}"
    version_ge "$(major_minor "${ver##* }")" "$(major_minor "${REQUIRED_SYSTEM_PYTHON3_VERSION}")"
}
function which() { type -P "$@"; }
function find_tool() {
    [[ $# -eq 1 ]] || return 1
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

function confirm_action() {
    local prompt_msg="${1:-Continue?}"
    local default_yes="${2:-0}"
    local tty_in="/dev/tty"
    local can_prompt_tty=0
    if [[ -r "${tty_in}" ]] && (exec 3<"${tty_in}") 2>/dev/null; then
        can_prompt_tty=1
    fi
    if [[ -n "${CI:-}" ]] || ([[ -n "${NONINTERACTIVE:-}" ]] && [[ "${can_prompt_tty}" -eq 0 ]]); then
        [[ "${default_yes}" -eq 1 ]] && return 0 || return 1
    fi
    [[ "${can_prompt_tty}" -eq 0 ]] && tty_in="/dev/stdin"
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

function load_ansibledev_config() {
    local config_file="${ANSIBLEDEV_CONFIG_FILE:-${HOME}/.ansibledev.ini}"
    local section=""
    local configured_chrome_browser_policies=""
    local configured_chrome_url_allowlist=""
    local line key value normalized_value

    if [[ -f "${config_file}" && -r "${config_file}" ]]; then
        while IFS= read -r line || [[ -n "${line}" ]]; do
            line="${line%$'\r'}"
            line="${line#"${line%%[![:space:]]*}"}"
            line="${line%"${line##*[![:space:]]}"}"
            [[ -z "${line}" || "${line}" == \#* || "${line}" == \;* ]] && continue

            if [[ "${line}" == \[*\] ]]; then
                section="${line#\[}"
                section="${section%\]}"
                section="$(printf '%s' "${section}" | tr '[:upper:]' '[:lower:]')"
                continue
            fi
            [[ "${line}" == *=* ]] || continue

            key="${line%%=*}"
            value="${line#*=}"
            key="${key#"${key%%[![:space:]]*}"}"
            key="${key%"${key##*[![:space:]]}"}"
            value="${value#"${value%%[![:space:]]*}"}"
            value="${value%"${value##*[![:space:]]}"}"
            key="$(printf '%s' "${key}" | tr '[:upper:]' '[:lower:]')"
            case "${value}" in
                \"*\" | \'*\') value="${value:1:${#value}-2}" ;;
            esac

            case "${section}:${key}" in
                features:chrome_browser_policies)
                    normalized_value="$(printf '%s' "${value}" | tr '[:upper:]' '[:lower:]')"
                    case "${normalized_value}" in
                        1 | true | yes | on) configured_chrome_browser_policies=1 ;;
                        0 | false | no | off) configured_chrome_browser_policies=0 ;;
                        *) warn "Ignoring invalid chrome_browser_policies value in ${config_file}" ;;
                    esac
                    ;;
                chrome:url_allowlist)
                    configured_chrome_url_allowlist="${value}"
                    ;;
            esac
        done < "${config_file}"
        log_info "Read optional installer settings from ${config_file}"
    elif [[ -e "${config_file}" ]]; then
        warn "Cannot read installer configuration file: ${config_file}"
    fi

    if [[ -n "${ANSIBLEDEV_CHROME_BROWSER_POLICIES+x}" ]]; then
        normalized_value="$(printf '%s' "${ANSIBLEDEV_CHROME_BROWSER_POLICIES}" | tr '[:upper:]' '[:lower:]')"
        case "${normalized_value}" in
            1 | true | yes | on) ANSIBLEDEV_CHROME_BROWSER_POLICIES=1 ;;
            0 | false | no | off) ANSIBLEDEV_CHROME_BROWSER_POLICIES=0 ;;
            *) warn "Invalid ANSIBLEDEV_CHROME_BROWSER_POLICIES value; disabling Chrome policy setup"; ANSIBLEDEV_CHROME_BROWSER_POLICIES=0 ;;
        esac
    else
        ANSIBLEDEV_CHROME_BROWSER_POLICIES="${configured_chrome_browser_policies:-0}"
    fi

    if [[ -z "${ANSIBLEDEV_CHROME_URL_ALLOWLIST+x}" ]]; then
        ANSIBLEDEV_CHROME_URL_ALLOWLIST="${configured_chrome_url_allowlist}"
    fi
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
    [[ "${BREW_UNPINNED_BY_SCRIPT}" -eq 1 ]] && return 0
    local brew_bin
    brew_bin="$(resolve_brew_bin)" || return 0
    PINNED_BREW_FORMULAE=()
    while IFS= read -r formula; do
        [[ -n "${formula}" ]] && PINNED_BREW_FORMULAE+=("${formula}")
    done < <("${brew_bin}" list --pinned 2>/dev/null || true)
    [[ ${#PINNED_BREW_FORMULAE[@]} -eq 0 ]] && return 0
    log_warn "Pinned Homebrew formulae detected: ${PINNED_BREW_FORMULAE[*]}"
    if confirm_action "Temporarily unpin [${PINNED_BREW_FORMULAE[*]}] to allow Homebrew upgrades/installs, and re-pin them afterward?" 0; then
        execute "${brew_bin}" unpin "${PINNED_BREW_FORMULAE[@]}"
        BREW_UNPINNED_BY_SCRIPT=1
    else
        log_warn "Skipping unpin of: ${PINNED_BREW_FORMULAE[*]}. Commands dependent on pinned formulae may fail."
    fi
}

function repin_brew_formulae() {
    [[ "${BREW_UNPINNED_BY_SCRIPT}" -ne 1 || ${#PINNED_BREW_FORMULAE[@]} -eq 0 ]] && return 0
    local brew_bin
    brew_bin="$(resolve_brew_bin 2>/dev/null || true)"
    [[ -z "${brew_bin}" ]] && return 0
    CURRENT_STEP="setup_macos: brew re-pin formulae"
    "${brew_bin}" pin "${PINNED_BREW_FORMULAE[@]}" || warn "Failed to re-pin formulae: ${PINNED_BREW_FORMULAE[*]}"
    BREW_UNPINNED_BY_SCRIPT=0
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
    log_info "This script will install: ${INSTALL_REPOSITORY}"
    [[ -d "${INSTALL_REPOSITORY}" ]] || execute "${MKDIR[@]}" "${INSTALL_REPOSITORY}"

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

function sync_pyenv_global_alias() {
    local pyenv_root="${PYENV_ROOT:-${HOME}/.pyenv}"
    local target_dir="${pyenv_root}/versions/${REQUIRED_VENV_PYTHON_VERSION}"
    local alias_name="${PYENV_GLOBAL_ALIAS}"
    local alias_dir="${pyenv_root}/versions/${alias_name}"
    local tmp_link="${pyenv_root}/versions/.${alias_name}.tmp.$$"

    [[ -x "${target_dir}/bin/python3" ]] || fail "pyenv target python3 not found: ${target_dir}/bin/python3"
    execute "${MKDIR[@]}" "${pyenv_root}/versions"
    ln -sfn "${target_dir}" "${tmp_link}"
    mv -Tf "${tmp_link}" "${alias_dir}" 2>/dev/null || {
        rm -rf "${alias_dir}"
        mv "${tmp_link}" "${alias_dir}"
    }
    log_info "Synced pyenv alias [${alias_name}] -> [${target_dir}]"
}

function sync_uv_python() {
    command -v uv >/dev/null 2>&1 || return 0
    execute uv python install "${REQUIRED_VENV_PYTHON_VERSION}" || warn "uv python install ${REQUIRED_VENV_PYTHON_VERSION} returned non-zero; continuing with pyenv build"
}

function setup_uv_project_env() {
    command -v uv >/dev/null 2>&1 || return 0
    local repo_venv="${INSTALL_REPOSITORY}/.venv"
    if [[ -f "${INSTALL_REPOSITORY}/uv.lock" ]]; then
        log_info "Syncing uv project environment from uv.lock..."
        (cd "${INSTALL_REPOSITORY}" && execute uv sync --frozen --python "${REQUIRED_VENV_PYTHON_VERSION}")
    elif [[ -f "${INSTALL_REPOSITORY}/pyproject.toml" ]]; then
        log_info "Syncing uv project environment from pyproject.toml..."
        (cd "${INSTALL_REPOSITORY}" && execute uv sync --python "${REQUIRED_VENV_PYTHON_VERSION}")
    else
        log_info "Creating uv project venv at ${repo_venv} and installing pinned libs..."
        execute uv venv --seed --python "${REQUIRED_VENV_PYTHON_VERSION}" "${repo_venv}"
        execute uv pip install --python "${repo_venv}/bin/python" --upgrade "${REQUIRED_PYTHON_LIBS[@]}"
    fi
}

function setup_python_env() {
    log_info "Setup pyenv (legacy/global compatibility) and uv (project/tool) python environment..."
    (
        PYENV_INSTALL_CMD_ARRAY=("bash")
        [[ "${LOG_LEVEL:-}" -ge $LOG_DEBUG ]] && PYENV_INSTALL_CMD_ARRAY+=("-x")
        PYENV_INSTALL_CMD_ARRAY+=("${INSTALL_REPOSITORY}/files/scripts/python/pyenv-install.sh" "${REQUIRED_VENV_PYTHON_VERSION}")
        execute "${PYENV_INSTALL_CMD_ARRAY[@]}"

        PYENV_ROOT="${HOME}/.pyenv"
        export PYENV_ROOT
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
        [[ -n "${PYENV_BIN}" && -x "${PYENV_BIN}" ]] || fail "pyenv not found"

        PATH="${PYENV_ROOT}/shims:$(dirname "${PYENV_BIN}"):${HOME}/.local/bin:${PATH}"
        export PATH
        sync_pyenv_global_alias

        local PYTHON_VENV_BINDIR="${PYENV_ROOT}/versions/${REQUIRED_VENV_PYTHON_VERSION}/bin"
        local PYTHON_BIN="${PYTHON_VENV_BINDIR}/python3"
        local PIP_BIN="${PYTHON_VENV_BINDIR}/pip3"
        local ANSIBLE_BIN="${PYTHON_VENV_BINDIR}/ansible"

        execute_eval_command "\"${PYENV_BIN}\" global ${REQUIRED_VENV_PYTHON_VERSION}"
        export PATH="${PYTHON_VENV_BINDIR}:${PATH}"

        execute_eval_command "${PIP_BIN} --version"
        execute_eval_command "${PYTHON_BIN} -m pip install --upgrade pip"
        execute "${PIP_BIN}" install --upgrade "${REQUIRED_PYTHON_LIBS[@]}"

        if [[ -n "${INSTALL_ON_MACOS:-}" ]] && command -v pipx >/dev/null 2>&1; then
            log_info "set up global system python env (pipx compatibility)"
            local pyx_python="${PYENV_ROOT}/versions/${REQUIRED_VENV_PYTHON_VERSION}/bin/python"
            local main_pkg="${REQUIRED_PYTHON_LIBS[0]}"
            if pipx list --short 2>/dev/null | awk -v package="${main_pkg}" '$1 == package { found = 1 } END { exit !found }'; then
                execute pipx reinstall --python "${pyx_python}" "${main_pkg}"
            else
                execute pipx install --python "${pyx_python}" "${main_pkg}"
            fi
            for pkg in "${REQUIRED_PYTHON_LIBS[@]:1}"; do
                execute pipx inject --force "${main_pkg}" "${pkg}"
            done
        fi

        sync_uv_python
        setup_uv_project_env

        if [[ "${USE_UV_TOOLS:-0}" -eq 1 ]] && command -v uv >/dev/null 2>&1; then
            local main_pkg="${REQUIRED_PYTHON_LIBS[0]}"
            local with_args=()
            local pkg
            for pkg in "${REQUIRED_PYTHON_LIBS[@]:1}"; do
                with_args+=(--with "${pkg}")
            done
            execute uv tool install --force --python "${REQUIRED_VENV_PYTHON_VERSION}" "${main_pkg}" "${with_args[@]}"
        fi

        eval "${ANSIBLE_BIN} --version"
    ) || exit 1
}

function sync_macos_scripts() {
    [[ "$(uname -s)" == "Darwin" ]] || return 0
    local src_dir="${INSTALL_REPOSITORY}/files/scripts/mac_os"
    local dst_dir="${HOME}/bin"
    [[ -d "${src_dir}" ]] || return 0
    execute "${MKDIR[@]}" "${dst_dir}"
    execute rsync -av --include='*.py' --include='*.sh' --exclude='*' "${src_dir}/" "${dst_dir}/"
    local sync_script="${dst_dir}/sync-macos-ca-bundle.py"
    [[ -f "${sync_script}" ]] && execute chmod 0755 "${sync_script}"
}

function sync_user_macos_ca_bundle() {
    [[ "$(uname -s)" == "Darwin" ]] || return 0
    local target_user="${SUDO_USER:-${USER}}"
    local target_home
    target_home="$(dscl . -read "/Users/${target_user}" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
    target_home="${target_home:-${HOME}}"

    local cache_dir="${target_home}/.cache/dettonville"
    local bundle_path="${cache_dir}/macos-ca-bundle.pem"
    local script_path="${target_home}/bin/sync-macos-ca-bundle.py"
    [[ -f "${script_path}" ]] || script_path="${INSTALL_REPOSITORY}/files/scripts/mac_os/sync-macos-ca-bundle.py"

    mkdir -p "${cache_dir}"
    if [[ "$(id -u)" -eq 0 && -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
        chown -R "${target_user}:staff" "${target_home}/.cache" 2>/dev/null || true
        su -l "${target_user}" -c "MACOS_CA_BUNDLE_PATH='${bundle_path}' python3 '${script_path}' --force >/dev/null" || \
            warn "Failed to refresh user CA bundle for ${target_user}"
        chown -R "${target_user}:staff" "${target_home}/.cache" 2>/dev/null || true
    else
        MACOS_CA_BUNDLE_PATH="${bundle_path}" python3 "${script_path}" --force >/dev/null || \
            warn "Failed to refresh user CA bundle"
    fi
}

function setup_cacerts() {
    log_info "Setup CA certs..."
    local script_path="${INSTALL_REPOSITORY}/files/scripts/certs/install-cacerts.sh"
    local target_user="${SUDO_USER:-${USER}}"
    local target_home="${HOME}"
    local args=()
    if [[ "${LOG_LEVEL:-}" -gt $LOG_INFO ]]; then
        args+=("-L" "${LOGLEVEL_TO_STR[${LOG_LEVEL}]}")
    fi
    execute sudo -v
    execute sudo env "SUDO_USER=${target_user}" "TARGET_HOME=${target_home}" "${script_path}" "${args[@]}"
    sync_user_macos_ca_bundle
}

function setup_user_env() {
    log_info "Setup user bash environment..."
    ( eval "${INSTALL_REPOSITORY}/sync-bashenv.sh" ) || exit 1
}

## ref: https://medium.com/@michael.schladt/bringing-gnu-linux-tools-to-windows-w-msys2-f663f89d8d08
function setup_windows_apps() {
    log_info "Setup windows environment..."
    pacman --noconfirm -Syu && pacman --noconfirm -S --needed base-devel mingw-w64-i686-toolchain mingw-w64-x86_64-toolchain git
}

function sync_launchagents() {
    log_info "Ensuring launch agents..."
    local src_dir="${INSTALL_REPOSITORY}/files/scripts/mac_os/launchagents"
    local dst_dir="${HOME}/Library/LaunchAgents"
    local python_bin="${PYENV_ROOT:-${HOME}/.pyenv}/versions/${PYENV_GLOBAL_ALIAS}/bin/python3"
    local uid_val
    uid_val="$(id -u)"

    [[ -d "${src_dir}" ]] || { warn "LaunchAgents directory not found: ${src_dir}"; return 0; }
    [[ -x "${python_bin}" ]] || fail "Global pyenv python3 not found: ${python_bin}"

    execute "${MKDIR[@]}" "${dst_dir}"

    local sync_script_src="${INSTALL_REPOSITORY}/files/scripts/python/sync-records-bidirectional.py"
    if [[ -f "${sync_script_src}" ]]; then
        execute "${MKDIR[@]}" "${HOME}/bin"
        ln -sfn "${sync_script_src}" "${HOME}/bin/sync-records-bidirectional.py"
        execute chmod +x "${sync_script_src}"
    fi

    local plist base label dst_plist tmp_plist
    for plist in "${src_dir}"/*.plist; do
        [[ -e "${plist}" ]] || continue
        base="$(basename "${plist}")"
        label="${base%.plist}"
        dst_plist="${dst_dir}/${base}"
        tmp_plist="${dst_plist}.tmp.$$"

        sed "s|__PYTHON_BIN__|${python_bin}|g" "${plist}" > "${tmp_plist}"
        mv "${tmp_plist}" "${dst_plist}"
        execute chmod 644 "${dst_plist}"
        execute plutil -lint "${dst_plist}"

        if launchctl print "gui/${uid_val}/${label}" >/dev/null 2>&1; then
            launchctl bootout "gui/${uid_val}" "${dst_plist}" >/dev/null 2>&1 || true
        fi
        launchctl bootstrap "gui/${uid_val}" "${dst_plist}" || warn "Failed to bootstrap ${label} (may require active GUI session)"
    done
}

function setup_macos_env() {
    [[ "$(uname -s)" == "Darwin" ]] || return 0
    sync_macos_scripts
    sync_launchagents

    # Best-effort check for the Login Items -> System Settings "data" volume entry
    if [[ ! -d "/Volumes/data" ]]; then
        warn "SMB share /Volumes/data is not currently mounted; verify Keychain credentials and Login Items -> System Settings -> Open at Login (data)."
    fi
}

function setup_macos_apps() {
    CURRENT_STEP="setup_macos_apps: brew upgrade"
    local brew_bin brew_prefix
    brew_bin="$(resolve_brew_bin)" || fail "Homebrew not found"
    brew_prefix="$("${brew_bin}" --prefix)"
    export PATH="${brew_prefix}/bin:${brew_prefix}/sbin:${PATH}"
    BREW_BASH="${BREW_BASH:-${brew_prefix}/bin/bash}"
    export HOMEBREW_NO_AUTO_UPDATE=1

    unpin_brew_formulae
    "${brew_bin}" upgrade || warn "brew upgrade returned non-zero; continuing..."

    CURRENT_STEP="setup_macos_apps: install-macos-apps.sh"
    local macos_apps_script="${INSTALL_REPOSITORY}/files/scripts/mac_os/install-macos-apps.sh"
    [[ -f "${macos_apps_script}" ]] || fail "macOS app installer not found: ${macos_apps_script}"
    execute env \
        "BREW=${brew_bin}" \
        "ANSIBLEDEV_CHROME_BROWSER_POLICIES=${ANSIBLEDEV_CHROME_BROWSER_POLICIES}" \
        "ANSIBLEDEV_CHROME_URL_ALLOWLIST=${ANSIBLEDEV_CHROME_URL_ALLOWLIST}" \
        "${BREW_BASH}" "${macos_apps_script}"

    repin_brew_formulae

    local FLYLINE_DYLIB="${HOME}/.local/lib/libflyline.dylib"
    if [[ -f "${FLYLINE_DYLIB}" ]] && "${BREW_BASH}" -c "enable -f '${FLYLINE_DYLIB}' flyline" &>/dev/null; then
        log_info "Flyline is already installed and functional. Skipping build."
    else
        echo "Install flyline - Inline command completion & immediate suggestion generation..."
        curl -sSfL https://github.com/HalFrgrd/flyline/releases/latest/download/install.sh | "${BREW_BASH}" -s --
    fi
}

function setup_linux_packages() {
    if command -v dnf >/dev/null 2>&1; then sudo dnf install -y openssl-devel
    elif command -v yum >/dev/null 2>&1; then sudo yum install -y openssl-devel
    elif command -v apt-get >/dev/null 2>&1; then sudo apt-get install -y libssl-dev
    fi
}

function usage() {
    cat <<EOS
Ansible Developer Environment Installer
Usage: [NONINTERACTIVE=1] [CI=1] ${SCRIPT_NAME} [options]
    -L [ERROR|WARN|INFO|TRACE|DEBUG] : log level
    -r [GIT_REMOTE_URL]              : git remote url
    -G                               : skip git repository setup
    -h, --help                       : display help
EOS
    exit "${1:-0}"
}

function main() {
    [[ -n "${BASH_VERSION:-}" ]] || abort "Bash is required."
    while getopts "L:r:Gvh" opt; do
        case "${opt}" in
        L) set_log_level "${OPTARG}" ;;
        r) GIT_REMOTE_URL="${OPTARG}" ;;
        G) INSTALL_GIT_REPO=0 ;;
        v) echo "${VERSION}" && exit ;;
        h | \?) usage ;;
        *) warn "Unrecognized option: ${opt}"; usage 1 ;;
        esac
    done

    load_ansibledev_config
    INSTALL_GIT_REMOTE="${GIT_REMOTE_URL:-$INSTALL_GIT_REMOTE_DEFAULT}"
    check_required_commands python3 rsync

    [[ -z "${USER:-}" ]] && USER="$(chomp "$(id -un)")" && export USER
    PLATFORM_OS=$(uname -s | tr "[:upper:]" "[:lower:]")

    case "${PLATFORM_OS}" in
    darwin*) INSTALL_ON_MACOS=1 ;;
    cygwin* | mingw64* | mingw32* | msys*) INSTALL_ON_MSYS=1 ;;
    *) abort "Unsupported OS: ${PLATFORM_OS}" ;;
    esac

    USABLE_GIT=/usr/bin/git

    if [[ "${INSTALL_GIT_REPO:-}" -eq 1 ]]; then
        CURRENT_STEP="install_git_repo"
        install_git_repo
    else
        log_info "Skipping git repository setup (INSTALL_GIT_REPO=${INSTALL_GIT_REPO})."
    fi

    if [[ -n "${INSTALL_ON_MACOS:-}" ]]; then
        CURRENT_STEP="setup_macos_apps"
        setup_macos_apps
    fi
    if [[ -n "${INSTALL_ON_MSYS:-}" ]]; then
        CURRENT_STEP="setup_windows_apps"
        setup_windows_apps
    fi

    CURRENT_STEP="setup_python_env"
    setup_python_env

    if [[ -n "${INSTALL_ON_MACOS:-}" ]]; then
        CURRENT_STEP="setup_macos_env"
        setup_macos_env
    fi

    CURRENT_STEP="setup_cacerts"
    setup_cacerts

    CURRENT_STEP="setup_user_env"
    setup_user_env

    log_info "Installation successful!"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
