#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Script: test-pulp-galaxy.sh
# Version: 2026.12.29-pulp.6
# Description: Diagnostic CLI for Pulp Galaxy v3 collections & auth probes.
# ==============================================================================

VERSION="2026.12.29-pulp.6"
SCRIPT_NAME="$(basename "$0")"

PULP_BASE="${PULP_URL:-${ANSIBLE_GALAXY_SERVER_PULP_URL:-https://pulp.media.johnson.int/pulp_ansible/galaxy/internal/}}"
PULP_BASE="${PULP_BASE%/}/"

GALAXY_API_PREFIX="${GALAXY_API_PREFIX:-auto}" # auto | api/v3 | v3 | none
RESOLVED_API_BASE=""

TOKEN="${ANSIBLE_GALAXY_TOKEN:-}"
SCHEME="auto"
USE_BASIC=0
SKIP_TOKEN=0
FOLLOW_REDIRECTS=0
CURL_TLS_ARGS=()
COLLECTIONS=()

BASIC_USER="${ANSIBLE_GALAXY_SERVER_PULP_USERNAME:-}"
BASIC_PASS="${ANSIBLE_GALAXY_SERVER_PULP_PASSWORD:-}"

# ------------------------------------------------------------------------------
# Logging & Command Execution
# ------------------------------------------------------------------------------
LOG_LEVEL=2
set_log_level() {
    case "${1^^}" in
        ERROR) LOG_LEVEL=0 ;;
        WARN)  LOG_LEVEL=1 ;;
        INFO)  LOG_LEVEL=2 ;;
        TRACE) LOG_LEVEL=3 ;;
        DEBUG) LOG_LEVEL=4 ;;
        *)
            log_warn "Unknown log level '$1', defaulting to INFO"
            LOG_LEVEL=2
            ;;
    esac
}

log_error() { [[ $LOG_LEVEL -ge 0 ]] && echo -e "\033[0;31m[ERROR]:\033[0m ==> $1" >&2; }
log_warn()  { [[ $LOG_LEVEL -ge 1 ]] && echo -e "\033[0;33m[WARN ]:\033[0m ==> $1"; }
log_info()  { [[ $LOG_LEVEL -ge 2 ]] && echo -e "\033[0;32m[INFO ]:\033[0m ==> $1"; }
log_trace() { [[ $LOG_LEVEL -ge 3 ]] && echo -e "\033[0;34m[TRACE]:\033[0m ==> $1"; }
log_debug() { [[ $LOG_LEVEL -ge 4 ]] && echo -e "\033[0;35m[DEBUG]:\033[0m ==> $1"; }

redact_cmd_str() {
    local s="$1"
    if [[ -n "$TOKEN" ]]; then
        s="${s//${TOKEN}/<REDACTED_TOKEN>}"
    fi
    if [[ -n "$BASIC_PASS" ]]; then
        s="${s//${BASIC_USER}:${BASIC_PASS}/${BASIC_USER}:<REDACTED_PASS>}"
        s="${s//${BASIC_PASS}/<REDACTED_PASS>}"
    fi
    printf '%s' "$s"
}

format_cmd() {
    local formatted=""
    local arg
    for arg in "$@"; do
        formatted+=$(printf '%q ' "$arg")
    done
    redact_cmd_str "${formatted% }"
}

# Cleaner single-quoted representation for reproducible debug lines
format_cmd_display() {
    local formatted=""
    local arg
    for arg in "$@"; do
        if [[ "$arg" =~ ^[A-Za-z0-9_./:@=-]+$ ]]; then
            formatted+="${arg} "
        else
            formatted+="'$(printf '%s' "$arg" | sed "s/'/'\\\\''/g")' "
        fi
    done
    redact_cmd_str "${formatted% }"
}

