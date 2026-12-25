#!/bin/bash
# deploys rhythm, currency, build-steps and invoice-check: the calculations on fixtures, no network.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export TZ=UTC
L() { ( export DEPLOYS_LIB=1; . ./deploys; set +e; load_savings; json=0; "$@" ); }

# rhythm: Tue 2026-12-01 08:00 and 20:00, Wed 09:00, Fri 10:00 (UTC); a build costs 2 dollars.
t() { jq -rn --arg d "$1" '$d | fromdateiso8601'; }
now="$(t 2026-12-05T00:00:00Z)"
facts="$(jq -nc --argjson now "$now" --argjson l "[$(t 2026-12-01T08:00:00Z),$(t 2026-12-01T20:00:00Z),$(t 2026-12-02T09:00:00Z),$(t 2026-12-04T10:00:00Z)]" '{now:$now, days:30, costs:null, rates:{vercelUsdPerMinute:1},
  projects:[{platform:"vercel", name:"shop", pushes:{list:($l | map({at:.}))}, builds:{minutes:[2]}}, {platform:"vercel", name:"docs", pushes:{error:"no GitHub repo and branch known"}}]}')"
r="$(L rhythm_from 18 <<<"$facts")"
expect "rhythm: builds and dollars per month" "$(jq -c '[.options[] | [.rhythm, .builds, .usd]]' <<<"$r")" '[["push",4,8],["daily",3,6],["every2",3,6],["twiceWeekly",2,4],["weekly",1,2]]'
expect "rhythm: how long a change waits" "$(jq -c '[.options[] | select(.rhythm == "push" or .rhythm == "daily" or .rhythm == "twiceWeekly") | [.waitHours, .longestHours]]' <<<"$r")" '[[0,0],[12.3,22],[54.3,80]]'
expect "rhythm: what could not be read is named" "$(jq -r '.unread[0].name' <<<"$r")" docs
has "rhythm: the table" "$(L rhythm_print "$r")" "Mon and Thu"
cli rhythm --days 0 >/dev/null 2>&1; expect "rhythm: a wrong number" "$?" 2

# currency
mkdir "$tmp/bin"; xml="<Cube time='2026-12-04'><Cube currency='USD' rate='1.25'/><Cube currency='CHF' rate='0.95'/></Cube>"
printf '#!/bin/bash\necho called >> "%s/curl"\n[ ! -e "%s/offline" ] || exit 7\ncat <<X\n%s\nX\n' "$tmp" "$tmp" "$xml" > "$tmp/bin/curl"; chmod +x "$tmp/bin/curl"
C() { PATH="$tmp/bin:$PATH" cli currency "$@"; }
has "currency: none set" "$(C)" "No currency is set"
expect "currency: set" "$(C set eur)" '$1 = 0.8 EUR (ECB, 2026-12-04)'
expect "currency: an amount" "$(C 12.50)" '$12.50 ≈ 10 EUR (ECB, 2026-12-04)'
expect "currency: the rate is kept for a day" "$(grep -c called "$tmp/curl")" 1
C set XXX >/dev/null 2>&1; expect "currency: one the ECB does not list changes nothing" "$?:$(jq -r .code "$DEPLOYS_CONFIG/currency.json")" "1:EUR"
jq -c '.fetched = 0' "$DEPLOYS_CONFIG/currency.json" > "$tmp/c" && cp "$tmp/c" "$DEPLOYS_CONFIG/currency.json"; touch "$tmp/offline"
has "currency: offline, the kept rate with its day" "$(C 1)" "2026-12-04"
C set CHF >/dev/null 2>&1; expect "currency: offline, no new one" "$?" 1
C set USD >/dev/null; expect "currency: back to dollars" "$([ -e "$DEPLOYS_CONFIG/currency.json" ] && echo there)" ""

