#!/bin/bash
# deploys agenda (lib/x-agenda.sh): everything planned, soonest first, with closed-window marks.
. "$(dirname "$0")/lib.sh"
export TZ=UTC DEPLOYS_NOW="fri 10:00 2026-12-11" DEPLOYS_LAUNCH_DIR="$tmp/agents"
has "nothing planned" "$(cli agenda)" "nothing"
echo '{"daily":{"at":"09:00","args":["--when-green"],"weekdays":true}}' > "$DEPLOYS_CONFIG/schedule.json"
echo '{"dates":["2026-12-15"]}' > "$DEPLOYS_CONFIG/schedule-skip.json"
echo '{"at":"08:30","weekdays":false,"yes":false}' > "$DEPLOYS_CONFIG/prepare.json"
echo '[{"platform":"vercel","name":"shop","at":1797012000,"sha":"abc1234def","grace":1800}]' > "$DEPLOYS_CONFIG/deploy-at.json"
echo '{"deny":[{"days":["mon"],"from":"08:00","to":"10:00","reason":"Monday standup"}]}' > "$DEPLOYS_CONFIG/window.json"
j="$(cli agenda --days 5 --json)"
expect "soonest first: the deploy-at of today 18:00" "$(jq -c '.runs[0] | [.kind, .local, .deploys]' <<<"$j")" '["deploy-at","2026-12-11 18:00",true]'
expect "the daily deploy only on weekdays, from Monday" "$(jq -c '[.runs[] | select(.kind == "daily") | .local]' <<<"$j")" '["2026-12-14 09:00","2026-12-15 09:00","2026-12-16 09:00"]'
expect "a skipped day is marked" "$(jq -c '[.runs[] | select(.kind == "daily") | .skipped]' <<<"$j")" '[false,true,false]'
expect "Monday 09:00 falls into the closed window" "$(jq -r '.runs[] | select(.kind == "daily" and .local == "2026-12-14 09:00") | .windowClosed' <<<"$j")" "Monday standup"
expect "prepare every day, not a deploy (no --yes), no window mark" "$(jq -c '[.runs[] | select(.kind == "prepare")] | [length, (map(.windowClosed) | unique), (map(.deploys) | unique)]' <<<"$j")" '[5,[null],[false]]'
expect "the daily run's options" "$(jq -r '[.runs[] | select(.kind == "daily")][0].what' <<<"$j")" "deploy-changed --yes --when-green"
t="$(cli agenda --days 5)"
has "text: closed" "$t" "CLOSED: Monday standup (it would be refused)"
has "text: skipped" "$t" "skipped (schedule skip-next)"
has "text: deploy-at" "$t" "vercel:shop if the branch is still at abc1234"
expect "--days 1 ends after a day" "$(cli agenda --days 1 --json | jq -c '[.runs[].kind]')" '["deploy-at","prepare"]'
mkdir -p "$tmp/agents"; : > "$tmp/agents/app.deploycenter.nightly.plist"
has "the nightly job when its launchd job is there" "$(cli agenda --days 1)" "security check of every repo"
cli agenda --days 0 >/dev/null 2>&1; expect "--days 0: exit 2" "$?" "2"
echo '{"projects":{"shop":{"freeze":{"from":"2026-12-11","to":"2026-12-11","reason":"Audit"}}}}' > "$DEPLOYS_CONFIG/overrides.json"
has "a shared freeze at the run's time is marked" "$(cli agenda --days 1)" 'CLOSED: the shared deploy freeze "Audit"'
echo '{"projects":{"shop":{"window":{"days":["fri"],"from":"17:00","to":"19:00","tz":"UTC"}}}}' > "$DEPLOYS_CONFIG/overrides.json"
expect "inside the shared window at 18:00: open" "$(cli agenda --days 1 --json | jq -r '.runs[] | select(.kind == "deploy-at") | .windowClosed')" "null"
echo '{"projects":{"shop":{"window":{"days":["fri"],"from":"08:00","to":"12:00","tz":"UTC"}}}}' > "$DEPLOYS_CONFIG/overrides.json"
has "outside it, though open now: closed" "$(cli agenda --days 1)" "CLOSED: outside the shared deploy window"
has "listed in more" "$(cli more)" "agenda"
exit "$fails"