mask_val() {
    local v="$1"
    if [[ -z "$v" ]]; then echo "<unset>"; return; fi
    if [[ ${#v} -le 6 ]]; then echo "***"; return; fi
    echo "${v:0:2}***${v: -2}"
}

usage() {
    cat <<EOF
Usage: ./${SCRIPT_NAME} [options] [namespace.collection ...]

Options:
  -u, --url URL           Galaxy/Pulp base URL (default: PULP_URL or ANSIBLE_GALAXY_SERVER_PULP_URL)
  -p, --api-prefix PREFIX Galaxy API prefix: auto|api/v3|v3|none (default: auto)
  -t, --token TOKEN       API token (default: ANSIBLE_GALAXY_TOKEN)
  -s, --scheme SCHEME     Auth header scheme for token: Bearer|Token (default: auto)
      --no-token          Skip token probes (test Basic auth / unauthenticated only)
  -b, --basic             Also check Pulp v3 distribution mapping with Basic auth
      --follow            Follow HTTP redirects (-L) on probes/artifact checks
  -k, --insecure          Skip TLS verification (curl -k)
      --cacert FILE       Custom CA bundle path
  -L LEVEL                Set log level: ERROR WARN INFO TRACE DEBUG (default: INFO)
  -x                      Shortcut for -L DEBUG (prints reproducible EVAL> lines)
  -v                      Show version and exit
  -h, --help              Show this help

Examples:
  ./${SCRIPT_NAME} -x
  ./${SCRIPT_NAME} -p api/v3 -b -L DEBUG ansible.posix dettonville.utils
  ./${SCRIPT_NAME} --scheme Bearer ansible.posix
EOF
}

TMP_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$TMP_DIR"
}

on_err() {
    local line="$1"
    local rc="$2"
    log_error "Unexpected failure at ${SCRIPT_NAME}:${line} (exit=${rc}). Re-run with -x for exact commands."
}

trap cleanup EXIT
trap 'on_err "${LINENO}" "$?"' ERR

# ------------------------------------------------------------------------------
# Argument Parsing
# ------------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        -u|--url)        PULP_BASE="${2%/}/"; shift 2 ;;
        -p|--api-prefix) GALAXY_API_PREFIX="$2"; shift 2 ;;
        -t|--token)      TOKEN="$2"; shift 2 ;;
        -s|--scheme)     SCHEME="$2"; shift 2 ;;
        --no-token)      SKIP_TOKEN=1; shift ;;
        -b|--basic)      USE_BASIC=1; shift ;;
        --follow)        FOLLOW_REDIRECTS=1; shift ;;
        -k|--insecure)   CURL_TLS_ARGS+=("-k"); shift ;;
        --cacert)        CURL_TLS_ARGS+=("--cacert" "$2"); shift 2 ;;
        -L)              set_log_level "$2"; shift 2 ;;
        -x)              LOG_LEVEL=4; shift ;;
        -v)              echo "$VERSION"; exit 0 ;;
        -h|--help)       usage; exit 0 ;;
        *)               COLLECTIONS+=("$1"); shift ;;
    esac
done

