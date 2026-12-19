#!/bin/bash
# deploys phone-feed (lib/x-phone-feed.sh): the feed for the iPhone app from a made-up journal, window, rota and cache.
# No network: --refresh is not run here. The schema and the Swift model: scripts/check-phone-feed.py (run at the end).
. "$(dirname "$0")/lib.sh"
export TZ=UTC
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; h=3600; d=86400
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"vercel","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "$3"; }
j="$(
  ln $((now - h)) web live; ln $((now - 2*h)) api failed; ln $((now - 3*h)) docs live
  ln $((now - d)) web live; ln $((now - 6*d)) web failed; ln $((now - 8*d)) old live   # yesterday, six days ago, outside the week
  ln $((now + h)) future live; echo "not json"
)"
today="$(jq -rn --argjson n "$now" '$n | strflocaltime("%Y-%m-%d")')"
f="$(phone_feed_from "$now" '{"configured":false}' '{}' null '{}' false false <<<"$j")"
expect "version and minReader" "$(jq -c '[.version, .minReader]' <<<"$f")" "[1,1]"
expect "today: live and failed, the future left out" "$(jq -c '.deploys | [.day == "'"$today"'", .live, .failed]' <<<"$f")" "[true,2,1]"
expect "the week: seven days, oldest first, today last" "$(jq -c '[.deploys.week[] | .live + .failed]' <<<"$f")" "[1,0,0,0,0,1,3]"
expect "nothing set: freeze, on call, Claude, cost, TLS are unknown (null), never 0" \
  "$(jq -c '[.freeze, .oncall, .claude, .cost, .tls]' <<<"$f")" "[null,null,null,null,null]"
expect "an empty journal: zeros for the days, not null" "$(phone_feed_from "$now" '{}' '{}' null '{}' false false </dev/null | jq -c '[.deploys.live, (.deploys.week | length)]')" "[0,7]"

w="{\"configured\":true,\"denied\":true,\"reason\":\"release week\",\"rule\":{\"from\":\"09:00\",\"to\":\"18:00\"},\"rules\":2,\"untilAt\":$((now + 2*h))}"
f="$(phone_feed_from "$now" "$w" '{"now":"A. Person","next":"B. Person","nextFrom":"2030-01-01"}' '{"live":3,"stuck":1,"asking":0,"waiting":2,"pending":1}' '{}' true false </dev/null)"
expect "freeze: active, reason, until (a point in time), rules" "$(jq -c '.freeze' <<<"$f")" "{\"active\":true,\"reason\":\"release week\",\"until\":\"$(at $((now + 2*h)))\",\"rules\":2}"
expect "freeze: closed without a known end says null, not a time" "$(phone_feed_from "$now" '{"configured":true,"denied":true,"rule":{"to":"18:00"}}' '{}' null '{}' false false </dev/null | jq -c '.freeze.until')" "null"
expect "until: the next opening, its distance from the window's own clock" \
  "$(phone_feed_until 1000000050 "fri 16:00 2026-12-18" '{"at":"fri 20:00 2026-12-18","closes":false}')" "$((1000000020 + 4*h))"
expect "until: a next change that closes is no end" "$(phone_feed_until "$now" "fri 16:00 2026-12-18" '{"at":"fri 20:00 2026-12-18","closes":true}')" ""
expect "until: no next change" "$(phone_feed_until "$now" "fri 16:00 2026-12-18" null)" ""
dst="$(TZ=EST5EDT,M3.2.0/2,M11.1.0/2 phone_feed_from 1773030600 '{}' '{}' null '{}' false false </dev/null | jq -c '[.deploys.week[].day]')"
expect "the week: calendar days across a change of summer time" "$dst" '["2026-03-03","2026-03-04","2026-03-05","2026-03-06","2026-03-07","2026-03-08","2026-03-09"]'
expect "freeze: open says no reason and no end" "$(phone_feed_from "$now" '{"configured":true,"denied":false,"rules":1}' '{}' null '{}' false false </dev/null | jq -c '.freeze')" '{"active":false,"reason":null,"until":null,"rules":1}'
expect "on call: now and next" "$(jq -c '.oncall' <<<"$f")" '{"now":"A. Person","next":"B. Person","nextFrom":"2030-01-01"}'
expect "Claude: the four counts, nothing else" "$(jq -c '.claude' <<<"$f")" '{"live":3,"stuck":1,"asking":0,"waiting":2}'
expect "observer mode" "$(jq -c '.readonly' <<<"$f")" "true"

