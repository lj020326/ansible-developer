#!/usr/bin/env bash

VERSION="2026.12.3"

GIT_LOCAL_DEFAULT_BRANCH=main
GIT_PUBLIC_BRANCH=public
GIT_REMOVE_CACHED_FILES=0
#GIT_COMMIT_NUM_DAYS_AGE_LIMIT=30
GIT_COMMIT_NUM_DAYS_AGE_LIMIT=10
SQUASH_TODAY_ONLY=0
SYNC_TAGS=0
NON_INTERACTIVE=0
FORCE_PUBLIC_WINS="${FORCE_PUBLIC_WINS:-0}"
DRY_RUN="${DRY_RUN:-false}"
AUTO_FF_MAIN=1

# Exit on error
set -e

SCRIPT_NAME="$(basename "$0")"
REPO_DIR="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
TEMP_DIR=""
EXCLUDE_TEMP_DIR=""
RSYNC_EXCLUDE_FILE=""

PUBLIC_GITIGNORE=.gitignore.pub
PUBLIC_GITMODULES=.gitmodules.pub
INTERNAL_GITMODULES=.gitmodules.int

# Exclude/Ignore Arrays
EXCLUDES_ARRAY=('.git' '.gitmodule')
IGNORE_ARRAY=('.git')

# Rollback tracking state
SYNC_BACKUP_REF=""
SYNC_BACKUP_BRANCH=""
SYNC_STASH_CREATED=0
SYNC_STASH_BEFORE_COUNT=0

#### LOGGING RELATED
LOG_ERROR=0
LOG_WARN=1
LOG_FAILED=2
LOG_SUCCESS=3
LOG_INFO=4
LOG_TRACE=5
LOG_DEBUG=6

declare -A LOGLEVEL_TO_STR
LOGLEVEL_TO_STR["${LOG_ERROR}"]="ERROR"
LOGLEVEL_TO_STR["${LOG_WARN}"]="WARN"
LOGLEVEL_TO_STR["${LOG_FAILED}"]="FAILED"
LOGLEVEL_TO_STR["${LOG_SUCCESS}"]="SUCCESS"
LOGLEVEL_TO_STR["${LOG_INFO}"]="INFO"
LOGLEVEL_TO_STR["${LOG_TRACE}"]="TRACE"
LOGLEVEL_TO_STR["${LOG_DEBUG}"]="DEBUG"

# string formatters
# Force color if FORCE_COLOR is set, otherwise auto-detect TTY
if [[ -n "${FORCE_COLOR:-}" ]] || [[ -t 1 ]]; then
    tty_escape() { printf "\033[%sm" "$1"; }
else
    tty_escape() { :; }
fi
tty_mkbold() { tty_escape "1;$1"; }
# shellcheck disable=SC2034
tty_underline="$(tty_escape "4;39")"
tty_dim_grey="$(tty_escape "2;39")"
tty_red="$(tty_mkbold 31)"
tty_green="$(tty_mkbold 32)"
tty_yellow="$(tty_mkbold 33)"
tty_blue="$(tty_mkbold 34)"
# shellcheck disable=SC2034
tty_magenta="$(tty_mkbold 35)"
# shellcheck disable=SC2034
tty_cyan="$(tty_mkbold 36)"
tty_bold="$(tty_mkbold 39)"
tty_reset="$(tty_escape 0)"

function reverse_array() {
    local -n array_source_ref=$1
    local -n reversed_array_ref=$2
    local key value
    for key in "${!array_source_ref[@]}"; do
        value="${array_source_ref[$key]}"
        # shellcheck disable=SC2034
        reversed_array_ref["$value"]="$key"
    done
}

declare -A LOGLEVELSTR_TO_LEVEL
reverse_array LOGLEVEL_TO_STR LOGLEVELSTR_TO_LEVEL

LOG_LEVEL_IDX=${LOG_INFO}
LOG_LEVEL_PADDING_LENGTH=7
#LOG_INCLUDE_INVOKER=true
LOG_PAD_LEVEL=true

# --- Logging Functions ---

function _log_message() {
    local log_message_level="${1}"
    local log_message="${2}"
    local log_prefix="${3:-}"

    if ((log_message_level > LOG_LEVEL_IDX)); then
        return 0
    fi

    local log_level_str="${LOGLEVEL_TO_STR[$log_message_level]}"
    [[ -z "$log_level_str" ]] && {
        echo "Unknown level: $log_message_level" >&2
        return 1
    }

    local log_level_display="${log_level_str}"
    if [[ "${LOG_PAD_LEVEL:-false}" = "true" ]] || [[ "${LOG_PAD_LEVEL:-0}" = "1" ]]; then
        printf -v log_level_display "%-${LOG_LEVEL_PADDING_LENGTH}s" "${log_level_str}"
    fi

    local log_context=""
    local _log_tty_color="${tty_reset}"

    if [ -n "${BASH_VERSION:-}" ]; then
        local script_path="${BASH_SOURCE[2]##*/}"

        # Build Call Stack: skip _log_message (0) and wrapper (1)
        local stack_parts=("${FUNCNAME[@]:2}")
        local call_stack=""

        for ((i = ${#stack_parts[@]} - 1; i >= 0; i--)); do
            local func="${stack_parts[i]}"

            # Normalize 'source' to 'main' or keep existing 'main'
            if [[ "$func" == "main" || "$func" == "source" ]]; then
                # Only add 'main' if it's the first thing in our built stack
                if [[ -z "$call_stack" ]]; then
                    call_stack="main"
                fi
            else
                # Add real function names, separated by colons
                [[ -n "$call_stack" ]] && call_stack+=":"
                call_stack+="$func"
            fi
        done

        # If call_stack is empty (called from top-level), just use the script name
        # Otherwise, append the stack with parentheses
        local func_context=""
        if [[ -n "$call_stack" ]]; then
            func_context="${call_stack%:}()"
        fi

        local line_no="${BASH_LINENO[1]}"

        case "${log_message_level}" in
        "$LOG_DEBUG")
            _log_tty_color="${tty_dim_grey}"
            log_context="${func_context}[${line_no}]"
            ;;
        "$LOG_TRACE")
            _log_tty_color="${tty_blue}"
            log_context="${func_context}[${line_no}]"
            ;;
        "$LOG_SUCCESS")
            _log_tty_color="${tty_green}"
            log_context="${func_context}"
            ;;
        "$LOG_FAILED")
            _log_tty_color="${tty_red}"
            log_context="${func_context}"
            ;;
        "$LOG_WARN")
            _log_tty_color="${tty_yellow}"
            log_context="${func_context}"
            ;;
        "$LOG_ERROR")
            _log_tty_color="${tty_red}"
            log_context="${func_context}[${line_no}]"
            ;;
        *)
            _log_tty_color="${tty_reset}"
            log_context="${func_context}"
            ;;
        esac
    else
        log_context="$(basename "$0")"
    fi

    [[ "${LOG_INCLUDE_INVOKER:-false}" = "true" ]] || [[ "${LOG_INCLUDE_INVOKER:-0}" = "1" ]] && log_context="${script_path}=>${log_context}"
    [[ -n "${log_prefix}" ]] && log_context="${log_prefix}::${log_context}"

    printf "[%s] ${_log_tty_color}%s %s${tty_reset}\n" "$log_level_display" "$log_context" "$log_message"
}

