#!/bin/bash
# With --json every on/off status answers JSON ({"on": …}), never the text for people (on_json, lib/cliout.sh).
. "$(dirname "$0")/lib.sh"
export DEPLOYS_LAUNCH_DIR="$tmp/launch" DEPLOYS_JOURNAL="$tmp/journal.jsonl"; mkdir -p "$DEPLOYS_LAUNCH_DIR" "$tmp/bin" "$DEPLOYS_CONFIG/disk"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/launchctl"; printf '#!/bin/bash\nexit 7\n' > "$tmp/bin/curl"; chmod +x "$tmp/bin/"*; export PATH="$tmp/bin:$PATH"
js() { cli "$@" --json 2>/dev/null; }

echo local > "$DEPLOYS_CONFIG/autofix-engine"
# Two at a time: each start of deploys costs a moment.
n=0
while IFS='|' read -r c want; do
  n=$((n + 1)); ( out="$(js $c | jq -c . 2>&1)"; expect "$c --json" "$out" "$want" ) > "$tmp/r.$(printf %02d "$n")" &
  [ $((n % 2)) = 1 ] || wait
done <<'L'
pg-idle status|{"on":false}
cloud-move status|{"on":false}
prs claude auto status|{"on":false}
env-diff warn status|{"on":false}
night-queue schedule status|{"on":false}
nightly schedule|{"on":false}
prs schedule status|{"on":false}
guard schedule|{"on":false}
disk auto-all|{"on":false}
idle-archive status|{"on":false,"minutes":60}
repos schedule status|{"on":false,"last":null}
repos clean schedule status|{"on":false,"last":null}
repos rescue schedule status|{"on":false,"last":null}
clean schedule status|{"on":false,"minFreeGB":null,"worktrees":false}
disk schedule status|{"on":false,"minFreeGB":100,"agent":false,"lastRunAt":null}
autofix engine|{"engine":"local"}
settings list|{"files":["providers.json","vercel-repos.json"]}
L
wait; cat "$tmp"/r.*; fails=$((fails + $(cat "$tmp"/r.* | grep -c '^FAIL')))

has "mcp-shared status --json" "$(js mcp-shared status | jq -c 'del(.processes, .mb)')" '{"registered":false,"shared":false,"answers":false}'
# On: the same commands say so, with what they know.
echo '{"auto":true,"minFreeGB":80}' > "$DEPLOYS_CONFIG/disk.json"; echo 1700000000 > "$DEPLOYS_CONFIG/disk/last-free"
expect "disk schedule status --json: on" "$(js disk schedule status | jq -c .)" '{"on":true,"minFreeGB":80,"agent":false,"lastRunAt":1700000000}'
echo '{"ranAt":"2026-01-02T03:04:05Z","summary":{"repos":3,"needsHand":1},"repos":[]}' > "$DEPLOYS_CONFIG/repos-last.json"
: > "$DEPLOYS_LAUNCH_DIR/com.deploycenter.repos.plist"
expect "repos schedule status --json: on, with the last run" "$(js repos schedule status | jq -c .)" '{"on":true,"last":{"ranAt":"2026-01-02T03:04:05Z","summary":{"repos":3,"needsHand":1}}}'
expect "without --json: the text as before" "$(cli pg-idle status)" "off"
exit "$fails"