if [[ ${#COLLECTIONS[@]} -eq 0 ]]; then
    COLLECTIONS=("ansible.posix" "dettonville.utils")
fi

for cmd in curl jq; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        log_error "'$cmd' is required"
        exit 2
    fi
done

# Derive Pulp origin (e.g. https://pulp.media.johnson.int) for v3 status/distro checks
PULP_ORIGIN="$(echo "$PULP_BASE" | sed -E 's#(https?://[^/]+).*#\1#')"

AUTH_ARGS=()
AUTH_MODE="none"
AUTH_REDIRECT_LOCATION=""
EFFECTIVE_FOLLOW=0
SUMMARY_LINES=()

record_summary() {
    SUMMARY_LINES+=("$1")
}

trim_ws() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

extract_header() {
    local hdr_file="$1"
    local name_lc
    name_lc="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"
    [[ -f "$hdr_file" ]] || return 0
    local val
    val="$(awk -F': ' -v target="$name_lc" 'tolower($1)==target{sub(/\r$/,""); $1=""; sub(/^: /,""); print}' "$hdr_file" | tail -n1)"
    trim_ws "$val"
}

is_login_redirect() {
    local loc="$1"
    [[ "$loc" =~ ^https?:// && ! "$loc" =~ ^${PULP_ORIGIN} ]] && return 0
    [[ "$loc" =~ /(login|accounts|oidc|oauth|sso|saml)([/?]|$) ]] && return 0
    return 1
}

# Capture curl exit code, headers, correlation-id, & stderr separately from HTTP body/status
run_curl_probe() {
    local out_file="$1"
    local code_var="$2"
    local err_var="$3"
    shift 3

    local err_file="${TMP_DIR}/curl.err"
    local hdr_file="${TMP_DIR}/curl.hdr"
    local follow_args=()
    if [[ "$FOLLOW_REDIRECTS" -eq 1 || "$EFFECTIVE_FOLLOW" -eq 1 ]]; then
        follow_args+=("-L")
    fi

    local safe_cmd
    safe_cmd="curl -sS $(format_cmd_display "${CURL_TLS_ARGS[@]}" "${follow_args[@]}" "$@") -D $(printf '%q' "$hdr_file") -o $(printf '%q' "$out_file") -w '%{http_code}'"
    log_debug "EVAL> ${safe_cmd}"

    local rc=0 http_code=""
    set +e
    http_code=$(curl -sS "${CURL_TLS_ARGS[@]}" "${follow_args[@]}" "$@" -D "$hdr_file" -o "$out_file" -w '%{http_code}' 2>"$err_file")
    rc=$?
    set -e

    local err_msg="" corr_id="" loc="" auth_hdr=""
    [[ -s "$err_file" ]] && err_msg="$(<"$err_file")"
    corr_id="$(extract_header "$hdr_file" "correlation-id")"
    loc="$(extract_header "$hdr_file" "location")"
    auth_hdr="$(extract_header "$hdr_file" "www-authenticate")"

    log_trace "CURL rc=${rc} http=${http_code:-000} corr=${corr_id:-<none>} loc=${loc:-<none>} www-auth=${auth_hdr:-<none>} err=${err_msg:-<none>}"

    if [[ $rc -ne 0 ]]; then
        log_warn "curl exited ${rc}: ${err_msg:-unknown error}"
    elif [[ ! "${http_code:-000}" =~ ^2 ]]; then
        log_debug "Non-2xx HTTP ${http_code:-000} (corr=${corr_id:-<none>}${loc:+, location=${loc}}${auth_hdr:+, www-authenticate=${auth_hdr}})"
    fi

    printf -v "$code_var" '%s' "${http_code:-000}"
    printf -v "$err_var" '%s' "$err_msg"
    return "$rc"
}

# ------------------------------------------------------------------------------
# Prefix & Auth Probes
# ------------------------------------------------------------------------------
resolve_galaxy_api_base() {
    local candidates=()
    case "$GALAXY_API_PREFIX" in
        api/v3) candidates=("${PULP_BASE}api/v3/") ;;
        v3)     candidates=("${PULP_BASE}v3/") ;;
        none)   candidates=("${PULP_BASE}") ;;
        auto)   candidates=("${PULP_BASE}api/v3/" "${PULP_BASE}v3/" "${PULP_BASE}") ;;
        *)      candidates=("${PULP_BASE}${GALAXY_API_PREFIX%/}/") ;;
    esac

    local body_file="${TMP_DIR}/prefix.body"
    local hdr_file="${TMP_DIR}/curl.hdr"
    local code="" err="" rc=0 corr="" tried=()

    for candidate in "${candidates[@]}"; do
        # Probe collections endpoint first if present, as pulp_ansible distribution root '/' may 404
        local probe_urls=("${candidate}collections/" "${candidate}")
        for u in "${probe_urls[@]}"; do
            rc=0
            run_curl_probe "$body_file" code err "$u" || rc=$?
            corr="$(extract_header "$hdr_file" "correlation-id")"
            tried+=("${u}->${code} (rc=${rc}${err:+, error=${err}})")
            log_debug "Prefix probe ${u} -> rc=${rc} HTTP ${code} corr=${corr:-<none>}"
            if [[ $rc -eq 0 && ( "$code" =~ ^2 || "$code" == "401" || "$code" == "403" || "$code" == "301" || "$code" == "302" ) ]]; then
                RESOLVED_API_BASE="$candidate"
                record_summary "[PASS] galaxy api base -> ${RESOLVED_API_BASE} (probe=${u}, HTTP ${code})"
                return 0
            fi
        done
    done

    RESOLVED_API_BASE="${candidates[0]}"
    record_summary "[FAIL] galaxy api base -> none matched (tried: ${tried[*]}, corr=${corr:-<none>})"
    return 1
}

