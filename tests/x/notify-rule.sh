#!/bin/bash
# deploys notify-rule: per project all, failures or none until a day; notify check and watch.sh keep to it.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
away_from_midnight 40
T="$(date +%F)"
has "no rules" "$(cli notify-rule)" "every project sends every notice"
for bad in "set shop" "set shop loud" "set shop none --until soon" "set shop none --until 2020-01-01" "remove"; do
  read -ra w <<<"$bad"; cli notify-rule "${w[@]}" >/dev/null 2>&1; expect "refused: $bad" "$?" 2; done
cli notify-rule set 'shop*' none --until "$T" >/dev/null; cli notify-rule set shop-api failures >/dev/null
expect "list" "$(cli notify-rule --json | jq -c 'map([.project, .level, .now])')" '[["shop*","none",true],["shop-api","failures",true]]'
at() { date -u -d "@$(($(date +%s) - $1))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$(($(date +%s) - $1))" +%Y-%m-%dT%H:%M:%SZ; }
line() { jq -nc --arg a "$(at "$1")" --arg n "$2" --arg r "$3" '{at:$a, platform:"Vercel", name:$n, result:$r, seconds:60, detail:""}'; }
line 900 old live > "$DEPLOYS_JOURNAL"
W() { DEPLOYS_NOTIFY_URL="https://chat.example.com/x" DEPLOYS_NOTIFY_FORMAT=plain DEPLOYS_NOTIFY_BURST=20 bash integrations/notify/watch.sh --journal "$DEPLOYS_JOURNAL" --state "$tmp/st.json" "$@" 2>&1; }
W >/dev/null
{ line 30 shop-web failed; line 29 shop-api live; line 28 shop-api failed; line 27 docs live; } >> "$DEPLOYS_JOURNAL"
out="$(W --dry-run)"
expect "watch: none is silent, failures only failures, others all" "$(grep -oE '"text":"[a-z-]+ is [A-Za-z]+' <<<"$out" | cut -d'"' -f4 | paste -sd, -)" "shop-api is Failed,docs is Live"
mkdir "$tmp/fx"; echo '[]' > "$tmp/fx/accounts.json"; echo '{}' > "$tmp/fx/waiting.json"
chk() { DEPLOYS_NOTIFY_FIXTURE="$tmp/fx" cli notify check --dry-run --json | jq -c '[.toTell[].key | sub("@.*"; "")] | sort'; }
expect "notify check: a red build of a silent project is left out" "$(chk)" '["red:Vercel/shop-api"]'
jq '.rules["shop*"].until = "2020-01-01"' "$DEPLOYS_CONFIG/notify-rules.json" > "$tmp/r" && cp "$tmp/r" "$DEPLOYS_CONFIG/notify-rules.json"
expect "an ended rule does not count" "$(chk)" '["red:Vercel/shop-api","red:Vercel/shop-web"]'
cli notify-rule set shop-api all >/dev/null; expect "all removes the rule" "$(cli notify-rule --json | jq -c 'map(.project)')" '["shop*"]'
echo '[broken' > "$DEPLOYS_CONFIG/notify-rules.json"; cli notify-rule set docs none >/dev/null 2>&1; expect "a damaged file is left as it is" "$?:$(cat "$DEPLOYS_CONFIG/notify-rules.json")" "1:[broken"
has "watch: a damaged file is said, and all is posted" "$(W --dry-run)" "could not be read; its rules do not count"
[ "$fails" = 0 ]