# Wrapper Functions with Prefix Support
log() { _log_message "${LOG_INFO}" "$1" "${2:-}"; }
log_debug() { _log_message "${LOG_DEBUG}" "$1" "${2:-}"; }
log_trace() { _log_message "${LOG_TRACE}" "$1" "${2:-}"; }
log_info() { _log_message "${LOG_INFO}" "$1" "${2:-}"; }
log_success() { _log_message "${LOG_SUCCESS}" "$1" "${2:-}"; }
log_failed() { _log_message "${LOG_FAILED}" "$1" "${2:-}"; }
log_warn() { _log_message "${LOG_WARN}" "$1" "${2:-}"; }
log_error() { _log_message "${LOG_ERROR}" "$1" "${2:-}"; }

function ohai() { printf "${tty_blue}==>${tty_bold} %s${tty_reset}\n" "$*"; }
function abort() {
    log_error "$1"
    exit 1
}
function warn() { log_warn "$1"; }
function error() { log_error "$1"; }
function fail() {
    error "$1"
    exit 1
}

function set_log_level() {
    local level_idx="${LOGLEVELSTR_TO_LEVEL[${1^^}]}" # ^^ makes it case-insensitive
    if [[ -n "$level_idx" ]]; then
        LOG_LEVEL_IDX="$level_idx"
    else
        abort "Unknown log level: [$1]"
    fi
}

function check_bash_version() {
    local min_major=4
    local current_major="${BASH_VERSINFO[0]:-0}"
    if ((current_major < min_major)); then
        abort "Bash ${min_major}.0+ is required (detected ${BASH_VERSION:-unknown}). On macOS, run with Homebrew bash (e.g. /opt/homebrew/bin/bash)."
    fi
}

# --- Remote & Branch Reconciliation ---

function has_remote() {
    local remote_name="$1"
    git -C "${REPO_DIR}" remote get-url "${remote_name}" >/dev/null 2>&1
}

function fetch_configured_remotes() {
    local remote_name
    for remote_name in origin github; do
        if has_remote "${remote_name}"; then
            log_info "Fetching --prune from remote '${remote_name}'..."
            git -C "${REPO_DIR}" fetch --prune "${remote_name}" || abort "Failed to fetch from '${remote_name}'"
        fi
    done
}

function reconcile_default_branch() {
    local branch="${GIT_LOCAL_DEFAULT_BRANCH}"
    local remote_name="origin"
    local remote_ref="refs/remotes/${remote_name}/${branch}"
    local counts ahead behind

    if ! git -C "${REPO_DIR}" show-ref --verify --quiet "refs/heads/${branch}"; then
        abort "Local default branch '${branch}' does not exist."
    fi

    if ! git -C "${REPO_DIR}" show-ref --verify --quiet "${remote_ref}"; then
        log_debug "Remote tracking ref '${remote_ref}' not found; skipping default branch comparison."
        return 0
    fi

    counts=$(git -C "${REPO_DIR}" rev-list --left-right --count "${branch}...${remote_ref}")
    ahead=$(awk '{print $1}' <<<"${counts}")
    behind=$(awk '{print $2}' <<<"${counts}")
    log_info "Branch '${branch}' vs '${remote_name}/${branch}': ahead=${ahead}, behind=${behind}"

    if ((ahead > 0 && behind > 0)); then
        abort "Local '${branch}' has diverged from '${remote_name}/${branch}' (ahead=${ahead}, behind=${behind}). Reconcile manually before syncing."
    fi

    if ((ahead == 0 && behind > 0)); then
        if [[ "${AUTO_FF_MAIN}" -eq 1 ]]; then
            log_info "Fast-forwarding local '${branch}' to '${remote_name}/${branch}'..."
            git -C "${REPO_DIR}" merge --ff-only --no-edit "${remote_ref}" "${branch}" 2>/dev/null ||
                git -C "${REPO_DIR}" update-ref "refs/heads/${branch}" "${remote_ref}"
        else
            abort "Local '${branch}' is behind '${remote_name}/${branch}' by ${behind} commit(s). Pull/fast-forward before syncing."
        fi
    fi
}

# --- Rollback Helpers ---

function create_sync_backup() {
    local branch="$1"
    if git -C "${REPO_DIR}" rev-parse --verify "refs/heads/${branch}" >/dev/null 2>&1; then
        SYNC_BACKUP_BRANCH="${branch}"
        SYNC_BACKUP_REF="refs/sync-backup/${branch}"
        git -C "${REPO_DIR}" update-ref "${SYNC_BACKUP_REF}" "refs/heads/${branch}"
        log_debug "Saved rollback ref ${SYNC_BACKUP_REF} ($(git -C "${REPO_DIR}" rev-parse --short "${SYNC_BACKUP_REF}"))"
    fi
}

