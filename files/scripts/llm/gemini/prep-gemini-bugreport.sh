#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${GEMINI_BUG_OUT_DIR:-$HOME/Desktop/gemini-paste-bug}"
OPEN_FINDER=1
OPEN_CHROME=1
EXPLICIT_SHOT="${GEMINI_BUG_SHOT:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-open)
      OPEN_FINDER=0
      OPEN_CHROME=0
      shift
      ;;
    --no-finder)
      OPEN_FINDER=0
      shift
      ;;
    --no-browser)
      OPEN_CHROME=0
      shift
      ;;
    --shot)
      EXPLICIT_SHOT="${2:?--shot requires a path}"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

mkdir -p "$OUT_DIR"

REPORT="$OUT_DIR/report.txt"
CLIP_CHECK="$OUT_DIR/pbpaste-cat-vte.txt"
ENV_INFO="$OUT_DIR/env.txt"

# Capture clipboard with visible control chars/line ends and ensure trailing newline
{
  pbpaste | perl -pe 's/\e\[[0-9;]*[mGKHF]//g' | cat -vte || true
  printf '\n'
} > "$CLIP_CHECK"

{
  echo "Host: $(scutil --get LocalHostName 2>/dev/null || hostname)"
  echo "macOS: $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  echo "Arch: $(uname -m)"
  echo "Shell: $SHELL ($BASH_VERSION)"
  chrome_ver=$(/Applications/Google\ Chrome.app/Contents/MacOS/Google\ Chrome --version 2>/dev/null | xargs || true)
  echo "Chrome: ${chrome_ver:-unknown}"
  echo "Clipboard types: $(osascript -e 'clipboard info' 2>/dev/null || true)"
} > "$ENV_INFO"

stat_mtime() {
  local file="$1"
  if [[ -x /usr/bin/stat ]]; then
    /usr/bin/stat -f '%m' "$file"
  else
    stat -c '%Y' "$file"
  fi
}

resolve_shot_path() {
  local candidate="$1"
  if [[ -f "$candidate" ]]; then
    printf '%s\n' "$candidate"
    return 0
  fi

  # Retry swapping regular spaces and macOS screenshot narrow NBSP (U+202F)
  local alt_nnbsp alt_space match
  alt_nnbsp=$(LC_ALL=C printf '%s' "$candidate" | python3 -c 'import sys; s=sys.stdin.read(); print(s.replace(" ", "\u202f"), end="")' 2>/dev/null || true)
  alt_space=$(LC_ALL=C printf '%s' "$candidate" | python3 -c 'import sys; s=sys.stdin.read(); print(s.replace("\u202f", " "), end="")' 2>/dev/null || true)

  for match in "$alt_nnbsp" "$alt_space"; do
    if [[ -n "$match" && -f "$match" ]]; then
      printf '%s\n' "$match"
      return 0
    fi
  done

  return 1
}

latest_shot=""
if [[ -n "$EXPLICIT_SHOT" ]]; then
  latest_shot=$(resolve_shot_path "$EXPLICIT_SHOT") || {
    echo "Shot not found: $EXPLICIT_SHOT" >&2
    exit 1
  }
else
  shopt -s nocaseglob nullglob
  latest_shot_mtime=0
  for shot in "$HOME"/Desktop/screenshot*.png \
              "$HOME"/Desktop/screenshot*.jpg \
              "$HOME"/Desktop/*1.33*.jpg; do
    [[ -f "$shot" ]] || continue
    shot_mtime=$(stat_mtime "$shot")
    if (( shot_mtime > latest_shot_mtime )); then
      latest_shot="$shot"
      latest_shot_mtime=$shot_mtime
    fi
  done
fi

staged_shot="none (attach manually)"
if [[ -n "$latest_shot" ]]; then
  dest_shot="$OUT_DIR/$(basename "$latest_shot")"
  if [[ "$latest_shot" != "$dest_shot" ]]; then
    cp -f "$latest_shot" "$dest_shot"
  fi
  staged_shot="$dest_shot"
fi

{
  cat <<EOF
Summary: Pasting indentation-sensitive text (YAML, Compose, code blocks) into Gemini web prompt/Canvas flattens leading spaces on list/nested lines.

Environment:
$(cat "$ENV_INFO")
Source: administrator@media02.johnson.int:/home/media/docker/docker-compose.yml (phpldapadmin service)
Staged screenshot: $staged_shot

Reproduction:
1. Copy indented terminal output (verified intact via pbpaste | cat -vte).
2. Paste into gemini.google.com prompt or Canvas (including inside fenced code blocks).
3. Leading indentation on nested lines (e.g., "      - openldap") is stripped.

pbpaste | cat -vte snapshot:
$(head -n 40 "$CLIP_CHECK")
EOF
  printf '\n'
} > "$REPORT"

pbcopy < "$REPORT"

if (( OPEN_CHROME )); then
  open -a "Google Chrome" "https://gemini.google.com"
fi
if (( OPEN_FINDER )); then
  open "$OUT_DIR"
fi

echo "Ready. Report copied to clipboard; staged dir: $OUT_DIR"
