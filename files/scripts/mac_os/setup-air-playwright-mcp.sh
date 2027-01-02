#!/usr/bin/env bash
set -euo pipefail

if ! command -v npx >/dev/null 2>&1; then
  echo "npx was not found on PATH. Install Node.js/npm and try again." >&2
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 was not found on PATH. Install Python 3 and try again." >&2
  exit 1
fi

CONFIG_FILE="${HOME}/.jetbrains/mcp/mcp.json"
mkdir -p "$(dirname "$CONFIG_FILE")"

python3 - "$CONFIG_FILE" <<'PY'
import json
import os
import stat
import sys
import tempfile
from pathlib import Path

config_path = Path(sys.argv[1])
playwright_config = {
    "command": "npx",
    "args": ["-y", "@playwright/mcp@latest", "--headless"],
}

if config_path.exists():
    try:
        with config_path.open(encoding="utf-8") as config_file:
            config = json.load(config_file)
    except (OSError, json.JSONDecodeError) as error:
        print(f"Cannot read valid JSON from {config_path}: {error}", file=sys.stderr)
        sys.exit(1)
    file_mode = stat.S_IMODE(config_path.stat().st_mode)
else:
    config = {}
    file_mode = 0o600

if not isinstance(config, dict):
    print(f"The root value in {config_path} must be a JSON object.", file=sys.stderr)
    sys.exit(1)

servers = config.setdefault("mcpServers", {})
if not isinstance(servers, dict):
    print(f"The mcpServers value in {config_path} must be a JSON object.", file=sys.stderr)
    sys.exit(1)

existing = servers.get("playwright")
if existing == playwright_config:
    print(f"Playwright MCP is already configured in {config_path}.")
    sys.exit(0)
if existing is not None:
    print(
        f"A different 'playwright' server is already configured in {config_path}; "
        "it was left unchanged.",
        file=sys.stderr,
    )
    sys.exit(1)

servers["playwright"] = playwright_config
temporary_path = None
try:
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=config_path.parent, delete=False
    ) as temporary_file:
        temporary_path = Path(temporary_file.name)
        json.dump(config, temporary_file, indent=2)
        temporary_file.write("\n")
        temporary_file.flush()
        os.fsync(temporary_file.fileno())
    os.chmod(temporary_path, file_mode)
    os.replace(temporary_path, config_path)
except OSError as error:
    if temporary_path is not None:
        temporary_path.unlink(missing_ok=True)
    print(f"Could not update {config_path}: {error}", file=sys.stderr)
    sys.exit(1)

print(f"Configured Playwright MCP in {config_path}.")
PY

echo "Start a new Air session, then run /mcp to verify the server is active."