function restore_sync_backup() {
    if [[ -n "${SYNC_BACKUP_REF}" && -n "${SYNC_BACKUP_BRANCH}" ]]; then
        if git -C "${REPO_DIR}" show-ref --verify --quiet "${SYNC_BACKUP_REF}"; then
            log_warn "Restoring '${SYNC_BACKUP_BRANCH}' to rollback ref ${SYNC_BACKUP_REF}..."
            git -C "${REPO_DIR}" checkout -f "${SYNC_BACKUP_BRANCH}" >/dev/null 2>&1 || true
            git -C "${REPO_DIR}" reset --hard "${SYNC_BACKUP_REF}" >/dev/null 2>&1 || true
            git -C "${REPO_DIR}" update-ref -d "${SYNC_BACKUP_REF}" >/dev/null 2>&1 || true
            SYNC_BACKUP_REF=""
            SYNC_BACKUP_BRANCH=""
        fi
    fi
}

function clear_sync_backup() {
    if [[ -n "${SYNC_BACKUP_REF}" ]]; then
        git -C "${REPO_DIR}" update-ref -d "${SYNC_BACKUP_REF}" >/dev/null 2>&1 || true
        SYNC_BACKUP_REF=""
        SYNC_BACKUP_BRANCH=""
    fi
}

# --- Core Logic Functions ---

function git_commit_push() {
    local LOCAL_BRANCH REMOTE_AND_BRANCH REMOTE_NAME REMOTE_BRANCH
    LOCAL_BRANCH="$(git -C "${REPO_DIR}" symbolic-ref --short HEAD)"
    REMOTE_AND_BRANCH=$(git -C "${REPO_DIR}" rev-parse --abbrev-ref "${LOCAL_BRANCH}@{upstream}")
    IFS=/ read -r REMOTE_NAME REMOTE_BRANCH <<<"${REMOTE_AND_BRANCH}"
    log_info "Staging changes on '${LOCAL_BRANCH}'..."
    git -C "${REPO_DIR}" add -A || true
    log_info "Committing changes on '${LOCAL_BRANCH}'..."
    git -C "${REPO_DIR}" commit -am "Sync: Automated sync from main to public branch." || true
    log_info "Pushing '${LOCAL_BRANCH}' to '${REMOTE_NAME}/${REMOTE_BRANCH}'..."
    git -C "${REPO_DIR}" push --force-with-lease "${REMOTE_NAME}" "${LOCAL_BRANCH}:${REMOTE_BRANCH}" || true
}

