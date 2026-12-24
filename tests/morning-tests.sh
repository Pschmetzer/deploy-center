#!/bin/bash
# Tests for `deploys morning` (lib/morning.sh): the night from the journal, prs-state.json and autofix.json, the
# file, the notification line and the schedule. Fakes only: no network, no launchd, no real HOME. Run: tests/morning-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_LIB=1 DEPLOYS_TESTING=1 HOME="$tmp/home" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/j.jsonl" DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=../deploys
. ./deploys
set +e

now="$(date +%s)"; iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
{
  echo "{\"at\":\"$(iso $((now - 3600)))\",\"platform\":\"vercel\",\"name\":\"shop\",\"result\":\"other\",\"detail\":\"Started by deploy-changed from the terminal\"}"
  echo "{\"at\":\"$(iso $((now - 1800)))\",\"platform\":\"vercel\",\"name\":\"shop\",\"result\":\"live\",\"detail\":\"ok\"}"
  echo "{\"at\":\"$(iso $((now - 1200)))\",\"platform\":\"render\",\"name\":\"api\",\"result\":\"failed\",\"detail\":\"build failed\"}"
  # A pull request that could not be merged is no failed build (isPRMerge in the app).
  echo "{\"at\":\"$(iso $((now - 900)))\",\"platform\":\"github\",\"name\":\"acme/web#12\",\"result\":\"failed\",\"detail\":\"merge conflict\"}"
  echo "{\"at\":\"$(iso $((now - 200000)))\",\"platform\":\"render\",\"name\":\"old\",\"result\":\"failed\",\"detail\":\"long ago\"}"
  echo "not json"
} > "$DEPLOYS_JOURNAL"
prs="{\"events\":[{\"at\":$((now - 600)),\"kind\":\"merge\",\"result\":\"merged\",\"repo\":\"acme/web\",\"pr\":7,\"title\":\"fix: a\"},
  {\"at\":$((now - 600)),\"kind\":\"resolve\",\"result\":\"failed\",\"repo\":\"acme/web\",\"pr\":8,\"title\":\"x\"},
  {\"at\":$((now - 200000)),\"kind\":\"merge\",\"result\":\"merged\",\"repo\":\"acme/web\",\"pr\":1,\"title\":\"old\"}]}"
af="{\"fires\":[{\"at\":$((now - 900)),\"project\":\"api\",\"status\":\"fired\"},{\"at\":$((now - 200000)),\"project\":\"old\",\"status\":\"fired\"}]}"
w='[{"platform":"vercel","name":"blog","pendingCommits":3}]'

out="$(morning_from "$now" 24 "$prs" "$af" "$w" < "$DEPLOYS_JOURNAL")"
expect "morning: deployed once per project" "$(jq -c '[.deployed[].name]' <<<"$out")" '["shop"]'
expect "morning: failed in the last hours only" "$(jq -c '[.failed[].name]' <<<"$out")" '["api"]'
mended="$( { echo "{\"at\":\"$(iso $((now - 900)))\",\"platform\":\"vercel\",\"name\":\"site\",\"result\":\"live\"}"
  echo "{\"at\":\"$(iso $((now - 1800)))\",\"platform\":\"vercel\",\"name\":\"site\",\"result\":\"failed\"}"; } | morning_from "$now" 24 '{}' '{"fires":[]}' null)"
expect "morning: a build repaired since is not failed" "$(jq -c '[.failed, [.deployed[].name]]' <<<"$mended")" '[[],["site"]]'
expect "morning: merged PRs only, in the time" "$(jq -c '[.merged[].pr]' <<<"$out")" '[7]'
expect "morning: autofix in the time" "$(jq -c '.autofix' <<<"$out")" '{"handedOver":1,"projects":["api"]}'
expect "morning: waiting" "$(jq -c '[.waiting[].name]' <<<"$out")" '["blog"]'
expect "morning: the notification line" "$(morning_line <<<"$out")" "1 deployed, 1 failed, 1 PR merged, 1 waiting, 1 to autofix"
expect "morning: the text names the waiting project" "$(morning_text <<<"$out" | grep -c 'blog (vercel), 3 commits')" "1"
out="$(morning_from "$now" 24 '{}' '{"fires":[]}' null < /dev/null)"
expect "morning: nothing at all, waiting not read" "$(morning_line <<<"$out")" "0 deployed, 0 failed, 0 PRs merged"
expect "morning: the text says waiting was not read" "$(morning_text <<<"$out" | grep -c 'Still waiting: not read')" "1"
# A busy day's state is over 1 MB: too long for an argument, so jq reads it as a file.
big="$(jq -nc --argjson at "$((now - 60))" '{events: [range(5000) | {at: $at, kind: "merge", result: "merged", repo: "acme/web", pr: ., title: ("x" * 200)}]}')"
expect "morning: a large state is read" "$(morning_from "$now" 24 "$big" '{"fires":[]}' null < /dev/null | jq '.merged | length')" "5000"

# --- Claude Code sessions that need someone (deploys control) ---
expect "morning: no session control, no sessions" "$(morning_sessions <<<'{}' | jq -c .sessions)" "null"
sleep 300 & live=$!
mkdir -p "$DEPLOYS_CONFIG/control/sessions"
printf '{"session":"aaaa1111","cwd":"/w/shop","pid":%s,"startedAt":%s,"lastAt":%s,"state":"working","bash":{"command":"npm test","since":%s}}' "$live" "$((now - 7200))" "$((now - 3600))" "$((now - 3600))" > "$DEPLOYS_CONFIG/control/sessions/aaaa1111.json"
printf '{"session":"bbbb2222","cwd":"/w/blog","pid":%s,"startedAt":%s,"lastAt":%s,"state":"waiting","waitingSince":%s}' "$live" "$((now - 7200))" "$((now - 600))" "$((now - 600))" > "$DEPLOYS_CONFIG/control/sessions/bbbb2222.json"
out="$(morning_sessions <<<'{}')"
expect "morning: the stuck session by folder, one waiting" "$(jq -c .sessions <<<"$out")" '{"stuck":["shop"],"waiting":1,"asking":0}'
expect "morning: one line in the text" "$(morning_text <<<"$(morning_from "$now" 24 '{}' '{"fires":[]}' null < /dev/null | jq -c --argjson s "$(jq -c .sessions <<<"$out")" '. + {sessions: $s}')" | grep '^  Claude Code')" "  Claude Code: 1 stuck (shop), 1 waits for you"
kill "$live" 2>/dev/null; wait "$live" 2>/dev/null
expect "morning: nothing needs you, no line" "$(morning_sessions <<<'{}' | jq -c .sessions)" "null"
rm -rf "$DEPLOYS_CONFIG/control"

# --- the command: a file, the newest 30 kept, offline, a bad option ---
mkdir -p "$DEPLOYS_CONFIG/morning"
for i in $(seq 1 35); do : > "$DEPLOYS_CONFIG/morning/2020-01-$(printf '%02d' "$i").txt"; done
# away_from_midnight [seconds]: a test that takes "today" apart from the run waits until the day cannot change under it.
away_from_midnight() { local s; s=$((86400 - 10#$(date +%H) * 3600 - 10#$(date +%M) * 60 - 10#$(date +%S))); [ "$s" -gt "${1:-60}" ] || sleep "$((s + 1))"; }
away_from_midnight 60
out="$(env -u DEPLOYS_LIB bash ./deploys morning --offline 2>&1)"; rc=$?
expect "morning --offline: exit 0" "$rc" "0"
expect "morning: today's file is written" "$(grep -c '^  Deployed: 1 (shop)' "$DEPLOYS_CONFIG/morning/$(date +%Y-%m-%d).txt" 2>/dev/null)" "1"
expect "morning: the newest 30 files stay" "$(find "$DEPLOYS_CONFIG/morning" -name '*.txt' | wc -l | tr -d ' ')" "30"
expect "morning --json: an object" "$(env -u DEPLOYS_LIB bash ./deploys morning --offline --no-file --json 2>/dev/null | jq -r '.deployed | length')" "1"
mkdir -p "$tmp/voice"; printf '#!/bin/bash\necho "$*" > "%s/said"\n' "$tmp" > "$tmp/voice/say"; chmod +x "$tmp/voice/say"
PATH="$tmp/voice:$PATH" env -u DEPLOYS_LIB bash ./deploys morning --offline --no-file --no-notify --speak >/dev/null 2>&1
expect "morning --speak: the voice reads the one line" "$(cat "$tmp/said" 2>/dev/null)" "Deploy Center, good morning. 1 deployed, 1 failed, 0 PRs merged"
rc=0; env -u DEPLOYS_LIB bash ./deploys morning --nope >/dev/null 2>&1 || rc=$?
expect "morning: an unknown option is a wrong call" "$rc" "2"
rc=0; env -u DEPLOYS_LIB bash ./deploys morning --hours 0 >/dev/null 2>&1 || rc=$?
expect "morning: --hours 0 is refused" "$rc" "2"

# --- schedule: a launchd job at 08:00 that runs `morning` ---
mkdir -p "$tmp/lc" "$tmp/agents"
printf '#!/bin/bash\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys morning schedule on >/dev/null 2>&1
plist="$tmp/agents/app.deploycenter.morning.plist"
expect "schedule: the job runs morning" "$(grep -c '<string>morning</string>' "$plist" 2>/dev/null)" "1"
expect "schedule: at 08:00" "$(grep -c '<key>Hour</key><integer>8</integer><key>Minute</key><integer>0</integer>' "$plist" 2>/dev/null)" "1"
expect "schedule status: on at 08:00" "$(PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys morning schedule status 2>&1)" "on, every day at 08:00"
rc=0; PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" env -u DEPLOYS_LIB bash ./deploys morning schedule on 25:00 >/dev/null 2>&1 || rc=$?
expect "schedule: a bad time is a wrong call (2)" "$rc" "2"
rc=0; DEPLOYS_READONLY=1 PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents2" env -u DEPLOYS_LIB bash ./deploys morning schedule on >/dev/null 2>&1 || rc=$?
expect "schedule: observers cannot turn it on" "$rc:$([ -e "$tmp/agents2/app.deploycenter.morning.plist" ] && echo file || echo none)" "1:none"

# Costs far above usual: only the spikes of the last day read, in the text and the notification line.
printf '#!/bin/bash\necho %s\n' "'{\"days\":[{\"day\":\"2026-01-07\"},{\"day\":\"2026-01-08\"}],\"spikes\":[{\"day\":\"2026-01-08\",\"service\":\"Functions\",\"project\":\"shop\",\"cost\":9,\"usual\":2},{\"day\":\"2026-01-07\",\"service\":\"Old\",\"project\":null,\"cost\":5,\"usual\":0}]}'" > "$tmp/costs-cli"; chmod +x "$tmp/costs-cli"
night='{"hours":24,"until":"2026-01-09T08:00:00Z","deployed":[],"failed":[],"merged":[],"autofix":{"handedOver":0,"projects":[]},"waiting":[]}'
m="$( SELF="$tmp/costs-cli"; : "$SELF"; is_enabled() { true; }; morning_costs 0 <<<"$night" )"
expect "costs: yesterday's service and project are named" "$(morning_text <<<"$m" | grep -A1 'far above' | tail -n 1)" '    Functions (shop): $9, usually $2'
expect "costs: and counted in the notification line" "$(morning_line <<<"$m" | grep -c '1 cost far above usual')" "1"
expect "costs: offline nothing is asked" "$(SELF="$tmp/costs-cli" morning_costs 1 <<<"$night" | jq -c '.costSpikes')" "[]"

echo
if [ "$fails" = 0 ]; then echo "all morning tests passed"; else echo "$fails morning test(s) failed"; exit 1; fi
