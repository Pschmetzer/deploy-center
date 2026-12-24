#!/bin/bash
# deploys-open.sh — the ⌘↵ action of the Alfred filter: "open <platform>:<name>" (or "open <name>") → deploys open.
# Only a project name passes (letters, digits, . _ : -, one / for project/service); anything else is refused.
set -euo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
arg="${1:-}"; name="${arg#open }"
[[ "$arg" == "open "* && "$name" =~ ^[A-Za-z0-9._:-]+(/[A-Za-z0-9._-]+)?$ && "$name" != *..* ]] || { echo "Not a project: $arg" >&2; exit 1; }
# shellcheck source=find-cli.sh
. "$(dirname "$0")/find-cli.sh"
bin="$(alfred_cli)"; [ -n "$bin" ] || bin="deploys"
# Without the CLI, ⌘↵ would do nothing at all: a notification says what is missing (fixed text, nothing from the input).
if ! command -v "$bin" >/dev/null 2>&1; then
  case "${DEPLOYS_LANG:-${LANG:-}${LC_ALL:-}$(defaults read -g AppleLocale 2>/dev/null || true)}" in
    *de*) msg="deploys wurde nicht gefunden. Installiere Deploy Center oder setze DEPLOYS im Workflow." ;;
    *) msg="deploys was not found. Install Deploy Center or set DEPLOYS in the workflow." ;;
  esac
  command -v osascript >/dev/null 2>&1 && osascript -e "display notification \"$msg\" with title \"Deploy Center\"" >/dev/null 2>&1 || true
  echo "$msg" >&2
  exit 127
fi
exec "$bin" open "$name"
