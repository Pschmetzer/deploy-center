#!/bin/bash
# deploys render-expiry, render-failures, render-maintenance: a fake curl serves made-up answers; no network, no key of anyone.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: no [$3] in [$2]"; fails=$((fails+1)) ;; esac; }
hasnt() { case "$2" in *"$3"*) echo "FAIL $1: [$3] in [$2]"; fails=$((fails+1)) ;; *) echo "ok   $1" ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 FX="$tmp/fx" CALLS="$tmp/calls"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$FX" "$tmp/bin"; : > "$CALLS"
# The URL is the last argument. The answer is $FX/<name>: the path with "/" as "-", plus "@<cursor>" for a later page.
cat > "$tmp/bin/curl" <<'EOS'
#!/bin/bash
cat >/dev/null; url="${!#}"; echo "$url" >> "$CALLS"
p="${url#https://api.render.com/v1/}"; [ "$p" != "$url" ] || { printf '\n599'; exit 0; }
n="${p%%\?*}"; n="${n//\//-}"; case "$p" in *cursor=*) c="${p##*cursor=}"; n="$n@${c%%&*}" ;; esac
[ -f "$FX/$n" ] || { printf '{"message":"nope"}\n404'; exit 0; }
cat "$FX/$n"; printf '\n200'
EOS
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" RENDER_API_KEY=rnd_test_key
export RENDER_NOW=1793872800   # 2026-11-05T10:00:00Z
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
run() { local rc=0 o f="$1"; shift; o="$(lib "$f" "$@" 2>&1)" || rc=$?; printf '%s\n' "$o"; echo "rc=$rc"; }
# full <key> <n>: a page of <n> rows, the last with cursor c1
full() { jq -nc --arg k "$1" --argjson n "$2" --argjson r "$3" '[range($n) | {cursor:(if . == $n - 1 then "c1" else "c\(.)x" end), ($k): $r}]'; }

# --- render-expiry ---
echo '[]' > "$FX/postgres"
r="$(run x_render_expiry_main)"
expect "expiry: an empty list is an answer" "$r" $'No free Render Postgres database found.\nrc=0'
: > "$FX/postgres"
r="$(run x_render_expiry_main)"
has "expiry: an empty body is unreadable" "$r" "rc=2"
hasnt "expiry: an empty body is never nothing found" "$r" "No free"
echo '<html>oops</html>' > "$FX/postgres"
r="$(run x_render_expiry_main)"
has "expiry: a page of HTML is unreadable" "$r" "rc=2"
hasnt "expiry: HTML is never nothing found" "$r" "No free"
rm "$FX/postgres"
r="$(run x_render_expiry_main)"
has "expiry: an HTTP error is unreadable" "$r" "rc=2"
cat > "$FX/postgres" <<'EOS'
[{"cursor":"a","postgres":{"id":"dpg-soon","name":"demo-db","plan":"free","expiresAt":"2026-11-07T10:00:00.5Z"}},
 {"cursor":"b","postgres":{"id":"dpg-gone","name":"old-db","plan":"free","expiresAt":"2026-11-01T10:00:00+00:00"}},
 {"cursor":"c","postgres":{"id":"dpg-blank","name":"blank-db","plan":"free"}},
 {"cursor":"d","postgres":{"id":"dpg-paid","name":"paid-db","plan":"basic_1gb"}}]