probe_auth() {
    local base="${RESOLVED_API_BASE:-${PULP_BASE}api/v3/}"
    local url="${base}collections/"
    local code_out="" err_out="" rc=0 corr="" loc=""
    local probe_body="${TMP_DIR}/auth_probe.json"
    local hdr_file="${TMP_DIR}/curl.hdr"
    local token_rejected=0

    if [[ "$SKIP_TOKEN" -eq 0 && -n "$TOKEN" ]]; then
        local schemes=("$SCHEME")
        [[ "$SCHEME" == "auto" ]] && schemes=("Bearer" "Token")

        for s in "${schemes[@]}"; do
            rc=0
            run_curl_probe "$probe_body" code_out err_out -H "Authorization: ${s} ${TOKEN}" "$url" || rc=$?
            corr="$(extract_header "$hdr_file" "correlation-id")"
            loc="$(extract_header "$hdr_file" "location")"
            log_debug "Token probe (${s}): rc=${rc} HTTP ${code_out:-000} corr=${corr:-<none>} loc=${loc:-<none>}"
            if [[ $rc -eq 0 && "$code_out" =~ ^2 ]]; then
                AUTH_ARGS=(-H "Authorization: ${s} ${TOKEN}")
                AUTH_MODE="token:${s}"
                record_summary "[PASS] auth (${AUTH_MODE}) -> HTTP ${code_out}"
                return 0
            fi
            if [[ "$code_out" == "401" || "$code_out" == "403" ]]; then
                token_rejected=1
            fi
        done
    fi

    if [[ -n "$BASIC_USER" && -n "$BASIC_PASS" ]]; then
        rc=0
        run_curl_probe "$probe_body" code_out err_out -u "${BASIC_USER}:${BASIC_PASS}" "$url" || rc=$?
        corr="$(extract_header "$hdr_file" "correlation-id")"
        loc="$(extract_header "$hdr_file" "location")"
        log_debug "Basic probe (${BASIC_USER}): rc=${rc} HTTP ${code_out:-000} corr=${corr:-<none>} loc=${loc:-<none>}"

        if [[ $rc -eq 0 && "$code_out" =~ ^2 ]]; then
            AUTH_ARGS=(-u "${BASIC_USER}:${BASIC_PASS}")
            AUTH_MODE="basic"
            if [[ "$token_rejected" -eq 1 ]]; then
                log_warn "Token auth rejected (401/403); using Basic auth."
                record_summary "[WARN] auth -> token rejected, using basic (HTTP ${code_out})"
            else
                record_summary "[PASS] auth (${AUTH_MODE}) -> HTTP ${code_out}"
            fi
            return 0
        fi

        if [[ $rc -eq 0 && ( "$code_out" == "301" || "$code_out" == "302" ) ]]; then
            AUTH_REDIRECT_LOCATION="${loc:-<missing-location>}"
            if is_login_redirect "$AUTH_REDIRECT_LOCATION"; then
                AUTH_MODE="redirect:${code_out}"
                log_warn "Basic auth redirected to login/external target: ${AUTH_REDIRECT_LOCATION} (corr=${corr:-<none>})."
                record_summary "[FAIL] auth (basic) -> HTTP ${code_out} login redirect to ${AUTH_REDIRECT_LOCATION} corr=${corr:-<none>}"
                return 0
            fi
            AUTH_ARGS=(-u "${BASIC_USER}:${BASIC_PASS}")
            AUTH_MODE="basic-redirect:${code_out}"
            EFFECTIVE_FOLLOW=1
            log_info "Basic auth returned HTTP ${code_out} Pulp content-index redirect to ${AUTH_REDIRECT_LOCATION}; enabling -L for API probes."
            record_summary "[WARN] auth (basic) -> HTTP ${code_out} redirect to ${AUTH_REDIRECT_LOCATION} (following)"
            return 0
        fi
    fi

    log_warn "No authenticated probe succeeded (mode=none)."
    record_summary "[FAIL] auth (none) -> curl_rc=${rc:-0} http=${code_out:-000} corr=${corr:-<none>}${err_out:+ (${err_out})}"
    return 0
}

