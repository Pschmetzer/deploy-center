#!/bin/bash
# deploys undo-window: made-up states and times; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

expect "building: cancel" "$(lib undo_from BUILDING 1000 1500 60)" cancel
expect "live 30 s ago: rollback" "$(lib undo_from READY 1000 1030 60)" rollback
expect "live 90 s ago: closed" "$(lib undo_from READY 1000 1090 60)" closed
expect "failed: nothing to undo" "$(lib undo_from ERROR 1000 1010 60)" closed
expect "no state: unknown" "$(lib undo_from '' 1000 1010 60)" unknown
expect "live without a time: unknown" "$(lib undo_from READY '' 1010 60)" unknown
expect "a state nobody knows: unknown" "$(lib undo_from 'deploy:success' 1000 1010 60)" unknown
# whole command: the phase decides, and the window runs from when it went live, not from the start of the build
run() { ( DEPLOYS_LIB=1 . ./deploys; . lib/x-undo-window.sh
  safe_name() { :; }; resolve() { export PNAME="$1" PID=p1 PLAT="${HOST:-fake}"; }
  printf '#!/bin/bash\necho \047[%s]\047\n' "$1" > "$tmp/self"; chmod +x "$tmp/self"; export SELF="$tmp/self"; x_undo_window_main web --json | jq -r .way ); }
now="$(date +%s)"
expect "deploy:success is live" "$(run '{"id":"p1","lastState":"deploy:success","phase":"ready","lastAt":'$((now-600))',"liveAt":'$((now-10))'}')" rollback
expect "build:active is still building" "$(run '{"id":"p1","lastState":"build:active","phase":"building","lastAt":'$((now-600))'}')" cancel
expect "a deploy hook has no way back" "$(HOST=hook run '{"id":"p1","lastState":"triggered","phase":"queued","lastAt":'$((now-5))'}')" closed
exit "$fails"
