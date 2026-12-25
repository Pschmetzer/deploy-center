#!/bin/bash
# deploys render-usage: a fake curl serves made-up answers; no network, no key of anyone.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: no [$3] in [$2]"; fails=$((fails+1)) ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 FX="$tmp/fx" CALLS="$tmp/calls"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$FX" "$tmp/bin"; : > "$CALLS"
# The URL is the last argument. The answer is $FX/<name>: the path with "/" as "-", plus "@<resource>" for the metrics.
cat > "$tmp/bin/curl" <<'EOS'
#!/bin/bash
cat >/dev/null; url="${!#}"; echo "$url" >> "$CALLS"
p="${url#https://api.render.com/v1/}"; [ "$p" != "$url" ] || { printf '\n599'; exit 0; }
n="${p%%\?*}"; n="${n//\//-}"; case "$p" in *resource=*) r="${p##*resource=}"; n="$n@${r%%&*}" ;; esac
[ -f "$FX/$n" ] || { printf '{"message":"nope"}\n400'; exit 0; }
cat "$FX/$n"; printf '\n200'
EOS
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" RENDER_API_KEY=rnd_test_key
export DEPLOYS_NOW=1793872800   # 2026-11-05T10:00:00Z
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
run() { local rc=0 o; o="$(lib x_render_usage_main "$@" 2>&1)" || rc=$?; printf '%s\n' "$o"; echo "rc=$rc"; }

cat > "$FX/services" <<'EOS'
[{"cursor":"a","service":{"id":"srv-web","name":"demo-web","type":"web_service","serviceDetails":{"plan":"starter"}}},
 {"cursor":"b","service":{"id":"srv-api","name":"demo-api","type":"web_service","serviceDetails":{}}}]
EOS
# Two deploys in the period (3 min and 90 s), one still running, one before the period.
cat > "$FX/services-srv-web-deploys" <<'EOS'
[{"cursor":"1","deploy":{"id":"dep-1","createdAt":"2026-11-04T10:00:00.25Z","finishedAt":"2026-11-04T10:03:00Z"}},
 {"cursor":"2","deploy":{"id":"dep-2","createdAt":"2026-11-03T10:00:00Z","startedAt":"2026-11-03T10:01:00Z","finishedAt":"2026-11-03T10:02:30Z"}},
 {"cursor":"3","deploy":{"id":"dep-3","createdAt":"2026-11-05T09:59:00Z"}},
 {"cursor":"4","deploy":{"id":"dep-0","createdAt":"2026-01-01T10:00:00Z","finishedAt":"2026-01-01T11:00:00Z"}}]
EOS
echo '[]' > "$FX/services-srv-api-deploys"
echo '[{"labels":[],"unit":"MB","values":[{"timestamp":"2026-11-04T00:00:00Z","value":1000},{"timestamp":"2026-11-05T00:00:00Z","value":500}]}]' > "$FX/metrics-bandwidth@srv-web"
echo '[]' > "$FX/metrics-bandwidth@srv-api"

r="$(run --json)"; j="$(sed -n 1p <<<"$r")"
expect "usage: per service" "$(jq -c '[.services[] | [.service,.plan,.deploys,.minutes,.bandwidthGB]]' <<<"$j")" '[["demo-api",null,0,0,0],["demo-web","starter",2,4.5,1.5]]'
expect "usage: totals, unpriced" "$(jq -c '[.minutes,.bandwidthGB,.usd]' <<<"$j")" '[4.5,1.5,null]'
expect "usage: ends well" "$(sed -n 2p <<<"$r")" 'rc=0'
has "usage: the period is asked for" "$(cat "$CALLS")" "createdAfter=2026-10-06T10:00:00Z"
has "usage: the metrics window" "$(cat "$CALLS")" "resource=srv-web&startTime=2026-10-06T10:00:00Z&endTime=2026-11-05T10:00:00Z"

echo '{"renderUsdPerMinute":0.01}' > "$DEPLOYS_CONFIG/prices.json"
r="$(run demo-web)"
has "usage: priced" "$r" "demo-web  plan starter  4.5 min · \$0.05  1.5 GB sent"

echo '[{"unit":"furlongs","values":[{"value":3}]}]' > "$FX/metrics-bandwidth@srv-web"
r="$(run demo-web)"
has "usage: an unknown unit is not 0" "$r" "bandwidth unit not known: furlongs"
rm "$FX/metrics-bandwidth@srv-web"
r="$(run demo-web)"
has "usage: a refused metrics call is not known" "$r" "bandwidth not read"
has "usage: and exit 2" "$r" "rc=2"
r="$(run nobody)"
has "usage: an unknown service is a usage error" "$r" "no Render service named nobody"
r="$(run --days 0)"
has "usage: --days 0 is refused" "$r" "--days takes a number"
exit "$fails"