EOS
r="$(run x_render_expiry_main)"
has "expiry: time left" "$r" "demo-db (dpg-soon): free, expires in 2 day(s) (2026-11-07 10:00 UTC)"
has "expiry: expired, with the grace period" "$r" "EXPIRED 2026-11-01 10:00 UTC. Render deletes it after 2026-11-15 10:00 UTC"
has "expiry: a missing expiresAt is unknown" "$r" "blank-db (dpg-blank): expiry unknown"
hasnt "expiry: a paid database is not listed" "$r" "paid-db"
has "expiry: exit 1" "$r" "rc=1"
jq -nc '[{cursor:"a",postgres:{id:"dpg-far",plan:"free",expiresAt:"2026-12-01T10:00:00Z"}}]' > "$FX/postgres"
r="$(run x_render_expiry_main --json)"
expect "expiry: far off ends well" "$(sed -n 1p <<<"$r" | jq -c '.[0] | [.state,.hoursLeft]') $(sed -n 2p <<<"$r")" '["expires",624] rc=0'
has "expiry: --days widens the warning" "$(run x_render_expiry_main --days 30)" "rc=1"
full postgres 100 '{"id":"dpg-p","plan":"starter"}' > "$FX/postgres"
echo '[{"cursor":"z","postgres":{"id":"dpg-two","plan":"free","expiresAt":"2026-12-01T10:00:00Z"}}]' > "$FX/postgres@c1"
has "expiry: the second page is read" "$(run x_render_expiry_main)" "dpg-two"
full postgres 100 '{"id":"dpg-p","plan":"starter"}' > "$FX/postgres@c1"
r="$(run x_render_expiry_main)"
has "expiry: a repeating page is unreadable, not a shorter list" "$r" "rc=2"
rm "$FX/postgres@c1"
r="$(run x_render_expiry_main)"
has "expiry: a failing second page is unreadable" "$r" "rc=2"

# --- render-failures ---
: > "$CALLS"
cat > "$FX/services" <<'EOS'
[{"cursor":"a","service":{"id":"srv-1","name":"demo-api","suspended":"not_suspended","suspenders":[]}},
 {"cursor":"b","service":{"id":"srv-2","name":"demo-off","suspended":"suspended","suspenders":["billing"]}},
 {"cursor":"c","service":{"id":"srv-3","name":"demo-quiet","suspended":"not_suspended"}}]
EOS
cat > "$FX/services-srv-1-events" <<'EOS'
[{"cursor":"e1","event":{"type":"server_failed","timestamp":"2026-11-04T08:00:00Z","details":{"reason":{"oomKilled":{"memoryLimit":"512Mi"}}}}},
 {"cursor":"e2","event":{"type":"server_failed","timestamp":"2026-11-03T08:00:00Z","details":{}}},
 {"cursor":"e3","event":{"type":"pipeline_minutes_exhausted","timestamp":"2026-11-02T08:00:00Z","details":{}}},
 {"cursor":"e4","event":{"type":"build_started","timestamp":"2026-11-02T07:00:00Z","details":{}}}]
EOS
echo '[]' > "$FX/services-srv-2-events"; echo '[]' > "$FX/services-srv-3-events"
r="$(run x_render_failures_main)"
has "failures: time and reason" "$r" "2026-11-04 08:00 UTC  server failed: out of memory (limit 512Mi)"
has "failures: a missing reason is said" "$r" "server failed: reason not given by Render"
has "failures: build minutes" "$r" "build minutes used up"
has "failures: a suspension, with what Render names" "$r" "SUSPENDED: billing (Render does not say"
hasnt "failures: a quiet service is not listed" "$r" "demo-quiet"
has "failures: exit 1" "$r" "rc=1"
has "failures: events are asked with a start" "$(cat "$CALLS")" "events?limit=100&startTime="
echo '[{"cursor":"a","service":{"id":"srv-3","name":"demo-quiet","suspended":"not_suspended"}}]' > "$FX/services"
r="$(run x_render_failures_main --days 3)"
expect "failures: nothing found" "$r" $'No crash, suspension or used-up build minutes in the events of the last 3 day(s) (1 service(s) read).\nrc=0'
: > "$FX/services-srv-3-events"
r="$(run x_render_failures_main)"
has "failures: unreadable events are said" "$r" "its events could not be read"
hasnt "failures: unreadable is never nothing found" "$r" "No crash"
has "failures: unreadable exits 2" "$r" "rc=2"
full event 100 '{"type":"build_started"}' > "$FX/services-srv-3-events"
echo '[{"cursor":"z","event":{"type":"server_failed","timestamp":"2026-11-04T08:00:00Z","details":{"reason":{"nonZeroExit":3}}}}]' > "$FX/services-srv-3-events@c1"
has "failures: the second page is read" "$(run x_render_failures_main)" "exit status 3"
echo '[{"cursor":"a","service":{"id":"srv-4","name":"demo-odd","suspended":"suspended","suspenders":["unknown"]}}]' > "$FX/services"
echo '[]' > "$FX/services-srv-4-events"
has "failures: an unknown suspender is a cause not known" "$(run x_render_failures_main)" "SUSPENDED: cause not known"
echo '[{"cursor":"a","service":{"id":"srv-4","name":"demo-odd"}}]' > "$FX/services"
has "failures: a missing suspended field is not known" "$(run x_render_failures_main)" "whether it is suspended is not known"
echo 'garbage' > "$FX/services"
r="$(run x_render_failures_main)"
has "failures: an unreadable service list exits 2" "$r" "rc=2"
hasnt "failures: an unreadable service list is never nothing found" "$r" "No crash"
echo '[]' > "$FX/services"
has "failures: no service, nothing found" "$(run x_render_failures_main)" "(0 service(s) read)"
has "failures: a name that is not there" "$(run x_render_failures_main nope)" "no Render service named nope"

