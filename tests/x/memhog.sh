#!/bin/bash
# deploys memhog and its tick, with a made-up process list and notifier.
. "$(dirname "$0")/lib.sh"
set +e
printf '  10 9437184 /Applications/Big.app/Contents/MacOS/Big\n  11 204800 /bin/small\n   0 20000000 kernel_task\n' > "$tmp/ps"
printf '#!/bin/bash\necho "$1" >> "%s"\n' "$tmp/notes" > "$tmp/notify"; chmod +x "$tmp/notify"
export DEPLOYS_MEMHOG_PS="$tmp/ps" DEPLOYS_PERF_NOTIFY_CMD="$tmp/notify"
expect "only the big one" "$(cli memhog --json | jq -r '[.processes[].name]|join(",")')" "Big"
tick() { rm -f "$DEPLOYS_CONFIG/perf/memhog.stamp"; DEPLOYS_LIB=1 bash -c '. ./deploys >/dev/null 2>&1; memhog_tick'; }
tick; tick
expect "told once" "$(cat "$tmp/notes" 2>/dev/null)" "Big holds 9 GB"
mkdir -p "$DEPLOYS_CONFIG"; printf '{"memAlertMB":0}' > "$DEPLOYS_CONFIG/perf.json"; rm -f "$tmp/notes" "$DEPLOYS_CONFIG/perf/memhog.seen"
tick; expect "0 switches it off" "$(cat "$tmp/notes" 2>/dev/null)" ""
exit "$fails"