check_distributions() {
    [[ "$USE_BASIC" -eq 1 ]] || {
        record_summary "[SKIP] distributions (pass -b to query with Basic auth)"
        return 0
    }
    if [[ -z "$BASIC_USER" || -z "$BASIC_PASS" ]]; then
        log_warn "--basic requested but ANSIBLE_GALAXY_SERVER_PULP_USERNAME/PASSWORD not set."
        record_summary "[SKIP] distributions (missing Basic auth credentials)"
        return 0
    fi

    local url="${PULP_ORIGIN}/pulp/api/v3/distributions/ansible/ansible/"
    local out_file="${TMP_DIR}/distros.json"
    local hdr_file="${TMP_DIR}/curl.hdr"
    local code_out="" err_out="" rc=0 corr="" loc=""

    log_info "Checking Pulp Ansible distributions (Basic auth)..."
    run_curl_probe "$out_file" code_out err_out -u "${BASIC_USER}:${BASIC_PASS}" "$url" || rc=$?
    corr="$(extract_header "$hdr_file" "correlation-id")"
    loc="$(extract_header "$hdr_file" "location")"

    if [[ $rc -eq 0 && "$code_out" =~ ^2 ]]; then
        jq '{count, distributions: [.results[] | {name, base_path, repository, pulp_href}]}' "$out_file" || true
        record_summary "[PASS] distributions -> HTTP ${code_out}"
        return 0
    fi

    [[ -n "$err_out" ]] && log_error "  distributions curl error: ${err_out}"
    record_summary "[FAIL] distributions -> rc=${rc} HTTP ${code_out:-000}${loc:+ loc=${loc}} corr=${corr:-<none>}"
    return 1
}

