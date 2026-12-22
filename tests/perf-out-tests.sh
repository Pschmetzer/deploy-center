#!/bin/bash
# Tests for the load of the Mac handed on (lib/x-perf-out.sh): `deploys perf metrics|advice`, the Mac lines of `deploys evening`
# and `deploys report`, and the status line (integrations/prompt/deploys-prompt.sh --mac). Made-up figures; nothing real.
# Run: bash tests/perf-out-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }
hasno() { case "$2" in *"$3"*) fail "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
now=1800000000   # 2027-01-15 08:00:00 UTC
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 TZ=UTC LC_ALL=C DEPLOYS_NOTIFY=0 DEPLOYS_PERF_NOTIFY_CMD=true
export DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions" DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
export DEPLOYS_PERF_NOW="$now" DEPLOYS_NOW="$now"
P="$DEPLOYS_CONFIG/perf"; mkdir -p "$HOME" "$P/usage" "$DEPLOYS_LOCAL_SESSIONS_DIR"
fx="$tmp/fx"; cp -R tests/fixtures/perf-guard "$fx"; export DEPLOYS_PERF_FIXTURE="$fx"
cli() { bash ./deploys "$@"; }

# --- nothing measured yet: nothing is made up ---
expect "metrics without the agent: only up 0" "$(cli perf metrics | grep -v '^#')" "deploycenter_mac_up 0"
hasno "evening without figures: no Mac lines" "$(cli evening --offline --no-file --no-notify)" "This Mac"
hasno "report without figures: no Mac part" "$(cli report --no-savings)" "This Mac"

# --- the figures of a week ---
cat > "$P/status.json" <<J
{"time":$((now - 60)),"level":"yellow","admit":false,"hold":["x"],"load":{"perCore":2.14,"cores":10},"memory":{"freePct":31},"swap":{"usedMB":1024,"swapoutMBPerMin":0},
 "disk":{"freeGB":120.5},"claudeSessions":4,"checks":{"running":2,"weight":2.5,"cap":3},"top":[{"name":"Secret App"}]}
J
echo '{"cpu":{"claude":3600,"deploycenter":60,"other":1140},"min":{"green":300,"yellow":70,"red":14},"apps":{"Secret App":900},"sessions":{"aaaa":{"title":"Fix the cart","dir":"shop","cpu":3000,"gbh":2,"tests":4},"bbbb":{"title":"","dir":"blog","cpu":600,"gbh":1,"tests":0}}}' > "$P/usage/2027-01-15.json"
echo '{"cpu":{"claude":7200},"min":{"red":30,"yellow":10}}' > "$P/usage/2027-01-13.json"
echo '{"cpu":{"claude":3600},"min":{"red":100,"yellow":20}}' > "$P/usage/2027-01-06.json"
{ echo "{\"t\":$((now - 120)),\"lvl\":\"yellow\",\"lpc\":2}"; echo "{\"t\":$((now - 60)),\"lvl\":\"red\",\"lpc\":5}"; } > "$P/history.jsonl"
{ echo "{\"t\":$((now - 3600)),\"w\":0,\"k\":\"light\",\"r\":\"pass\"}"; echo "{\"t\":$((now - 1800)),\"w\":600,\"k\":\"pool\",\"r\":\"refused\"}"
  echo "{\"t\":$((now - 1700)),\"w\":120,\"k\":\"pool\",\"r\":\"waited\"}"; } > "$P/gate.jsonl"
for i in 1 2; do echo "{\"t\":$((now - i * 60)),\"key\":\"vitest|shop\",\"what\":\"3x vitest in shop\",\"by\":\"cpu\",\"n\":3,\"lpc\":5,\"lvl\":\"red\"}"; done > "$P/causes.jsonl"

m="$(cli perf metrics)"
has "metrics: the level as one of three" "$m" 'deploycenter_mac_level{level="yellow"} 1'
has "metrics: the others are 0" "$m" 'deploycenter_mac_level{level="red"} 0'
has "metrics: bytes, not MB" "$m" 'deploycenter_mac_swap_used_bytes 1073741824'
has "metrics: a figure that is 0 is there" "$m" 'deploycenter_mac_swapout_bytes_per_minute 0'
has "metrics: minutes per level" "$m" 'deploycenter_mac_minutes_24h{level="red"} 1'
has "metrics: CPU time by owner" "$m" 'deploycenter_mac_cpu_today_seconds{owner="other"} 1140'
has "metrics: the brake" "$m" 'deploycenter_mac_gate_wait_seconds_24h 720'
hasno "metrics: no program" "$m" "Secret App"; hasno "metrics: no session" "$m" "cart"; hasno "metrics: no folder" "$m" "shop"
expect "metrics: every line is a comment or name, labels and a number" "$(grep -Evc '^(# (HELP|TYPE) deploycenter_mac_[a-z0-9_]+ .+|deploycenter_mac_[a-z0-9_]+(\{[a-z]+="[a-z]+"\})? -?[0-9.]+)$' <<<"$m")" "0"
expect "metrics: HELP and TYPE once per name" "$(grep '^# TYPE' <<<"$m" | sort | uniq -d | wc -l | tr -d ' ')" "0"
expect "metrics: an old status is not up" "$(DEPLOYS_PERF_NOW=$((now + 900)) cli perf metrics | grep '^deploycenter_mac_up')" "deploycenter_mac_up 0"

