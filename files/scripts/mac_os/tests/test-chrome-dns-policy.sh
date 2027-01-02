#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

policy_output="$(/bin/bash "${SCRIPT_DIR}/fix-chrome-dns.sh" --dry-run --no-restart)" || \
    fail "Chrome policy script should support a non-mutating dry run"

for pattern in 'admin.johnson.int' 'media.johnson.int' 'johnson.int'; do
    [[ "${policy_output}" == *" ${pattern}"* ]] || fail "Missing URLAllowlist host filter: ${pattern}"
done
[[ "${policy_output}" != *'[*.]'* && "${policy_output}" != *'*.johnson.int'* ]] || \
    fail "URLAllowlist must not use generic wildcard pattern syntax"
[[ "${policy_output}" != *"'"* ]] || fail "URLAllowlist values must not contain literal quote characters"

custom_policy_output="$(/bin/bash "${SCRIPT_DIR}/fix-chrome-dns.sh" --dry-run --allowlist 'custom.example.int')"
[[ "${custom_policy_output}" == *'-array custom.example.int' ]] || \
    fail "Custom URLAllowlist host was not passed as a plain string"
[[ "${custom_policy_output}" != *'johnson.int'* ]] || fail "Custom URLAllowlist host did not replace defaults"

legacy_policy_output="$(/bin/bash "${SCRIPT_DIR}/fix-chrome-dns.sh" --dry-run \
    --allowlist '[*.]legacy.example.int' --allowlist '*.legacy.example.net')"
[[ "${legacy_policy_output}" == *'-array legacy.example.int legacy.example.net' ]] || \
    fail "Legacy wildcard host filters were not normalized"
[[ "${legacy_policy_output}" != *'[*.]'* && "${legacy_policy_output}" != *'*.legacy.'* ]] || \
    fail "Legacy wildcard syntax remained in the written filters"
if /bin/bash "${SCRIPT_DIR}/fix-chrome-dns.sh" --dry-run --allowlist '[*.]' >/dev/null 2>&1; then
    fail "Empty host filters should be rejected after wildcard normalization"
fi

config_file="$(mktemp)"
trap 'rm -f "${config_file}"' EXIT
cat >"${config_file}" <<'EOF'
[features]
chrome_browser_policies = true

[chrome]
url_allowlist = admin.example.int,media.example.int
EOF

(
    unset ANSIBLEDEV_CHROME_BROWSER_POLICIES ANSIBLEDEV_CHROME_URL_ALLOWLIST
    export ANSIBLEDEV_CONFIG_FILE="${config_file}"
    # shellcheck disable=SC1090
    source "${REPO_DIR}/install-ansibledev.sh"
    load_ansibledev_config
    [[ "${ANSIBLEDEV_CHROME_BROWSER_POLICIES}" == 1 ]] || fail "INI feature toggle was not loaded"
    [[ "${ANSIBLEDEV_CHROME_URL_ALLOWLIST}" == 'admin.example.int,media.example.int' ]] || \
        fail "INI URL allowlist was not loaded"
)

(
    unset ANSIBLEDEV_CHROME_BROWSER_POLICIES ANSIBLEDEV_CHROME_URL_ALLOWLIST
    export ANSIBLEDEV_CONFIG_FILE="${config_file}.missing"
    # shellcheck disable=SC1090
    source "${REPO_DIR}/install-ansibledev.sh"
    load_ansibledev_config
    [[ "${ANSIBLEDEV_CHROME_BROWSER_POLICIES}" == 0 ]] || fail "Chrome policies should be opt-in by default"
    [[ -z "${ANSIBLEDEV_CHROME_URL_ALLOWLIST}" ]] || fail "Unexpected default custom allowlist"
)

printf 'PASS: Chrome policy patterns and installer INI configuration\n'
