#!/bin/bash
# Backlog batch: preflight PATH, provider-status lists, session-actions matching, settings export/import. Nothing online.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] lacks [$3]"; fails=$((fails+1)) ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
run() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

# --- 1 preflight: node_modules/.bin is on the PATH; 127 says "npm install"
p="$tmp/proj"; mkdir -p "$p/node_modules/.bin"
printf '#!/bin/sh\necho fakebuild-ran\n' > "$p/node_modules/.bin/fakebuild"; chmod +x "$p/node_modules/.bin/fakebuild"
printf '{"buildCommand":"fakebuild"}' > "$p/vercel.json"
out="$(run x_preflight_main "$p" --yes 2>&1)"; rc=$?
expect "preflight finds node_modules/.bin" "$rc" 0
has "preflight output of the local program" "$out" "fakebuild-ran"
printf '{"buildCommand":"no-such-program-xyz"}' > "$p/vercel.json"
out="$(run x_preflight_main "$p" --yes 2>&1)"; rc=$?
expect "preflight 127 exit kept" "$rc" 127
has "preflight 127 says npm install" "$out" "npm install"
case "$out" in *"fix this before you pay"*) echo "FAIL 127 is not a build error"; fails=$((fails+1)) ;; *) echo "ok   127 is not called a build error" ;; esac
exit "$fails"