# build-steps
cat > "$tmp/log" <<'X'
2026-12-04T10:00:00.000Z Running build in Washington, D.C.
2026-12-04T10:00:02.000Z Cloning github.com/acme/shop (Branch: main)
2026-12-04T10:00:05.500Z Running "install" command: `npm ci`...
2026-12-04T10:00:45.500Z added 900 packages
2026-12-04T10:00:50.500Z Running "npm run build"
2026-12-04T10:03:20.500Z Build Completed in /vercel/output [3m]
2026-12-04T10:03:21.500Z Deploying outputs...
2026-12-04T10:03:30.500Z Creating build cache...
2026-12-04T10:03:40.500Z Done
X
b="$(cli build-steps --file "$tmp/log" --json)"
expect "build-steps: each step" "$(jq -c '[.steps[] | [.step, .seconds]]' <<<"$b")" '[["prepare",2],["clone",3.5],["install",45],["build",150],["upload",10],["cache",10]]'
expect "build-steps: total and longest" "$(jq -c '[.total, .longest]' <<<"$b")" '[220.5,"build"]'
has "build-steps: marked" "$(cli build-steps --file - < "$tmp/log")" "<- longest"
echo "no time here" > "$tmp/plain"; cli build-steps --file "$tmp/plain" >/dev/null 2>&1; expect "build-steps: a log without times" "$?" 1
v="$( export DEPLOYS_LIB=1; . ./deploys; set +e; json=1; is_enabled() { true; }
  vercel_call() { case "$1" in /v6/*) echo '{"deployments":[{"uid":"dpl_9"}]}' ;; *) echo '[{"created":1000,"text":"Cloning x"},{"created":4000,"payload":{"text":"Installing dependencies..."}},{"created":9000,"text":"done"}]' ;; esac; }
  x_build_steps_main vercel:shop )"
expect "build-steps: Vercel's log" "$(jq -c '[.id, .longest, .total]' <<<"$v")" '["dpl_9","install",8]'

# invoice-check
printf '\xef\xbb\xbfDate,Project Name,Service,Amount\r\n2026-11-01,shop,Builds,"$1,010.50"\r\n2026-11-02,"docs, old",Builds,2.00\r\n2026-11-30,,Pro plan,20\r\n' > "$tmp/inv.csv"
i="$(L invoice_read "" < "$tmp/inv.csv")"
expect "invoice: read" "$(jq -c '[.month, .total, (.projects | map_values(. + 0)), .unassigned]' <<<"$i")" '["2026-11",1032.5,{"docs, old":2,"shop":1010.5},20]'
tags="$(printf 'BilledCost,ChargePeriodStart,Tags\n3.5,2026-11-01T00:00:00Z,"{""ProjectName"":""shop""}"\n1,2026-10-31T00:00:00Z,"{}"\n')"
expect "invoice: two months need --month" "$(L invoice_read "" <<<"$tags" | jq -c '[.month, .months]')" '[null,["2026-10","2026-11"]]'
expect "invoice: the project from the tags, that month only" "$(L invoice_read 2026-11 <<<"$tags" | jq -c .projects)" '{"shop":3.5}'
m='{"currency":"USD","projects":[{"name":"shop","build":900,"total":1000},{"name":"ghost","build":7,"total":7}],"unassigned":20}'
o="$(L invoice_compare "$i" "$m" 5)"
expect "invoice: marked are only real differences" "$(jq -c '[.projects[] | select(.marked) | [.project, .difference]]' <<<"$o")" '[["ghost",-7],["docs, old",2]]'
expect "invoice: they differ" "$(jq -c '[.differs, .total.marked]' <<<"$o")" '[true,false]'
rc="$( export DEPLOYS_LIB=1; . ./deploys; set +e; json=0; is_enabled() { true; }; costc_month_costs() { echo "$m"; }; x_invoice_check_main "$tmp/inv.csv" >/dev/null; echo "$?"; x_invoice_check_main "$tmp/inv.csv" --exit-zero >/dev/null; echo "$?" )"
expect "invoice: exit 1, or 0 when asked" "$(tr '\n' ' ' <<<"$rc")" "1 0 "
printf '%%PDF-1.7\n' > "$tmp/i.pdf"; has "invoice: a PDF says what to do" "$(cli invoice-check "$tmp/i.pdf" 2>&1)" "export the usage as CSV"
printf 'a,b\n1,2\n' > "$tmp/no.csv"; cli invoice-check "$tmp/no.csv" >/dev/null 2>&1; expect "invoice: no amount column" "$?" 1
[ "$fails" = 0 ]
