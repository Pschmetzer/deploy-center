#!/bin/bash
# deploys readiness (lib/x-readiness.sh): five safeguards per project from a made-up journal and settings; no network.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NO_GITHUB=1
now="$(date +%s)"
jl() { jq -nc --argjson t "$((now - $1 * 86400))" --arg n "$2" --arg r "$3" '{at:($t | todate), platform:"Vercel", name:$n, result:$r}' >> "$DEPLOYS_JOURNAL"; }
has "empty" "$(cli readiness)" "No project in the journal"
jl 9 shop-web live; jl 2 shop-web live; jl 3 shop-api live; jl 1 shop-api failed; jl 1 shop-old live; jl 500 shop-gone live
printf '["shop-old"]' > "$DEPLOYS_CONFIG/ignored.json"
printf '{"vercel:shop-web":"/health"}' > "$DEPLOYS_CONFIG/health-paths.json"
printf '{"projects":{"shop-web":{"approvals":1},"shop-api":{"approvals":0}}}' > "$DEPLOYS_CONFIG/overrides.json"
j="$(cli readiness --json)"
expect "scores, the weakest first; ignored and old ones left out" "$(jq -c '[.projects[] | [.name, .score]]' <<<"$j")" '[["shop-api",0],["shop-web",60]]'
expect "what is missing first is the next step" "$(jq -c '[.projects[].next.id]' <<<"$j")" '["check","window"]'
printf '{"deny":[{"days":["fri"],"from":"15:00"}]}' > "$DEPLOYS_CONFIG/window.json"; printf '{"projects":{"shop-web":{"monthlyUsd":10}}}' > "$DEPLOYS_CONFIG/project-budgets.json"
expect "a window counts for all, a project's budget for that project" "$(cli readiness --json | jq -c '[.projects[] | [.name, .score, .next.id]]')" '[["shop-api",20,"check"],["shop-web",100,null]]'
has "printed" "$(cli readiness shop-web)" "all five"
printf '{"deny":[{"projects":["Shop-Web"],"days":["fri"],"from":"15:00"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "a window for one project counts for that one only" "$(cli readiness --json | jq -c '[.projects[] | [.name, .score]]')" '[["shop-api",0],["shop-web",100]]'
jl 6 shop-try forced; jl 5 shop-try forced; expect "forced lines are no way back: they do not say it went live" "$(cli readiness shop-try --json | jq -c '[.projects[].checks[] | select(.id == "way-back") | .ok]')" '[false]'
grep -v shop-try "$DEPLOYS_JOURNAL" > "$tmp/j" && mv "$tmp/j" "$DEPLOYS_JOURNAL"
cli readiness shop-web --min-score 80 >/dev/null; expect "--min-score met" "$?" 0
cli readiness --min-score 80 >/dev/null; expect "--min-score missed: exit 1" "$?" 1
cli readiness nosuch >/dev/null 2>&1; expect "an unknown project: exit 1" "$?" 1
cli readiness --min-score 101 >/dev/null 2>&1; expect "--min-score 101: exit 2" "$?" 2
[ "$fails" = 0 ]
