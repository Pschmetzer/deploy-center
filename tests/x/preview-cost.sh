#!/bin/bash
# deploys preview-cost (lib/x-preview-cost.sh): previews since the last production deploy, from a made-up journal.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000 DEPLOYS_TESTING=1   # 2026-09-21T14:13:20Z
unset DEPLOYS_VERCEL_USD_PER_MIN DEPLOYS_RENDER_USD_PER_MIN
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-09T10:00:00Z","platform":"Vercel","name":"shop","result":"preview","seconds":999}
{"at":"2026-09-10T10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":240}
{"at":"2026-09-11T10:00:00Z","platform":"Vercel","name":"shop","result":"preview","seconds":180}
{"at":"2026-09-12T10:00:00Z","platform":"Vercel","name":"shop","result":"preview","seconds":120}
{"at":"2026-09-12T11:00:00Z","platform":"Vercel","name":"shop","result":"preview","seconds":null}
{"at":"2026-09-13T10:00:00Z","platform":"Vercel","name":"shop","result":"failed","seconds":500}
{"at":"2026-09-13T10:00:00Z","platform":"Vercel","name":"blog","result":"preview","seconds":60}
{"at":"2026-09-10T10:00:00Z","platform":"Vercel","name":"done","result":"preview","seconds":60}
{"at":"2026-09-11T10:00:00Z","platform":"Vercel","name":"done","result":"live","seconds":60}
J
j="$(cli preview-cost --json)"
expect "only the previews after the last deploy" "$(jq -c '.projects | map([.name, .previews, .withoutTime, .minutes, .lastDeployAt])' <<<"$j")" '[["shop",3,1,5,"2026-09-10T10:00:00Z"],["blog",1,0,1,null]]'
expect "no price: no dollars" "$(jq -c '[.previews, .minutes, .usd]' <<<"$j")" "[4,6,null]"
cli price set vercel 0.01 >/dev/null 2>&1
expect "priced" "$(cli preview-cost --json | jq -c '[.usd, (.projects | map(.usd))]')" "[0.06,[0.05,0.01]]"
o="$(cli preview-cost)"
has "text: the sum" "$o" 'Previews since the last production deploy: 4, 6 min · $0.06'
has "text: no deploy known" "$o" "no deploy in the journal"
has "text: without a time" "$o" "Without a build time (not in the minutes): 1."
expect "--project" "$(cli preview-cost --project blog --json | jq -r .previews)" "1"
: > "$DEPLOYS_JOURNAL"; has "an empty journal" "$(cli preview-cost)" "No preview in the journal"
cli preview-cost --bad >/dev/null 2>&1; expect "unknown option: exit 2" "$?" "2"
exit "$fails"
