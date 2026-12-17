#!/bin/bash
# tests/cpuhog-tests.sh — `deploys cpuhog`: a core busy for long is reported once, a short burst is not.
set -u
. "$(dirname "$0")/isolate.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T" "$HOME"' EXIT
export DEPLOYS_CONFIG="$T/config" DEPLOYS_PERF_FIXTURE="$T/fx"; mkdir -p "$DEPLOYS_CONFIG" "$T/fx"
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }
printf '#!/bin/sh\necho "$1" >> "%s"\n' "$T/notes" > "$T/notify"; chmod +x "$T/notify"; export DEPLOYS_PERF_NOTIFY_CMD="$T/notify"
PERF_DIR="$DEPLOYS_CONFIG/perf"
perf_conf() { echo '{}'; }; perf_src() { cat "$DEPLOYS_PERF_FIXTURE/$1"; }; perf_now() { echo "$NOW"; }
perf_stamp() { cat "$PERF_DIR/$1" 2>/dev/null || echo 0; }; perf_notify() { "$DEPLOYS_PERF_NOTIFY_CMD" "$@"; }; perf_log() { :; }
. "$ROOT/lib/x-cpuhog.sh"
look() {  # look <time> <cpu of the renderer> <cpu of the burst>
  NOW="$1"; printf '  10 %s /Apps/Big.app/Contents/Frameworks/Helper --type=renderer\n  20 %s /usr/bin/burst\n' "$2" "$3" > "$T/fx/ps-cpu"; cpuhog_tick; }
look 10000 1:00.00 0:00.00
look 10300 6:00.00 5:00.00
look 10600 11:00.00 5:01.00
[ "$(cpuhog_json)" = '[]' ] && ok "10 minutes are not yet long" || bad "too early: $(cpuhog_json)"
look 10900 16:00.00 5:02.00
[ "$(cpuhog_json)" = '[{"pid":10,"name":"Big (renderer)","min":15}]' ] && ok "15 minutes on a core: listed; the burst is not" || bad "list: $(cpuhog_json)"
look 11200 21:00.00 5:03.00
[ "$(grep -c . "$T/notes")" = 1 ] && ok "told once" || bad "notes: $(cat "$T/notes" 2>/dev/null)"
look 11500 21:05.00 5:04.00
[ "$(cpuhog_json)" = '[]' ] && ok "quiet again: off the list" || bad "after quiet: $(cpuhog_json)"
printf '1 0 bash /x/deploys prs run\n2 1 bash /x/deploys prs run\n3 0 bash /x/deploys changed --json\n' > "$T/fx/ps-agents"
[ "$(cpuhog_agents)" = '{"runs":2,"processes":3}' ] && ok "subshells are no runs" || bad "agents: $(cpuhog_agents)"
exit "$fail"
