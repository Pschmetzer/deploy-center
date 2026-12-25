#!/bin/bash
# deploys site-regress, all-clear and the billing currency of deploys costs: made-up answers, no network.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export DEPLOYS_LIB=1; . ./deploys; set +e
l() { jq -nc --argjson b "$1" '{sites:[{project:"vercel:shop", reached:true, broken:($b | map({url:., status:"404"}))}, {project:"vercel:off", reached:false, broken:[]}]}'; }
h() { jq -nc --argjson m "$1" '{sites:[{platform:"vercel", name:"shop", state:"ok", missing:$m}, {platform:"vercel", name:"off", state:"down", missing:[]}]}'; }
R() { site_regress_from "$(l "$1")" "$(h "$2")" "$3" "$4"; }
s='["https://a.example/old"]'
r="$(R "$s" '["csp"]' '{}' 0)"; expect "first run: remembered, nothing worse" "$(jq -c '[.worse, .state]' <<<"$r")" '[0,{"vercel:shop":{"broken":["https://a.example/old"],"missing":["csp"]}}]'
st="$(jq -c .state <<<"$r")"
r="$(R '["https://a.example/old","https://a.example/new"]' '["csp","hsts"]' "$st" 0)"
expect "only what is new counts" "$(jq -c '[.worse, .sites[1].broken, .sites[1].lostHeaders]' <<<"$r")" '[1,["https://a.example/new"],["hsts"]]'
expect "a worse site keeps its old state" "$(jq -c .state <<<"$r")" "$st"
expect "--accept takes the new one" "$(R '["https://a.example/new"]' '["csp","hsts"]' "$st" 1 | jq -c '.state["vercel:shop"].missing')" '["csp","hsts"]'
r="$(R '[]' '[]' "$st" 0)"; expect "repaired" "$(jq -c '[.worse, .sites[1].repaired, .state["vercel:shop"]]' <<<"$r")" '[0,1,{"broken":[],"missing":[]}]'
expect "a site that did not answer is not compared" "$(jq -c '.sites[0] | [.project, .down]' <<<"$r")" '["vercel:off",true]'
printf '#!/bin/bash\ncase "$*" in *link-check*) cat "%s/l" ;; *headers-check*) cat "%s/h" ;; *triggers*) cat "%s/t" ;; esac\n' "$tmp" "$tmp" "$tmp" > "$tmp/self"; chmod +x "$tmp/self"
SELF="$tmp/self"; json=0; l '[]' > "$tmp/l"; h '[]' > "$tmp/h"
( x_site_regress_main ) >/dev/null; expect "command: the first run is fine" "$?" 0
l '["https://a.example/x"]' > "$tmp/l"; out="$( ( x_site_regress_main ) )"; expect "command: exit 1 when worse" "$?" 1; has "command: named" "$out" "broken now: https://a.example/x"
( x_site_regress_main --accept ) >/dev/null; ( x_site_regress_main ) >/dev/null; expect "command: accepted" "$?" 0

# all-clear
a="$(all_clear_from '[]' '{}' 2026-12-10)"
expect "all-clear: one day looked at is not a week" "$(jq -r .text <<<"$a")" "No auto-deploy build found on the 1 day(s) looked at this week"
week="$(jq -nc '{days:([range(3; 11)] | map({key:"2026-12-\(. | tostring | if length < 2 then "0" + . else . end)", value:{builds:0}}) | from_entries), told:"2026-12-05"}')"
a="$(all_clear_from '[]' "$week" 2026-12-10)"; expect "all-clear: a whole week, told five days ago" "$(jq -c '[.clear, .text, .tell]' <<<"$a")" '[true,"No auto-deploy build found this week",false]'
expect "all-clear: told a week ago, told again" "$(all_clear_from '[]' "$(jq -c '.told = "2026-12-03"' <<<"$week")" 2026-12-10 | jq .tell)" true
b='[{"kind":"vercel-build","where":"shop","detail":"git push"}]'
expect "all-clear: a build is said at once" "$(all_clear_from "$b" "$week" 2026-12-10 | jq -c '[.clear, .builds, .tell]')" '[false,1,true]'
expect "all-clear: what could not be checked is no all-clear to send" "$(all_clear_from '[{"kind":"unchecked","where":"x","detail":"y"}]' '{}' 2026-12-10 | jq -c '[.tell, (.text | test("1 could not be checked"))]')" '[false,true]'
echo '[]' > "$tmp/t"; desktop_notify() { echo "$1" >> "$tmp/told"; }
( x_all_clear_main --notify ) >/dev/null; ( x_all_clear_main --notify ) >/dev/null; expect "all-clear: one notice a week" "$(wc -l < "$tmp/told" | tr -d ' ')" 1
echo "$b" > "$tmp/t"; ( x_all_clear_main ) >/dev/null; expect "all-clear: exit 1 with a build" "$?" 1

# the currency Vercel bills in
bc='{"complete":true,"builds":[]}'
c() { jq -sc --argjson bc "$bc" --arg from 2026-12-01 --arg off "" --argjson want 1 "$COSTS_JQ" <<<"$1"; }
expect "costs: the currency of the charges" "$(c '{"day":"2026-12-01","currency":"EUR","total":1,"build":1,"services":[],"projects":[],"items":[]}' | jq -r .currency)" EUR
expect "costs: dollars without one" "$(c '{"day":"2026-12-01","total":1,"build":1,"services":[],"projects":[],"items":[]}' | jq -r .currency)" USD
[ "$fails" = 0 ]
