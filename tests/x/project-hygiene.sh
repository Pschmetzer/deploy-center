#!/bin/bash
# deploys project-hygiene (lib/x-project-hygiene.sh): stale, no owner, no approval rule, failing for days; the score. Made-up
# projects, no network.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NO_GITHUB=1
now="$(date +%s)"
iso() { jq -rn --argjson t "$1" '$t | todate'; }
jl() { jq -nc --arg at "$(iso "$1")" --arg n "$2" --arg r "$3" --arg d "${4:-}" '{at:$at, platform:"Vercel", name:$n, result:$r, seconds:null, detail:$d}' >> "$DEPLOYS_JOURNAL"; }

j="$(cli project-hygiene --json)"
expect "empty: no project" "$(jq -r '.total' <<<"$j")" "0"
expect "empty: score 100" "$(jq -r '.score' <<<"$j")" "100"
has "empty: text" "$(cli project-hygiene)" "No project"

day=86400
jl $((now - 200 * day)) shop-old live            # stale
jl $((now - 2 * day)) shop-web live              # tidy (with owner, guarded)
jl $((now - 20 * day)) shop-api live
jl $((now - 10 * day)) shop-api failed           # failing for 10 days
jl $((now - 1 * day)) shop-docs failed           # failed yesterday: not yet "failing"
jl $((now - 5 * day)) shop-cron other "Started from the app"
jl $((now - 3 * day)) shop-cron note "a note only"
jl $((now - 400 * day)) shop-gone live           # older than a year: not a project any more
printf '{"owners":{"shop-web":"team-web","shop-a*":"team-api","vercel:shop-docs":"team-docs","shop-cron":"team-ops"}}' > "$DEPLOYS_CONFIG/owners.json"
printf '{"projects":{"shop-web":{"approvals":1},"shop-cron":{"approvals":0},"shop-docs":{"approvals":0,"ignored":true}}}' > "$DEPLOYS_CONFIG/overrides.json"

j="$(cli project-hygiene --json)"
f() { jq -r --arg n "$1" '[.projects[] | select(.name == $n) | .findings[].id] | join(",")' <<<"$j"; }
expect "projects of the last year" "$(jq -r '.total' <<<"$j")" "5"
expect "older than a year: left out" "$(jq -r '[.projects[] | select(.name == "shop-gone")] | length' <<<"$j")" "0"
expect "stale and no owner" "$(f shop-old)" "stale,no-owner"
expect "tidy" "$(f shop-web)" ""
expect "failing for days (prefix owner)" "$(f shop-api)" "failing"
expect "a fresh failure is no finding; ignored is not unguarded" "$(f shop-docs)" ""
expect "no approval rule" "$(f shop-cron)" "unguarded"
expect "a start counts as a deploy" "$(jq -r '.projects[] | select(.name == "shop-cron") | .lastDeploy' <<<"$j")" "$(iso $((now - 5 * day)))"
expect "score: 2 of 5 tidy" "$(jq -r '.score' <<<"$j")" "40"
expect "counts" "$(jq -c '.counts' <<<"$j")" '{"failing":1,"no-owner":1,"stale":1,"unguarded":1}'
has "failing: the last good deploy" "$(jq -r '.projects[] | select(.name == "shop-api") | .findings[0].detail' <<<"$j")" "last good: $(iso $((now - 20 * day)))"
expect "most findings first" "$(jq -r '.projects[0].name' <<<"$j")" "shop-old"

t="$(cli project-hygiene)"
has "text: score" "$t" "2 of 5 project(s) tidy (score 40)"
has "text: a finding" "$t" "stale     shop-old (Vercel): no deploy for 200 days"
has "text: reads only" "$t" "nothing was changed"
cli project-hygiene >/dev/null; expect "exit 0 without --min-score" "$?" "0"
cli project-hygiene --min-score 50 >/dev/null; expect "below --min-score: exit 1" "$?" "1"
cli project-hygiene --min-score 40 >/dev/null; expect "at --min-score: exit 0" "$?" "0"
expect "--days 365: nothing stale" "$(cli project-hygiene --days 365 --json | jq -r '.counts.stale // 0')" "0"
expect "--failing-days 0: yesterday's failure counts" "$(cli project-hygiene --failing-days 0 --json | jq -r '.counts.failing')" "2"
cli project-hygiene --days abc >/dev/null 2>&1; expect "bad --days: usage error" "$?" "2"
cli project-hygiene --min-score x >/dev/null 2>&1; expect "bad --min-score: usage error" "$?" "2"
printf 'not json\n' >> "$DEPLOYS_JOURNAL"
expect "an unreadable line is skipped" "$(cli project-hygiene --json | jq -r '.total')" "5"

has "listed in more" "$(cli more)" "project-hygiene"
exit "$fails"
