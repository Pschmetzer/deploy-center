#!/bin/bash
# A file that cannot be read on the first try ("Interrupted system call" in a launchd job) is read again.
# Stand-in: a copy of deploys whose lib/hooks.sh fails once. Run: tests/source-retry-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
cp -R deploys lib providers integrations VERSION "$tmp/"
{ printf '[ -e "%s/once" ] || { : > "%s/once"; return 1; }\n' "$tmp" "$tmp"; cat lib/hooks.sh; } > "$tmp/lib/hooks.sh"
git init -q "$tmp/repo"
if "$tmp/deploys" hooks status "$tmp/repo" --json 2>"$tmp/err" | jq -e '.installed == false' >/dev/null; then
  echo "ok   source: a failed read is tried again"
else echo "FAIL source: a failed read is tried again: $(head -3 "$tmp/err")"; exit 1; fi
