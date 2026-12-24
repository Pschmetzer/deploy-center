#!/bin/bash
# deploys fail-cost (lib/x-fail-cost.sh): minutes and cost of failed builds from a made-up journal.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21T14:13:20Z
unset DEPLOYS_VERCEL_USD_PER_MIN DEPLOYS_RENDER_USD_PER_MIN
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-10T10:05:00Z","platform":"Vercel","name":"shop","result":"live","seconds":240}
{"at":"2026-09-11T10:03:00Z","platform":"Vercel","name":"shop","result":"failed","seconds":180}
{"at":"2026-09-11T10:30:00Z","platform":"Vercel","name":"shop","result":"failed","seconds":60}
{"at":"2026-09-11T11:10:00Z","platform":"Render","name":"api","result":"live","seconds":600}
{"at":"2026-09-12T09:00:00Z","platform":"Render","name":"api","result":"failed","seconds":300}
{"at":"2026-09-12T09:30:00Z","platform":"Vercel","name":"blog","result":"failed"}
{"at":"2026-09-12T10:00:00Z","platform":"Vercel","name":"blog","result":"live","seconds":120}
{"at":"2026-09-12T11:00:00Z","platform":"cli","name":"disk","result":"live","detail":"Freed 3 GB"}
{"at":"2026-01-01T10:00:00Z","platform":"Vercel","name":"shop","result":"failed","seconds":999}
J
j="$(cli fail-cost --json)"
expect "totals" "$(jq -c '[.builds, .failed, .minutes, .usd, .share, .projects, .priced]' <<<"$j")" "[7,4,9,null,36,3,false]"
expect "most minutes first" "$(jq -c '.list | map([.project, .minutes, .failed, .builds])' <<<"$j")" '[["render/api",5,1,2],["vercel/shop",4,2,3],["vercel/blog",0,1,2]]'
cli price set vercel 0.01 >/dev/null 2>&1
expect "one platform priced: still minutes" "$(cli fail-cost --json | jq -c '.list | map(.project)')" '["render/api","vercel/shop","vercel/blog"]'
cli price set render 0.02 >/dev/null 2>&1
j="$(cli fail-cost --json)"
expect "priced" "$(jq -c '[.priced, .usd, (.list | map(.usd))]' <<<"$j")" "[true,0.14,[0.1,0.04,0]]"
expect "--project" "$(cli fail-cost --project shop --json | jq -c '[.failed, .minutes, .projects]')" "[2,4,1]"
expect "--top 1" "$(cli fail-cost --top 1 --json | jq -c '.list | length')" "1"
o="$(cli fail-cost)"
has "text: heading" "$o" "Failed builds, last 30 days: 4 of 7 builds, 9 min · \$0.14, 36% of all build minutes"
has "text: a project" "$o" "render/api  5 min · \$0.1  1 of 2 failed"
has "text: more" "$(cli fail-cost --top 1)" "… and 2 more (--top 0: all)"
has "nothing" "$(cli fail-cost --days 1)" "No failed build in the last day."
bash ./deploys fail-cost --days 0 >/dev/null 2>&1; expect "--days 0 is refused" "$?" "2"
bash ./deploys fail-cost --top x >/dev/null 2>&1; expect "--top x is refused" "$?" "2"
bash ./deploys fail-cost --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
has "more lists it" "$(cli more)" "fail-cost"
exit "$fails"