# --- advice ---
sysctl() { printf '1\n61\n51539607552\n10\n{ %s %s 2.00 }\ntotal = 8192.00M  used = 1024.00M  free = 7168.00M  (encrypted)\n' "$1" "$1" > "$fx/sysctl"; }
printf '1 1 100 /sbin/launchd\n' > "$fx/ps"; sysctl 2.00
for i in 1 2 3; do echo "{\"k\":\"vitest\",\"s\":$((now - i * 1000)),\"d\":300,\"cpu\":9,\"mb\":1,\"dir\":\"shop\",\"lvl\":\"green\"}"; done > "$P/runs.jsonl"
a="$(cli perf advice --json)"
expect "room: full tests now" "$(jq -c '[.fullTests,.oneTestFile,.usualTestRunS,.instead]' <<<"$a")" '["now","now",300,[]]'
cat > "$fx/ps" <<'E'
  700     1 100000 /bin/zsh -c x
  701   700 300000 node /w/a/node_modules/.bin/tsc --noEmit
E
a="$(cli perf advice --json)"
expect "one check runs: a full run does not fit next to it (as perf wait --pool)" "$(jq -c '[.fullTests,.oneTestFile]' <<<"$a")" '["later","now"]'
sysctl 50.00
a="$(cli perf advice --json)"
expect "red: later, not one file either" "$(jq -c '[.fullTests,.oneTestFile,.level,.usualWaitS]' <<<"$a")" '["later","later","red",360]'
has "red: the night queue is named" "$(cli perf advice)" "deploys night-queue add"
cli perf advice now >/dev/null 2>&1; expect "advice takes no words" "$?" "2"

# --- evening and report ---
e="$(cli evening --offline --no-file --no-notify)"
expect "evening: three lines about the Mac" "$(grep -c 'This Mac:\|Load brake:\|Most Mac time:' <<<"$e")" "3"
has "evening: the level and the cause" "$e" "This Mac: 14 min red, 70 min yellow, mostly 3x vitest in shop"
has "evening: the brake" "$e" "Load brake: 2 of 3 heavy commands waited, 12 min in all, 1 not started"
has "evening: the session by title" "$e" "Most Mac time: Fix the cart (shop, 50 min CPU); 24 % was neither Claude nor Deploy Center"
expect "evening --json has them too" "$(cli evening --offline --no-file --no-notify --json | jq -c '.mac | [.redMin,.gate.waited,.top.title]')" '[14,2,"Fix the cart"]'
hasno "evening --hours: the figures are of the day, so not there" "$(cli evening --offline --no-file --no-notify --hours 2)" "This Mac"
r="$(cli report --no-savings)"
has "report: this week against the one before" "$r" "This Mac, last 7 days — 44 min red (100 the week before)"
has "report: red minutes per day" "$r" "13/01 30 · 15/01 14"
expect "report --json" "$(cli report --no-savings --json | jq -c '.mac | [.redMin,.previous.redMin,.cpuMin,(.perDay | length)]')" '[44,100,200,2]'
md="$(cli report --no-savings --md)"; has "report --md" "$md" "Load of this Mac, last 7 days: 44"
hasno "a report is passed on: no session, no folder" "$md$r" "cart"
expect "report --csv stays per project" "$(cli report --no-savings --csv)" "project,platform,deploys,failures,build_minutes"

# --- the status line ---
line() { bash integrations/prompt/deploys-prompt.sh --mac "$@"; }
st() { echo "{\"time\":$(($(date +%s) - $2)),\"level\":\"$1\",\"load\":{\"perCore\":2.14}}" > "$P/status.json"; }
st yellow 30; expect "status line" "$(line)" "Mac yellow, load 2.1"
expect "status line in German" "$(DEPLOYS_LANG=de line)" "Mac gelb, Last 2,1"
expect "status line for tmux" "$(line --tmux)" "#[fg=yellow]Mac yellow, load 2.1#[default]"
st green 30; expect "green: nothing" "$(line)" ""
st red 900; expect "a status of 15 min ago: nothing" "$(line)" ""
rm -f "$P/status.json"; expect "no agent: nothing, exit 0" "$(line; echo $?)" "0"

[ "$fails" = 0 ] && echo "all perf out tests passed" || { echo "$fails perf out test(s) failed"; exit 1; }
