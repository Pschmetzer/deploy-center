#!/bin/bash
# Main watch: since when main is green or red, the last green commit, red hours per day.
. "$(dirname "$0")/lib.sh"
set +e
export TZ=UTC
mkdir -p "$DEPLOYS_CONFIG"
run() { CONFIG_DIR="$DEPLOYS_CONFIG" bash -c 'atomic_write() { cat > "$1"; }; die() { echo "$*" >&2; exit 1; }; . lib/autofixmain.sh; '"$1"; }
S="$DEPLOYS_CONFIG/autofix-main.json"; H="$DEPLOYS_CONFIG/autofix-main-history.json"
mark() { O="$1" N="$2" T="$3" run 'af_main_mark "$O" "$N" "$T"' | jq -r .since; }
g='{"green":"a","since":100}'
expect "green gets a time" "$(mark '{}' "$g" 100)" 100
expect "green stays green" "$(mark "$g" "$g" 200)" 100
r='{"green":"a","redSince":"b"}'
expect "red starts anew" "$(mark "$g" "$r" 300)" 300
# 2026-01-01 23:00 UTC to 01:30 the next day.
run 'af_main_count web "{\"redSince\":\"b\",\"tick\":1767308400}" 1767317400'
expect "red hours are split by day" "$(jq -c .web "$H")" '{"2026-01-01":3600,"2026-01-02":5400}'
run 'af_main_count web "{\"green\":\"a\",\"tick\":1767317400}" 1767320000'
expect "green time is not counted" "$(jq -c '.web | add' "$H")" 9000
echo '{"web":{"redSince":"bbbbbbbbbb","green":"aaaaaaaaaa","since":1767308400}}' > "$S"
expect "status in hours" "$(run 'af_cfg_main status --json' | jq -c '.projects.web.redHours')" '{"2026-01-01":1,"2026-01-02":1.5}'
expect "status says it" "$(run 'af_cfg_main status' | sed -n 2p)" "web: main is red since bbbbbbb (2026-01-01 23:00), last green aaaaaaa"
# The check itself: a failed production build of the head is red, a green one is the last green.
check() { run 'af_heads() { echo "$HEADS"; }; st="{\"fires\":[]}"; all="[]"; dry=; af_main_check'; }
rm -f "$S" "$H"
HEADS='[{"platform":"vercel","name":"web","repo":"me/web","headSha":"aaaa111","latestSha":"aaaa111","latestState":"READY"}]' check
expect "production green at the head" "$(jq -r '.web | "\(.green) \(.since != null)"' "$S")" "aaaa111 true"
HEADS='[{"platform":"vercel","name":"web","repo":"me/web","headSha":"bbbb222","latestSha":"bbbb222","latestState":"ERROR"}]' check
expect "production red at the head" "$(jq -r '.web | "\(.redSince) \(.green)"' "$S")" "bbbb222 aaaa111"
exit "$fails"
