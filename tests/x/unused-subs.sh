#!/bin/bash
# deploys unused-subs (lib/x-unused-subs.sh): a stand-in subscriptions file and project list. No network.
. "$(dirname "$0")/lib.sh"
set +e
CONFIG_DIR="$DEPLOYS_CONFIG"
echo '{"Shop":{"amount":24,"per":"year"},"docs":{"amount":10,"per":"month"},"blog":{"amount":5,"per":"month"},"db":{"amount":7,"per":"month"},"old":{"amount":3,"per":"month"}}' > "$CONFIG_DIR/subscriptions.json"
# now: 2026-12-10 03:59 UTC
now="$(DEPLOYS_TESTING=1 DEPLOYS_NOW="mon 03:59 2026-12-10" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; team_now')"
export PROJ="[{\"name\":\"shop\",\"liveAt\":$((now - 40*86400))},{\"name\":\"docs\",\"liveAt\":$((now - 2*86400))},{\"name\":\"blog\",\"liveAt\":null,\"lastAt\":null},{\"name\":\"old\",\"liveAt\":null,\"lastAt\":$((now - 90*86400))}]"
PROJ="$(printf '%s' "$PROJ" | sed 's/\\//g')"
run() { DEPLOYS_TESTING=1 DEPLOYS_NOW="mon 03:59 2026-12-10" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  all_json() { echo "$PROJ"; }
  json="$1"; shift; x_unused_subs_main "$@"' _ "$@"; }
j="$(run 1)"; rc=$?
expect "idle ones, dearest first" "$(jq -c '[.unused[] | [.name, .monthly, .days]]' <<<"$j")" '[["blog",5,null],["old",3,90],["Shop",2,40]]'
expect "docs shipped recently, db has no project" "$(jq -c '.unmatched' <<<"$j")" '["db"]'
expect "total, a year divided by 12" "$(jq .monthly <<<"$j")" "10"
expect "exit 0 (it only reports)" "$rc" "0"
expect "--days 60 keeps old and blog" "$(run 1 --days 60 | jq -c '[.unused[].name]')" '["blog","old"]'
has "text" "$(run 0)" "  old  3 a month, last deploy 90 days ago"
has "text total" "$(run 0)" "Total 10 a month"
has "text unmatched" "$(run 0)" "No project of that name: db"
run 1 --days 0 >/dev/null 2>&1; expect "bad --days" "$?" "2"
rm "$CONFIG_DIR/subscriptions.json"
run 1 >/dev/null 2>&1; expect "no subscriptions" "$?" "1"
exit "$fails"