check_collection() {
    local fqcn="$1"
    if [[ "$fqcn" != *.* ]]; then
        log_warn "Skipping '${fqcn}' (expected namespace.collection)"
        record_summary "[SKIP] ${fqcn} (invalid FQCN)"
        return 0
    fi

    local ns="${fqcn%%.*}"
    local name="${fqcn#*.}"
    local safe_id="${ns}_${name}"
    local meta_file="${TMP_DIR}/${safe_id}_meta.json"
    local ver_file="${TMP_DIR}/${safe_id}_ver.json"
    local hdr_file="${TMP_DIR}/curl.hdr"
    local meta_code="" ver_code="" meta_err="" ver_err="" meta_rc=0 ver_rc=0 corr="" loc=""

    log_info "Collection: ${ns}.${name}"

    local meta_url="${RESOLVED_API_BASE}collections/${ns}/${name}/"
    run_curl_probe "$meta_file" meta_code meta_err "${AUTH_ARGS[@]}" "$meta_url" || meta_rc=$?
    corr="$(extract_header "$hdr_file" "correlation-id")"
    loc="$(extract_header "$hdr_file" "location")"
    log_info "  Metadata GET -> rc=${meta_rc} HTTP ${meta_code:-000}${loc:+ loc=${loc}} corr=${corr:-<none>}"

    if [[ $meta_rc -ne 0 || "$meta_code" != "200" ]]; then
        [[ -n "$meta_err" ]] && log_error "  Metadata curl error: ${meta_err}"
        record_summary "[FAIL] ${ns}.${name} -> metadata rc=${meta_rc} HTTP ${meta_code:-000}${loc:+ loc=${loc}} corr=${corr:-<none>}"
        return 1
    fi

    if jq -e 'type == "object"' "$meta_file" >/dev/null 2>&1; then
        jq '{
            name: (.name // null),
            namespace: (if (.namespace | type) == "object" then .namespace.name else .namespace end),
            highest_version: (if (.highest_version | type) == "object" then .highest_version.version else .highest_version end),
            deprecated: (.deprecated // null)
        }' "$meta_file"
    else
        log_warn "  Metadata response is not a JSON object; preview:"
        head -c 300 "$meta_file" || true
        echo
    fi

    local ver_url="${RESOLVED_API_BASE}collections/${ns}/${name}/versions/"
    run_curl_probe "$ver_file" ver_code ver_err "${AUTH_ARGS[@]}" "$ver_url" || ver_rc=$?
    corr="$(extract_header "$hdr_file" "correlation-id")"
    log_info "  Versions GET -> rc=${ver_rc} HTTP ${ver_code:-000} corr=${corr:-<none>}"

    if [[ $ver_rc -ne 0 || "$ver_code" != "200" ]]; then
        [[ -n "$ver_err" ]] && log_error "  Versions curl error: ${ver_err}"
        record_summary "[FAIL] ${ns}.${name} -> versions rc=${ver_rc} HTTP ${ver_code:-000} corr=${corr:-<none>}"
        return 1
    fi

    local versions_list=""
    if jq -e '(.results | type) == "array"' "$ver_file" >/dev/null 2>&1; then
        versions_list="$(jq -r '.results[].version // empty' "$ver_file" | head -n 20)"
    elif jq -e '(.data | type) == "array"' "$ver_file" >/dev/null 2>&1; then
        versions_list="$(jq -r '.data[].version // empty' "$ver_file" | head -n 20)"
    else
        log_warn "  Versions response has unexpected shape; preview:"
        head -c 300 "$ver_file" || true
        echo
        record_summary "[FAIL] ${ns}.${name} -> unexpected versions JSON shape"
        return 1
    fi

    if [[ -n "$versions_list" ]]; then
        printf '%s\n' "$versions_list" | sed 's/^/    - /'
    else
        log_warn "  No versions listed in response"
    fi

    local artifact_url=""
    artifact_url="$(jq -r '
        (.results[0].artifact.url // .results[0].download_url // .data[0].artifact.url // .data[0].download_url // empty)
    ' "$ver_file" 2>/dev/null || true)"

    if [[ -z "$artifact_url" ]]; then
        log_warn "  No artifact.url/download_url found in versions response"
        record_summary "[FAIL] ${ns}.${name} -> missing artifact.url"
        return 1
    fi

    [[ "$artifact_url" == http* ]] || artifact_url="${PULP_ORIGIN}${artifact_url}"

    local dl_code="" dl_err="" dl_rc=0
    run_curl_probe /dev/null dl_code dl_err --head "${AUTH_ARGS[@]}" "$artifact_url" || dl_rc=$?
    corr="$(extract_header "$hdr_file" "correlation-id")"
    log_info "  Latest artifact HEAD (${artifact_url}) -> rc=${dl_rc} HTTP ${dl_code:-000} corr=${corr:-<none>}"

    if [[ $dl_rc -eq 0 && "$dl_code" =~ ^[23] ]]; then
        record_summary "[PASS] ${ns}.${name} -> HTTP ${dl_code}"
        return 0
    fi

    [[ -n "$dl_err" ]] && log_error "  Artifact HEAD curl error: ${dl_err}"
    record_summary "[FAIL] ${ns}.${name} -> artifact rc=${dl_rc} HTTP ${dl_code:-000} corr=${corr:-<none>}"
    return 1
}

# ------------------------------------------------------------------------------
# Main
# ------------------------------------------------------------------------------
main() {
    log_info "Pulp Galaxy API Diagnostic (${SCRIPT_NAME} v${VERSION})"
    log_info "Endpoint : ${PULP_BASE}"
    log_info "Prefix   : ${GALAXY_API_PREFIX}"
    log_info "Token    : $(mask_val "$TOKEN") (scheme=${SCHEME}, skip=${SKIP_TOKEN})"
    log_info "Basic    : ${BASIC_USER:-<unset>} / $(mask_val "$BASIC_PASS")"
    log_info "Targets  : ${COLLECTIONS[*]}"

    resolve_galaxy_api_base || true
    log_info "Resolved Galaxy API base: ${RESOLVED_API_BASE}"

    probe_auth
    log_info "Active auth mode: ${AUTH_MODE}"

    check_distributions || true

    local failures=0
    for fqcn in "${COLLECTIONS[@]}"; do
        if ! check_collection "$fqcn"; then
            failures=$((failures + 1))
        fi
    done

    printf '  %s\n' "${SUMMARY_LINES[@]}"

    if [[ "$failures" -gt 0 || "$AUTH_MODE" == "none" || "$AUTH_MODE" == redirect:* ]]; then
        log_error "Diagnostic FAILED (auth=${AUTH_MODE}, collection_failures=${failures})."
        if [[ "$AUTH_MODE" == redirect:* ]]; then
            log_error "Auth redirect target: ${AUTH_REDIRECT_LOCATION} (check Django/Traefik/LDAP login middleware for API Basic auth)."
        fi
        exit 1
    fi

    log_info "All collection checks passed."
}

main "$@"