# ──────────────────────────────────────────────────────────────────────────────
# Tag Synchronization Logic
# ──────────────────────────────────────────────────────────────────────────────
function sync_tags() {
    local source_branch="$1"
    local target_branch="$2"
    local remote_name="${3:-origin}"

    if [[ "${SYNC_TAGS}" -ne 1 ]]; then
        log_info "Skipping tag sync (enable with -T to force-retag merged tags onto ${target_branch})."
        return 0
    fi

    log_warn "Force-retagging merged tags from ${source_branch} onto ${target_branch} HEAD (release tags may be rewritten)."
    git -C "${REPO_DIR}" fetch --tags "${remote_name}" 2>/dev/null || true

    # Get the latest HEAD commit of the target branch
    local target_head
    target_head=$(git -C "${REPO_DIR}" rev-parse "${target_branch}" 2>/dev/null || echo "")
    if [[ -z "${target_head}" ]]; then
        log_warn "Could not resolve HEAD for ${target_branch}. Skipping tag sync."
        return 0
    fi

    # Read tags present on source branch
    local tags_to_push=()
    local tag_name
    while read -r tag_name; do
        [[ -z "${tag_name}" ]] && continue

        # Attach tag pointing directly to target_branch HEAD commit if target branch history is squashed
        if git -C "${REPO_DIR}" rev-parse --verify "${tag_name}" >/dev/null 2>&1; then
            log_info "Re-tagging '${tag_name}' onto current ${target_branch} commit (${target_head:0:7})"
            git -C "${REPO_DIR}" tag -f "${tag_name}" "${target_head}"
            tags_to_push+=("${tag_name}")
        fi
    done < <(git -C "${REPO_DIR}" tag --merged "${source_branch}" 2>/dev/null)

    if [ ${#tags_to_push[@]} -gt 0 ]; then
        log_info "Pushing updated tags to ${remote_name}: ${tags_to_push[*]}"
        git -C "${REPO_DIR}" push -f "${remote_name}" "${tags_to_push[@]}" || log_warn "Failed pushing tags to ${remote_name}."
        log_success "Tags successfully synchronized."
    else
        log_info "No tags found to synchronize."
    fi
}

# ──────────────────────────────────────────────────────────────────────────────
# Rollback-Protected Squash Logic
# ──────────────────────────────────────────────────────────────────────────────
function squash_commits() {
    local branch="$1"
    local squash_msg="${2:-"Sync: Automated sync from main to public branch."}"

    # Make sure we're on the correct branch
    git -C "${REPO_DIR}" checkout "${branch}" || abort "Cannot checkout ${branch}"
    create_sync_backup "${branch}"

    if [ "$SQUASH_TODAY_ONLY" -eq 1 ]; then
        # --- MODE: SQUASH TODAY ONLY (-t) ---
        local head_is_today
        head_is_today=$(git -C "${REPO_DIR}" log -1 --since=midnight --pretty=format:%H)
        if [[ -z "$head_is_today" ]]; then
            log_info "No commits today on ${branch} -> creating first daily commit."
            git -C "${REPO_DIR}" add -A
            if ! git -C "${REPO_DIR}" diff --cached --quiet; then
                if ! git -C "${REPO_DIR}" commit -m "${squash_msg}"; then
                    restore_sync_backup
                    abort "Daily commit failed"
                fi
            fi
            clear_sync_backup
            return 0
        fi
        local first_today
        first_today=$(git -C "${REPO_DIR}" log --since=midnight --pretty=format:%H --reverse | head -n 1)
        log_info "Squashing existing daily commits into one..."

        # Check if first_today has a parent
        if git -C "${REPO_DIR}" rev-parse --verify "${first_today}^" >/dev/null 2>&1; then
            git -C "${REPO_DIR}" reset --soft "${first_today}^"
        else
            git -C "${REPO_DIR}" update-ref -d HEAD
        fi
    else
        # --- MODE: DEFAULT (Squash into last existing commit with age check) ---
        if ! git -C "${REPO_DIR}" rev-parse --verify HEAD >/dev/null 2>&1; then
            log_info "No history found on ${branch} → creating initial commit"
            git -C "${REPO_DIR}" add -A
            if ! git -C "${REPO_DIR}" commit -m "${squash_msg}"; then
                restore_sync_backup
                abort "Initial commit failed"
            fi
            clear_sync_backup
            return 0
        fi

        # Age Check Logic
        local last_ts age_days create_new
        last_ts=$(git -C "${REPO_DIR}" log -1 --format=%ct)
        age_days=$((($(date +%s) - last_ts) / 86400))
        create_new=0

        log_info "Last commit age: ${age_days} days (Limit: ${GIT_COMMIT_NUM_DAYS_AGE_LIMIT})"

        if [ "$age_days" -gt "$GIT_COMMIT_NUM_DAYS_AGE_LIMIT" ]; then
            log_warn "Last commit is ${age_days} days old (limit: ${GIT_COMMIT_NUM_DAYS_AGE_LIMIT})."
            if [ "$NON_INTERACTIVE" -eq 1 ]; then
                log_info "Non-interactive mode: Defaulting to NEW commit due to age limit."
                create_new=1
            else
                read -rp "Create a NEW commit instead of squashing? [y/N] " -n 1 -r </dev/tty
                echo
                [[ $REPLY =~ ^[Yy]$ ]] && create_new=1
            fi
        fi

        if [ "$create_new" -eq 0 ]; then
            log_info "Squashing changes into last existing commit..."

            # Check total commit count to prevent 'HEAD^' error on single-commit repositories
            local commit_count
            commit_count=$(git -C "${REPO_DIR}" rev-list --count HEAD)

            if [ "$commit_count" -gt 1 ]; then
                git -C "${REPO_DIR}" reset --soft HEAD^
            else
                log_info "Single commit detected; softening HEAD via ref update..."
                git -C "${REPO_DIR}" update-ref -d HEAD
            fi
        else
            log_info "Creating a new history entry..."
        fi
    fi

    git -C "${REPO_DIR}" add -A
    if ! git -C "${REPO_DIR}" commit -m "${squash_msg}"; then
        restore_sync_backup
        abort "Squash commit failed (branch restored from backup)"
    fi

    clear_sync_backup
    log_success "Sync changes consolidated."
    return 0
}

# ──────────────────────────────────────────────────────────────────────────────
# Improved git commit + push logic
# ──────────────────────────────────────────────────────────────────────────────
function git_commit_push_squash() {
    local branch="$1"
    local remote_name="$2"
    local remote_branch="$3"
    local remote_ref="refs/remotes/${remote_name}/${remote_branch}"
    local expected_remote_oid=""
    local -a push_cmd

    if ! squash_commits "${branch}"; then
        log_info "No new changes to push or squash failed."
        return 0
    fi

    # --- 3. Safer Force Push ---
    # --force-with-lease:
    #   Ensures we don't overwrite work on the remote that
    #   we haven't fetched yet (someone else pushed to public).
    push_cmd=(git -C "${REPO_DIR}" push)
    if git -C "${REPO_DIR}" show-ref --verify --quiet "${remote_ref}"; then
        expected_remote_oid=$(git -C "${REPO_DIR}" rev-parse "${remote_ref}")
        push_cmd+=("--force-with-lease=refs/heads/${remote_branch}:${expected_remote_oid}")
    else
        push_cmd+=("--force-with-lease")
    fi
    push_cmd+=("${remote_name}" "${branch}:${remote_branch}")

    log_info "Pushing to ${remote_name}/${remote_branch} using force-with-lease..."

    if "${push_cmd[@]}"; then
        log_success "Successfully pushed sync changes to ${remote_name}/${remote_branch}"
        # Synchronize tags after successful push
        sync_tags "${GIT_LOCAL_DEFAULT_BRANCH}" "${branch}" "${remote_name}"
    else
        log_error "Push failed! The remote branch has changes you don't have locally or lease check failed."
        log_failed "Please 'git fetch ${remote_name}' and inspect the differences before retrying."
        exit 1
    fi
}

function build_rsync_exclude_file() {
    if [[ -z "${RSYNC_EXCLUDE_FILE}" ]]; then
        abort "RSYNC_EXCLUDE_FILE is not initialized."
    fi
    : >"${RSYNC_EXCLUDE_FILE}"
    printf '%s\n' "${IGNORE_ARRAY[@]}" >>"${RSYNC_EXCLUDE_FILE}"
}

function run_ruff_format() {
    if ! command -v pre-commit >/dev/null 2>&1; then
        abort "pre-commit is required to format the public branch before syncing."
    fi

    log_info "Running Ruff format across all files before creating the public commit..."
    if (cd "${REPO_DIR}" && pre-commit run ruff-format --all-files); then
        return 0
    fi

    log_warn "Ruff updated these files:"
    local formatted_files
    formatted_files=$(git -C "${REPO_DIR}" diff --name-only)
    if [[ -n "${formatted_files}" ]]; then
        printf '%s\n' "${formatted_files}"
    fi

    log_info "Running Ruff format again to verify the result..."
    if (cd "${REPO_DIR}" && pre-commit run ruff-format --all-files); then
        log_success "Ruff formatting is clean."
    else
        abort "Ruff formatting still fails after the formatting pass; refusing to sync."
    fi
}

resolve_public_submodule_sha() {
    local sub_url="$1"
    local sub_branch="${2:-}"
    local sha=""

    if [[ -z "${sub_url}" ]]; then
        return 1
    fi

    if [[ -n "${sub_branch}" ]]; then
        sha=$(git ls-remote "${sub_url}" "refs/heads/${sub_branch}" 2>/dev/null | awk '{print $1}' | head -n 1)
    fi
    if [[ -z "${sha}" ]]; then
        sha=$(git ls-remote "${sub_url}" "refs/heads/main" "refs/heads/master" 2>/dev/null | awk '{print $1}' | head -n 1)
    fi
    if [[ -z "${sha}" ]]; then
        sha=$(git ls-remote "${sub_url}" "HEAD" 2>/dev/null | awk '{print $1}' | head -n 1)
    fi

    [[ -n "${sha}" ]] && printf '%s\n' "${sha}"
}

reinit_public_submodule() {
    local repo_dir="$1"
    local sub_name="$2"
    local sub_path="$3"
    local sub_url="$4"
    local sub_branch="${5:-main}"

    if [[ -z "${sub_path}" || "${sub_path}" == /* || "${sub_path}" =~ (^|/)\.\.?(/|$) ]]; then
        log_error "Refusing to remove public submodule with unsafe path '${sub_path}'."
        return 1
    fi

    log_warn "Re-creating/re-initializing public submodule '${sub_name}' at '${sub_path}' from ${sub_url}"
    git -C "${repo_dir}" submodule deinit -f -- "${sub_path}" 2>/dev/null || true
    rm -rf -- "${repo_dir:?}/.git/modules/${sub_path:?}" "${repo_dir:?}/${sub_path:?}"
    git -C "${repo_dir}" config -f .gitmodules "submodule.${sub_name}.url" "${sub_url}"
    git -C "${repo_dir}" submodule sync -- "${sub_path}" || true

    if [[ -n "${sub_branch}" ]]; then
        git -C "${repo_dir}" submodule update --init --recursive --depth 1 -b "${sub_branch}" -- "${sub_path}" ||
            git -C "${repo_dir}" submodule update --init --recursive -- "${sub_path}"
    else
        git -C "${repo_dir}" submodule update --init --recursive -- "${sub_path}"
    fi

    git -C "${repo_dir}" -C "${sub_path}" remote set-url origin "${sub_url}" 2>/dev/null || true
}

# Function to update the public branch
function sync_public_branch() {
    local REPO_DIR="$1"
    local PUBLIC_BRANCH="$2"

    log_info "Stashing any local changes on the current branch."
    local before_stash_count after_stash_count
    before_stash_count=$(git -C "${REPO_DIR}" stash list | wc -l | tr -d ' ')
    SYNC_STASH_BEFORE_COUNT="${before_stash_count}"
    git -C "${REPO_DIR}" stash push -u -m "Stash before sync to ${PUBLIC_BRANCH}" ||
        abort "Failed to stash local changes."
    after_stash_count=$(git -C "${REPO_DIR}" stash list | wc -l | tr -d ' ')
    if ((after_stash_count > before_stash_count)); then
        SYNC_STASH_CREATED=1
    fi

    fetch_configured_remotes

    log_info "Checking out public branch: ${PUBLIC_BRANCH}"
    git -C "${REPO_DIR}" checkout "${PUBLIC_BRANCH}" ||
        abort "Failed to checkout branch: ${PUBLIC_BRANCH}"

    log_info "Reconciling local ${PUBLIC_BRANCH} with upstream..."
    local REMOTE_AND_BRANCH REMOTE_NAME REMOTE_BRANCH
    if REMOTE_AND_BRANCH=$(git -C "${REPO_DIR}" rev-parse --abbrev-ref "${PUBLIC_BRANCH}@{upstream}" 2>/dev/null); then
        IFS=/ read -r REMOTE_NAME REMOTE_BRANCH <<<"${REMOTE_AND_BRANCH}"
        if [[ -n "${REMOTE_BRANCH}" ]]; then
            log_info "Fetching and fast-forwarding from ${REMOTE_NAME}/${REMOTE_BRANCH}"
            git -C "${REPO_DIR}" fetch "${REMOTE_NAME}" "${REMOTE_BRANCH}" ||
                abort "Failed to fetch ${REMOTE_NAME}/${REMOTE_BRANCH}"
            if ! git -C "${REPO_DIR}" merge --ff-only FETCH_HEAD; then
                if [[ "${FORCE_PUBLIC_WINS}" -eq 1 ]]; then
                    log_warn "Non-fast-forward history between ${PUBLIC_BRANCH} and ${REMOTE_NAME}/${REMOTE_BRANCH}; FORCE_PUBLIC_WINS=1 enabled — keeping local ${PUBLIC_BRANCH} and overwriting via rsync + force-with-lease."
                else
                    abort "Cannot fast-forward ${PUBLIC_BRANCH} from ${REMOTE_NAME}/${REMOTE_BRANCH}. Re-run with -O (FORCE_PUBLIC_WINS=1) if local public should win, or resolve manually."
                fi
            fi
        fi
    else
        log_warn "No upstream branch found for ${PUBLIC_BRANCH}. Skipping upstream fetch/merge."
        REMOTE_NAME="github"
        REMOTE_BRANCH="${PUBLIC_BRANCH}"
    fi

    build_rsync_exclude_file

    log_info "Syncing temporary directory content to public ${PUBLIC_BRANCH} branch..."
    if [ "${GIT_REMOVE_CACHED_FILES}" -eq 1 ]; then
        log_info "Removing files cached in git"
        git -C "${REPO_DIR}" rm -r --cached . || true
    fi

    local -a rsync_args=(
        -dar
        --links
        --delete
        --exclude=.git/
        "--exclude-from=${RSYNC_EXCLUDE_FILE}"
        "${TEMP_DIR}/"
        "${REPO_DIR}/"
    )

    if [[ "${DRY_RUN}" == "true" ]]; then
        log_info "Dry run: Would have executed: rsync ${rsync_args[*]}"
    else
        log_debug "Executing: rsync ${rsync_args[*]}"
        rsync "${rsync_args[@]}" || abort "rsync failed during sync to public branch."
    fi

    # Update public-specific files
    if [ -n "${PUBLIC_GITIGNORE}" ] && [ -e "${REPO_DIR}/${PUBLIC_GITIGNORE}" ]; then
        log_info "Update public gitignore files:"
        cp -p "${REPO_DIR}/${PUBLIC_GITIGNORE}" "${REPO_DIR}/.gitignore"
    fi

    if [ -n "${PUBLIC_GITMODULES}" ] && [ -e "${REPO_DIR}/${PUBLIC_GITMODULES}" ]; then
        log_info "Update public submodules from ${PUBLIC_GITMODULES}:"
        cp -p "${REPO_DIR}/${PUBLIC_GITMODULES}" "${REPO_DIR}/.gitmodules"
        git -C "${REPO_DIR}" add .gitmodules

        # Parse the paths directly out of the public gitmodules file
        local sub_name sub_path sub_url sub_branch target_sha
        while IFS= read -r sub_name; do
            [[ -z "${sub_name}" ]] && continue
            sub_path=$(git -C "${REPO_DIR}" config -f "${PUBLIC_GITMODULES}" --get "submodule.${sub_name}.path" 2>/dev/null || true)
            sub_url=$(git -C "${REPO_DIR}" config -f "${PUBLIC_GITMODULES}" --get "submodule.${sub_name}.url" 2>/dev/null || true)
            sub_branch=$(git -C "${REPO_DIR}" config -f "${PUBLIC_GITMODULES}" --get "submodule.${sub_name}.branch" 2>/dev/null || true)
            [[ -z "${sub_path}" ]] && continue

            log_info "Resolving public remote SHA for submodule '${sub_name}' (${sub_path}) -> ${sub_url}"
            # Extract the exact active commit SHA from the submodule remote 'main' branch tracking state
            target_sha=$(resolve_public_submodule_sha "${sub_url}" "${sub_branch}" || true)

            if [[ -n "${target_sha}" ]]; then
                log_info "Recording remote SHA ${target_sha} in public index for ${sub_path}"
                git -C "${REPO_DIR}" update-index --add --cacheinfo 160000 "${target_sha}" "${sub_path}"
            else
                log_warn "Could not resolve remote SHA for ${sub_name} (${sub_url}); falling back to re-init."
                reinit_public_submodule "${REPO_DIR}" "${sub_name}" "${sub_path}" "${sub_url}" "${sub_branch}"
                continue
            fi

            git -C "${REPO_DIR}" submodule sync -- "${sub_path}" || true
            if ! git -C "${REPO_DIR}" submodule update --init --recursive -- "${sub_path}"; then
                reinit_public_submodule "${REPO_DIR}" "${sub_name}" "${sub_path}" "${sub_url}" "${sub_branch}"
            fi
        done < <(
            git -C "${REPO_DIR}" config -f "${PUBLIC_GITMODULES}" --get-regexp '^submodule\..*\.path$' 2>/dev/null |
                sed -E 's/^submodule\.(.+)\.path[[:space:]].*$/\1/'
        )
    fi

    # ────────────────────────────────────────────────────────────────
    # Check if there are actually any changes after rsync + updates
    # ────────────────────────────────────────────────────────────────
    git -C "${REPO_DIR}" add -A >/dev/null 2>&1 || true
    run_ruff_format
    git -C "${REPO_DIR}" add -A >/dev/null 2>&1 || true

    if git -C "${REPO_DIR}" diff --cached --quiet; then
        log_success "No changes detected after sync (working tree & index clean)."
        log_info "Nothing to commit or push — checking tags..."
        sync_tags "${GIT_LOCAL_DEFAULT_BRANCH}" "${PUBLIC_BRANCH}" "${REMOTE_NAME}"
    else
        log_info "Changes detected — proceeding to review & push."
        git -C "${REPO_DIR}" status --short

        local proceed=false
        if [ "$NON_INTERACTIVE" -eq 1 ]; then
            log_info "Non-interactive mode: Defaults to perform sync changes to public branch."
            proceed=true
        else
            read -rp "Continue and sync changes to public branch? [y/N] " -n 1 -r </dev/tty
            echo
            if [[ $REPLY =~ ^[Yy]$ ]]; then
                proceed=true
            else
                log_warn "Sync aborted by user."
                proceed=false
            fi
        fi

        if [[ $proceed == true ]]; then
            # Perform squash + force push + tag sync
            git_commit_push_squash "${PUBLIC_BRANCH}" "${REMOTE_NAME}" "${REMOTE_BRANCH}"
        fi
    fi

    # ────────────────────────────────────────────────────────────────
    # Always return to the default branch (main)
    # ────────────────────────────────────────────────────────────────
    log_info "Returning to ${GIT_LOCAL_DEFAULT_BRANCH}..."
    git -C "${REPO_DIR}" checkout "${GIT_LOCAL_DEFAULT_BRANCH}" ||
        abort "Failed to return to ${GIT_LOCAL_DEFAULT_BRANCH}"

    # Handle private submodules if needed
    if [ -n "${INTERNAL_GITMODULES}" ] && [ -e "${REPO_DIR}/${INTERNAL_GITMODULES}" ]; then
        log_info "Resetting submodules for private"
        cp -p "${REPO_DIR}/${INTERNAL_GITMODULES}" "${REPO_DIR}/.gitmodules"
        git -C "${REPO_DIR}" submodule deinit -f . &&
            git -C "${REPO_DIR}" submodule update --init --recursive --remote &&
            git_commit_push
    fi

    if [[ "${SYNC_STASH_CREATED}" -eq 1 ]]; then
        log_info "Applying stashed changes..."
        if ! git -C "${REPO_DIR}" stash pop; then
            log_warn "Failed to apply stashed changes. You may have uncommitted changes. Please handle manually."
        fi
        SYNC_STASH_CREATED=0
    else
        log_info "No stashed changes to apply."
    fi

    if [ -e "${REPO_DIR}/.rsync-post-sync" ]; then
        log_info "Sourcing .rsync-post-sync"
        # shellcheck source=/dev/null
        . "${REPO_DIR}/.rsync-post-sync"
        local EXIT_CODE=$?
        if [ $EXIT_CODE -ne 0 ]; then
            log_warn "Warning: .rsync-post-sync failed with exit code $EXIT_CODE" >&2
        fi
    fi
}

# --- Helper Functions ---

function search_repo_keywords() {
    if [ -z "${REPO_EXCLUDE_KEYWORDS+x}" ]; then
        abort "REPO_EXCLUDE_KEYWORDS not set/defined"
    fi

    local -a keywords_array grep_args prune_dirs matches
    IFS=',' read -ra keywords_array <<<"$REPO_EXCLUDE_KEYWORDS"

    grep_args=()
    local kw
    for kw in "${keywords_array[@]}"; do
        [[ -z "$kw" ]] && continue
        grep_args+=(-e "$kw")
    done

    if [ "${#grep_args[@]}" -eq 0 ]; then
        log_info "No exclusion keywords configured; skipping scan."
        return 0
    fi

    # Always skip VCS, IDE metadata, and archive/save dirs during keyword scans
    prune_dirs=('.git' '.idea' 'save' 'archive')

    local entry normalized
    for entry in "${EXCLUDES_ARRAY[@]}"; do
        [[ -z "$entry" ]] && continue
        normalized="${entry#./}"
        normalized="${normalized%/}"
        # Strip glob suffixes like /** or /**/** so directory pruning works
        normalized="${normalized%%/\*\**}"
        normalized="${normalized%%/\*}"
        [[ -z "$normalized" || "$normalized" == *'*'* ]] && continue
        prune_dirs+=("${normalized##*/}")
    done

    # Deduplicate prune directory names
    local -A seen_dirs=()
    local -a find_prune_expr=()
    local dir_name
    for dir_name in "${prune_dirs[@]}"; do
        [[ -z "$dir_name" || -n "${seen_dirs[$dir_name]:-}" ]] && continue
        seen_dirs["$dir_name"]=1
        if [ "${#find_prune_expr[@]}" -gt 0 ]; then
            find_prune_expr+=(-o)
        fi
        find_prune_expr+=(
            -path "${REPO_DIR}/${dir_name}" -o -path "${REPO_DIR}/${dir_name}/*" -o
            -path "*/${dir_name}" -o -path "*/${dir_name}/*"
        )
    done

    mapfile -t matches < <(
        find "${REPO_DIR}" \( "${find_prune_expr[@]}" \) -prune -o -type f -exec grep -nH "${grep_args[@]}" {} + 2>/dev/null || true
    )

    if [ "${#matches[@]}" -eq 0 ]; then
        log_info "SUCCESS => No exclusion keyword matches found!!"
        return 0
    fi

    log_error "There are [${#matches[@]}] exclusion keyword matches found in REPO_EXCLUDE_KEYWORDS:"
    printf '%s\n' "${matches[@]}"
    return 1
}

# --- Standard Boilerplate ---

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

function execute() {
    log_info "${*}"
    if ! "$@"; then
        abort "$(printf "Failed during: %s" "$(shell_join "$@")")"
    fi
}

function is_installed() {
    command -v "${1}" >/dev/null 2>&1 || return 1
}

function check_required_commands() {
    local MISSING_COMMANDS="" CURRENT_COMMAND
    for CURRENT_COMMAND in "$@"; do
        is_installed "${CURRENT_COMMAND}" || MISSING_COMMANDS="${MISSING_COMMANDS} ${CURRENT_COMMAND}"
    done

    if [[ -n "${MISSING_COMMANDS}" ]]; then
        fail "Please install the following commands required by this script: ${MISSING_COMMANDS}"
    fi
}

# Function to clean up temporary directories
cleanup() {
    if [[ -n "${TEMP_DIR}" && -d "${TEMP_DIR}" ]]; then
        log_info "Cleaning up temporary directory: ${TEMP_DIR}"
        rm -rf "${TEMP_DIR}"
    fi
    if [[ -n "${EXCLUDE_TEMP_DIR}" && -d "${EXCLUDE_TEMP_DIR}" ]]; then
        log_info "Cleaning up rsync exclude temporary directory: ${EXCLUDE_TEMP_DIR}"
        rm -rf "${EXCLUDE_TEMP_DIR}"
    fi
}

function log_error_git_diagnostics() {
    if ! git -C "${REPO_DIR}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        return 0
    fi

    local branch
    branch="$(git -C "${REPO_DIR}" symbolic-ref --short HEAD 2>/dev/null || echo "DETACHED")"
    log_warn "Post-error repository diagnostics (branch=${branch}, stash_created=${SYNC_STASH_CREATED}, stash_before_count=${SYNC_STASH_BEFORE_COUNT}):"

    local status_out
    status_out="$(git -C "${REPO_DIR}" status --short 2>/dev/null || true)"
    if [[ -n "${status_out}" ]]; then
        printf '%s\n' "${status_out}" >&2
    else
        log_warn "  git status: clean"
    fi

    local stash_out
    stash_out="$(git -C "${REPO_DIR}" stash list 2>/dev/null || true)"
    if [[ -n "${stash_out}" ]]; then
        printf '%s\n' "${stash_out}" >&2
    else
        log_warn "  git stash list: empty"
    fi
}

# Function to handle errors
on_error() {
    local exit_code="$?"
    if [[ "$exit_code" -ne 0 ]]; then
        log_error "Script failed with error code $exit_code."
        restore_sync_backup
        log_error_git_diagnostics
        cleanup
    fi
}

# Function to copy the project to a temporary directory
copy_to_temp() {
    local REPO_DIR="$1"
    log_info "Copying project to temporary directory: ${TEMP_DIR}"

    build_rsync_exclude_file

    local -a rsync_args=(
        -dar
        --links
        "--exclude-from=${RSYNC_EXCLUDE_FILE}"
        "${REPO_DIR}/"
        "${TEMP_DIR}/"
    )

    if [[ "${DRY_RUN}" == "true" ]]; then
        log_info "Dry run: Would have executed: rsync ${rsync_args[*]}"
    else
        log_debug "Executing: rsync ${rsync_args[*]}"
        rsync "${rsync_args[@]}" || abort "Failed copying project to temporary directory."
    fi
}

function usage() {
    cat <<EOF
${SCRIPT_NAME} v${VERSION}

Purpose:
  One-way sync from private/internal ${GIT_LOCAL_DEFAULT_BRANCH} branch → public ${GIT_PUBLIC_BRANCH} branch.

  Typical use case:
  • You develop on '${GIT_LOCAL_DEFAULT_BRANCH}' (private repo or internal server)
  • You want selected/cleaned content to appear on GitHub under '${GIT_PUBLIC_BRANCH}'
    (often mapped to the remote upstream "main" branch)

  What the script does:
  1. Stashes any uncommitted changes on current branch
  2. Checks out '${GIT_PUBLIC_BRANCH}'
  3. Pulls latest from remote (usually GitHub)
  4. Rsync filtered content from main (using .gitignore + .rsync-ignore + excludes)
  5. Applies public-specific .gitignore and .gitmodules if present (*.pub files)
  6. If there are changes:
     - Shows a short status of changes
     - Prompts for confirmation (unless -n / non-interactive mode)
     - Squashes commits into last commit (prompts for NEW commit if last is > ${GIT_COMMIT_NUM_DAYS_AGE_LIMIT} days)
     - Optionally (-t) squashes only today's commits
     - Force-pushes to remote
  7. Synchronizes tags from ${GIT_LOCAL_DEFAULT_BRANCH} to ${GIT_PUBLIC_BRANCH} and pushes tags to remote
  8. Returns to ${GIT_LOCAL_DEFAULT_BRANCH}
  9. Restores internal/private submodules and pops the stash
  10. Runs .rsync-post-sync hook if present

Usage: ${SCRIPT_NAME} [options]

Options:
  -n           Non-interactive mode (default to yes on all confirmations)
  -t           Squash only today's commits (default: squash into last existing commit)
  -T           Force-retag merged tags onto ${GIT_PUBLIC_BRANCH} HEAD and push tags
  -F           Disable automatic fast-forward of ${GIT_LOCAL_DEFAULT_BRANCH} (abort if behind)
  -O           Allow local ${GIT_PUBLIC_BRANCH} to win on non-fast-forward upstream mismatch (FORCE_PUBLIC_WINS=1)
  -L LEVEL     Set log level: ERROR WARN INFO TRACE DEBUG (default: INFO)
  -v           Show version
  -h           Show this help

Examples:
  ${SCRIPT_NAME}
  ${SCRIPT_NAME} -O
  ${SCRIPT_NAME} -L DEBUG
  ${SCRIPT_NAME} -v

EOF

    [ -z "$1" ] || exit "$1"
}

function main() {
    check_bash_version
    trap on_error ERR
    check_required_commands rsync

    TEMP_DIR=$(mktemp -d /tmp/sync-repo.XXXXXXXXXX)
    EXCLUDE_TEMP_DIR=$(mktemp -d /tmp/sync-repo-excludes.XXXXXXXXXX)
    RSYNC_EXCLUDE_FILE="${EXCLUDE_TEMP_DIR}/rsync-excludes.tmp"

    while getopts "L:vhtTFnO" opt; do
        case "${opt}" in
        n) NON_INTERACTIVE=1 ;;
        t) SQUASH_TODAY_ONLY=1 ;;
        T) SYNC_TAGS=1 ;;
        F) AUTO_FF_MAIN=0 ;;
        O) FORCE_PUBLIC_WINS=1 ;;
        L) set_log_level "${OPTARG}" ;;
        v) echo "${VERSION}" && exit ;;
        h) usage 1 ;;
        \?) usage 2 ;;
        *) usage ;;
        esac
    done
    shift $((OPTIND - 1))

    log_debug "REPO_DIR=${REPO_DIR}"
    log_debug "TEMP_DIR=${TEMP_DIR}"
    log_debug "EXCLUDE_TEMP_DIR=${EXCLUDE_TEMP_DIR}"
    log_debug "RSYNC_EXCLUDE_FILE=${RSYNC_EXCLUDE_FILE}"
    log_debug "FORCE_PUBLIC_WINS=${FORCE_PUBLIC_WINS}"

    if [ -e "${REPO_DIR}/.gitignore" ]; then
        log_info "Read .gitignore and populate excludes array"
        local line
        while read -r line; do
            line=$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            [[ -z "$line" || "$line" =~ ^#.* ]] && continue
            IGNORE_ARRAY+=("$line")
        done <"${REPO_DIR}/.gitignore"
    fi

    if [ -e "${REPO_DIR}/.rsync-ignore" ]; then
        log_info "Read .rsync-ignore and populate IGNORE_ARRAY array"
        local line
        while read -r line; do
            line=$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            [[ -z "$line" || "$line" =~ ^#.* ]] && continue
            IGNORE_ARRAY+=("$line")
        done <"${REPO_DIR}/.rsync-ignore"
    fi

    EXCLUDES_ARRAY+=("${IGNORE_ARRAY[@]}")

    fetch_configured_remotes
    reconcile_default_branch

    search_repo_keywords || abort "search_repo_keywords: FAILED"

    copy_to_temp "${REPO_DIR}"
    sync_public_branch "${REPO_DIR}" "${GIT_PUBLIC_BRANCH}"

    log_info "Sync completed successfully."
    cleanup
    trap - ERR
}

main "$@"