cache="{\"costAt\":$((now - h)),\"cost\":{\"since\":\"2030-01-01\",\"days\":12.5,\"total\":{\"usd\":41.5,\"skipped\":83,\"usdComplete\":true}},
  \"tlsAt\":$((now - h)),\"tls\":{\"warnDays\":30,\"problems\":1,\"domains\":[
    {\"name\":\"shop\",\"host\":\"shop.example.com\",\"kind\":\"custom\",\"daysLeft\":44},
    {\"name\":\"api\",\"host\":\"api.example.com\",\"kind\":\"custom\",\"daysLeft\":6},
    {\"name\":\"api\",\"host\":\"api.vercel.app\",\"kind\":\"platform\",\"daysLeft\":2},
    {\"name\":\"docs\",\"host\":\"docs.example.com\",\"kind\":\"custom\",\"daysLeft\":null},
    {\"name\":\"blog\",\"host\":\"blog.example.com\",\"kind\":\"custom\",\"daysLeft\":20},
    {\"name\":\"wiki\",\"host\":\"wiki.example.com\",\"kind\":\"custom\",\"daysLeft\":90}]}}"
f="$(phone_feed_from "$now" '{}' '{}' null "$cache" false false </dev/null)"
expect "cost from the cache" "$(jq -c '.cost | [.savedUsd, .skipped, .since, .complete]' <<<"$f")" '[41.5,83,"2030-01-01",true]'
expect "TLS: custom domains only, known ones, soonest first, three at most" "$(jq -c '[.tls.soonest[] | "\(.host)=\(.daysLeft)"]' <<<"$f")" '["api.example.com=6","blog.example.com=20","shop.example.com=44"]'
expect "TLS: the problems as deploys domains counted them" "$(jq -c '.tls.problems' <<<"$f")" "1"
nil="$(jq -c '.cost.total = {usd: 0, skipped: 4, usdComplete: false}' <<<"$cache")"
expect "cost: 0 of an incomplete total is unknown, complete stays false" "$(phone_feed_from "$now" '{}' '{}' null "$nil" false false </dev/null | jq -c '.cost | [.savedUsd, .complete]')" '[null,false]'
part="$(jq -c '.cost.total = {usd: 12, skipped: 4, usdComplete: false}' <<<"$cache")"
expect "cost: a partial sum stays, marked incomplete" "$(phone_feed_from "$now" '{}' '{}' null "$part" false false </dev/null | jq -c '.cost | [.savedUsd, .complete]')" '[12,false]'
old="$(jq -c --argjson t $((now - 3*d)) '.costAt = $t | .tlsAt = $t' <<<"$cache")"
expect "a cache older than two days is unknown" "$(phone_feed_from "$now" '{}' '{}' null "$old" false false </dev/null | jq -c '[.cost, .tls]')" "[null,null]"

f="$(phone_feed_from "$now" "$w" '{"now":"A. Person","next":"B. Person","nextFrom":"2030-01-01"}' null "$cache" false true </dev/null)"
expect "--mask: no person, no host, no project, no freeze reason" "$(grep -c 'Person\|example\|shop\|release' <<<"$f")" "0"
expect "--mask: the numbers stay" "$(jq -c '[.oncall.now, .tls.soonest[0].daysLeft, .tls.soonest[0].host, .freeze.active]' <<<"$f")" '["someone",6,"domain 1",true]'
expect "under 4 KB with everything filled" "$([ "$(printf '%s' "$f" | wc -c)" -lt 4096 ] && echo yes)" "yes"

# the command, on the real clock
echo "$j" > "$DEPLOYS_JOURNAL"
cli phone-feed --json > "$tmp/out" 2>&1; expect "cli: --json exits 0" "$?" "0"
expect "cli: one JSON object" "$(jq -c 'type' "$tmp/out")" '"object"'
has "cli: the text" "$(cli phone-feed)" "Deploys today:"
has "cli: unknown savings point to --refresh" "$(cli phone-feed)" "deploys phone-feed --refresh"
cli phone-feed --bogus >/dev/null 2>&1; expect "cli: an unknown option is a usage error" "$?" "2"
touch "$DEPLOYS_CONFIG/readonly"
expect "cli: observer mode" "$(cli phone-feed --json | jq -c .readonly)" "true"
echo '{"deny":[{"days":["fri"],"from":"15:00","to":"18:00","reason":"short"},{"days":["fri"],"from":"15:00","to":"20:00"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "cli: two rules hold, the later end counts" "$(DEPLOYS_NOW="fri 16:00 2026-12-18" cli phone-feed --json | jq -c "[.freeze.active, (((.freeze.until | fromdateiso8601) - (.at | fromdateiso8601)) | . > 14340 and . <= 14400)]")" "[true,true]"
rm -f "$DEPLOYS_CONFIG/window.json"

# --refresh with a stand-in for deploys: a partial certificate read keeps the older part; the newest cache is the base
mkdir -p "$tmp/pf"
cat > "$tmp/pf/deploys" <<'EOS'
#!/bin/bash
case "$1" in
  ledger) echo '{"since":"2030-01-01","days":3,"total":{"usd":5,"skipped":2,"usdComplete":true}}' ;;
  domains) echo "{\"warnDays\":30,\"problems\":0,\"complete\":$PF_COMPLETE,\"domains\":[]}"; exit 1 ;;
esac
EOS
chmod +x "$tmp/pf/deploys"
pcache="$DEPLOYS_CONFIG/phone-feed-cache.json"
echo '{"tlsAt":1,"tls":{"warnDays":30,"problems":1,"domains":[{"name":"api","host":"api.example.com","kind":"custom","daysLeft":6}]},"other":"kept"}' > "$pcache"
( SELF="$tmp/pf/deploys" PF_COMPLETE=false CONFIG_DIR="$DEPLOYS_CONFIG"; export PF_COMPLETE; phone_feed_refresh )
expect "refresh: a partial certificate read keeps the older part" "$(jq -c '[.tlsAt, (.tls.domains | length), .cost.total.usd, .other]' "$pcache")" '[1,1,5,"kept"]'
( SELF="$tmp/pf/deploys" PF_COMPLETE=true CONFIG_DIR="$DEPLOYS_CONFIG"; export PF_COMPLETE; phone_feed_refresh )
expect "refresh: a complete read replaces it, exit 1 for a certificate notwithstanding" "$(jq -c '[.tlsAt > 1, (.tls.domains | length)]' "$pcache")" '[true,0]'

python3 -I scripts/check-phone-feed.py >/dev/null 2>&1; expect "schema, Swift model and CLI agree" "$?" "0"
[ "$fails" = 0 ]