# --- render-maintenance ---
: > "$CALLS"
echo '[]' > "$FX/maintenance"
r="$(run x_render_maintenance_main)"
expect "maintenance: none" "$r" $'No maintenance planned or running at Render.\nrc=0'
: > "$FX/maintenance"
r="$(run x_render_maintenance_main)"
has "maintenance: an empty body is unreadable" "$r" "rc=2"
hasnt "maintenance: unreadable is never nothing planned" "$r" "No maintenance"
echo '{"message":"x"}' > "$FX/maintenance"
has "maintenance: not a list is unreadable" "$(run x_render_maintenance_main)" "rc=2"
cat > "$FX/maintenance" <<'EOS'
[{"id":"mrn-1","resourceId":"srv-1","type":"os_upgrade","state":"scheduled","scheduledAt":"2026-11-09T01:00:00Z","pendingMaintenanceBy":"2026-11-12T01:00:00Z"},
 {"id":"mrn-2","resourceId":"dpg-9"},
 {"id":"mrn-3","resourceId":"srv-done","state":"succeeded"}]
EOS
echo '[{"cursor":"a","service":{"id":"srv-1","name":"demo-api"}}]' > "$FX/services"
echo '[]' > "$FX/postgres"
r="$(run x_render_maintenance_main)"
has "maintenance: named, with its time" "$r" "demo-api: os_upgrade, scheduled, planned for 2026-11-09 01:00 UTC, due by 2026-11-12 01:00 UTC"
has "maintenance: missing fields are said" "$r" "dpg-9: maintenance, state not given, time not given"
hasnt "maintenance: finished runs are left out" "$r" "srv-done"
has "maintenance: exit 1" "$r" "rc=1"

# --- morning: two lists, no events ---
: > "$CALLS"
echo '[{"cursor":"a","postgres":{"id":"dpg-soon","name":"demo-db","plan":"free","expiresAt":"2026-11-07T10:00:00Z"}}]' > "$FX/postgres"
<<<<<<< HEAD
morning() { ( DEPLOYS_LIB=1 . ./deploys; provider_on() { return 0; }; export SELF="$PWD/deploys"; morning_render "$1" <<<'{}' ); }
||||||| 3b9f12ead
morning() { ( DEPLOYS_LIB=1 . ./deploys; provider_on() { return 0; }; SELF="$PWD/deploys"; morning_render "$1" <<<'{}' ); }
=======
morning() { ( DEPLOYS_LIB=1 . ./deploys; provider_on() { return 0; }; SELF="$PWD/deploys"; : "$SELF"; morning_render "$1" <<<'{}' ); }
>>>>>>> origin/main
r="$(morning 0)"
has "morning: the expiring database" "$r" "Render database demo-db: free, expires 2026-11-07"
has "morning: the planned maintenance" "$r" "Render maintenance: 2 planned or running"
expect "morning: no request per service" "$(grep -c '/services' "$CALLS")" 0
: > "$FX/postgres"; echo 'x' > "$FX/maintenance"
r="$(morning 0)"
has "morning: unreadable databases are said" "$r" "Render databases: could not be read"
has "morning: unreadable maintenance is said" "$r" "Render maintenance: could not be read"
expect "morning: offline asks nothing" "$(morning 1)" '{"render":[]}'

expect "no call left the stand-in's host" "$(grep -vc '^https://api.render.com/v1/' "$CALLS")" 0
[ "$fails" = 0 ] && echo "all render health tests passed" || { echo "$fails failed"; exit 1; }
