#!/bin/bash
# deploys journal-ask, way-back and release-name's titles: rules on a made-up journal.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export TZ=UTC DEPLOYS_TESTING=1
now="$(jq -n '"2026-12-10T12:00:00Z" | fromdateiso8601')"   # a Thursday
{
  jq -nc '{at:"2026-12-10T08:00:00Z", platform:"Vercel", name:"shop-web", result:"live", seconds:60, detail:"", prs:[{n:7, title:"feat(search): new search (#7)"},{n:8, title:"chore: bump"},{n:9, title:"fix: faster checkout"}]}'
  jq -nc '{at:"2026-12-09T08:00:00Z", platform:"Vercel", name:"shop-api", result:"failed", seconds:60, detail:"types"}'
  jq -nc '{at:"2026-12-02T08:00:00Z", platform:"Render", name:"shop-api", result:"live", seconds:60, detail:""}'
  jq -nc '{at:"2026-12-03T08:00:00Z", platform:"Vercel", name:"docs", result:"live", seconds:60, detail:""}'
  jq -nc '{at:"2026-11-20T08:00:00Z", platform:"Vercel", name:"shop", result:"rollback", seconds:null, detail:""}'
} > "$DEPLOYS_JOURNAL"
echo '{"centers":{"shop-*":"Kunde A"}}' > "$DEPLOYS_CONFIG/cost-centers.json"
Q() { DEPLOYS_NOW="$now" cli journal-ask "$1" --json | jq -c '[.understood.project // .understood.client, .understood.kind, .understood.mode, .understood.when, .count]'; }
expect "last week for a client (de)" "$(Q 'Was ging letzte Woche für Kunde A live?')" '["Kunde A","live","list","last week",1]'
expect "when did it last fail (de)" "$(Q 'Wann ist shop-api zuletzt gescheitert?')" '["shop-api","failed","last","any time",1]'
expect "how many this week (en)" "$(Q 'How many deploys went live this week?')" '[null,"live","count","this week",1]'
expect "the longer name wins over a shorter one in it" "$(Q 'rollback of shop last month')" '["shop","rollback","list","last month",1]'
expect "the last 10 days" "$(Q 'what went live in the last 10 days')" '[null,"live","list","the last 10 days",3]'
expect "one day" "$(Q 'was ging am 2026-12-03 live')" '[null,"live","list","on 2026-12-03",1]'
expect "yesterday" "$(Q 'what failed yesterday?')" '[null,"failed","list","yesterday",1]'
out="$(DEPLOYS_NOW="$now" cli journal-ask 'Was ging heute live?')"
has "says how it was understood" "$out" "Understood: what went live, every project, today"; has "with the pull requests" "$out" "#7 feat(search): new search"
has "nothing found is said" "$(DEPLOYS_NOW="$now" cli journal-ask 'did docs fail today')" "Nothing in the journal for that."
cli journal-ask >/dev/null 2>&1; expect "no question" "$?" 2

has "release-name: a title from the pull requests" "$(DEPLOYS_NOW="$now" cli release-name)" ": New search and faster checkout (+1)"

export DEPLOYS_LIB=1; . ./deploys; set +e
v() { jq -nc --argjson m "$1" --argjson c "$2" '{a:{sha:"aaaaaaa1"}, b:{sha:"bbbbbbb1"}, commits:$c, files:["a.ts"], migrations:$m, lockfiles:[]}'; }
w() { way_back_from shop "$1" "$2" "$3" | jq -c '[.suggestion, .command]'; }
expect "way-back: no migration" "$(w '{"result":"live"}' "$(v '[]' '[{}]')" 1)" '["rollback","deploys rollback shop --dry-run"]'
expect "way-back: a migration" "$(w '{"result":"live"}' "$(v '["db/migrate/1.sql"]' '[{}]')" 1)" '["fix","deploys deploy shop"]'
expect "way-back: a failed build" "$(w '{"result":"failed"}' "$(v '[]' '[{}]')" 1)" '["fix","deploys error-kind shop"]'
expect "way-back: files not read" "$(w '{"result":"live"}' "$(v '[]' null)" 1)" '["check","deploys deploy-diff shop"]'
expect "way-back: nothing before it" "$(w '{"result":"live"}' null null)" '["fix","deploys deploy shop"]'
has "way-back: live for long is a reason to look" "$(way_back_from shop '{"result":"live"}' "$(v '[]' '[{},{}]')" 50)" "live for 50 h"
unset DEPLOYS_LIB
has "way-back: from the journal" "$(cli way-back shop-api --offline)" "the newest build failed"
cli way-back nobody --offline >/dev/null 2>&1; expect "way-back: an unknown project" "$?" 1
[ "$fails" = 0 ]
