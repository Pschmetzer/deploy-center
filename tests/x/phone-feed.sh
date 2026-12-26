#!/bin/bash
# deploys phone-feed: what the iPhone app cannot read itself, as versioned JSON (lib/x-phone-feed.sh).
# The parts that need the network come from a stand-in for deploys (DEPLOYS_PHONE_FEED_SELF); made-up names only.
. "$(dirname "$0")/lib.sh"
golden="ios/Tests/fixtures/phonefeed-v1.json"
now=1797606000   # 2026-12-18T15:00:00Z
export TZ=UTC DEPLOYS_PHONE_FEED_NOW="$now"
j() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","seconds":%s}\n' "$1" "$2" "$3" "$4" "$5"; }
{
  j 2026-12-18T09:00:00Z Vercel atlas live 120
  j 2026-12-18T10:00:00Z Render api-demo failed 60
  j 2026-12-18T11:00:00Z Vercel atlas forced 180
  j 2026-12-18T12:00:00Z Vercel atlas other 0
  j 2026-12-17T23:30:00Z Vercel atlas live 60
  j 2026-12-14T10:00:00Z Render api-demo cancelled 30
  j 2026-12-10T10:00:00Z Vercel atlas live 600
  j 2026-12-05T10:00:00Z Vercel atlas failed 60
  j 2026-11-01T10:00:00Z Vercel atlas live 60
  j 2026-12-18T16:00:00Z Vercel atlas live 60
  echo 'not json'
} > "$DEPLOYS_JOURNAL"

# --- without anything kept: the local parts, the rest unknown (null, never 0) ---
o="$(cli phone-feed --json)"
expect "format and version" "$(jq -c '[.format, .version, .at]' <<<"$o")" '["deploy-center-phone-feed",1,"2026-12-18T15:00:00Z"]'
expect "today: ended deploys, live (forced counts), failed" "$(jq -c '.deploys | [.day, .total, .live, .failed]' <<<"$o")" '["2026-12-18",3,2,1]'
expect "14 days, oldest first; a line in the future and one of last month left out" "$(jq -c '.deploys.perDay' <<<"$o")" '[1,0,0,0,0,1,0,0,0,1,0,0,1,3]'
expect "failed a day" "$(jq -c '.deploys.failedPerDay' <<<"$o")" '[1,0,0,0,0,0,0,0,0,0,0,0,0,1]'
expect "costs: 7 days of build minutes, no price set" "$(jq -c '.costs | [.builds, .minutes, .usd, .complete, .priced]' <<<"$o")" '[5,7.5,null,false,false]'
expect "network parts unknown before a refresh" "$(jq -c '[.budget, .savings, .domains, .dns, .claude, .secrets, .health, .actions]' <<<"$o")" '[null,null,null,null,null,null,null,null]'
expect "no window, nobody on call" "$(jq -c '[.freeze.configured, .freeze.closedNow, .oncall]' <<<"$o")" '[false,false,null]'
expect "observer mode off" "$(jq -c '.readonly' <<<"$o")" '{"on":false,"by":null}'
expect "observer mode from the environment" "$(DEPLOYS_READONLY=1 cli phone-feed --json | jq -c '.readonly')" '{"on":true,"by":"env"}'
: > "$DEPLOYS_CONFIG/readonly"
ro="$(cli phone-feed --json)"; rm -f "$DEPLOYS_CONFIG/readonly"
expect "observer mode from deploys readonly on, without the path" "$(jq -c '.readonly' <<<"$ro")" '{"on":true,"by":"file"}'
case "$ro" in *"$DEPLOYS_CONFIG"*) fail "no path in the feed" "$ro" ;; *) ok "no path in the feed" ;; esac
expect "DEPLOYS_READONLY=no stays off" "$(DEPLOYS_READONLY=no cli phone-feed --json | jq -c '.readonly.on')" 'false'
has "text: a short summary" "$(cli phone-feed)" "Deploys today: 3 (1 failed)"
has "text: how to read the unknown parts" "$(cli phone-feed)" "deploys phone-feed --refresh"

# --- "Your list": open points only, masked, https links only; the golden file carries them ---
printf '%s' '{"next":4,"items":[{"id":1,"text":"Approve the migration","project":"atlas","url":"https://example.com/migrate","at":1797600000,"done":null},{"id":2,"text":"use token=abcdefgh12345678","project":null,"url":"http://example.com","at":1797590000,"done":null},{"id":3,"text":"ticked","at":1797500000,"done":1797500001}],"auto":[],"hidden":{}}' > "$DEPLOYS_CONFIG/todo.json"
expect "your list: open points, newest first, masked, https only" "$(cli phone-feed --json | jq -c '.todo | [.open, [.list[] | [.id, .text, .url]]]')" \
  '[2,[["1","Approve the migration","https://example.com/migrate"],["2","use token=[masked]",null]]]'

# --- a price per platform: priced, and complete only when every platform with minutes has one ---
o="$(DEPLOYS_VERCEL_USD_PER_MIN=0.5 cli phone-feed --json)"
expect "costs: Vercel priced, Render not" "$(jq -c '.costs | [.usd, .complete, .priced]' <<<"$o")" '[3,false,true]'
o="$(DEPLOYS_VERCEL_USD_PER_MIN=0.5 DEPLOYS_RENDER_USD_PER_MIN=1 cli phone-feed --json)"
expect "costs: both priced" "$(jq -c '.costs | [.usd, .complete]' <<<"$o")" '[4.5,true]'
# IDEEN-74 M: failed builds, a price a day, 30 days, the dearest projects with their cost center
expect "costs: failed builds of 7 days" "$(jq -c '.costs | [.failedMinutes, .failedUsd, .currency]' <<<"$o")" '[1,1,"USD"]'
expect "costs: a price a day, 14 days" "$(jq -c '.costs.perDayUsd' <<<"$o")" '[0.5,0,0,0,0,5,0,0,0,0.5,0,0,0.5,3.5]'
expect "costs: 30 days" "$(jq -c '.costs.days30' <<<"$o")" '{"builds":7,"minutes":18.5,"usd":10}'
expect "costs: the 30 days before" "$(jq -c '.costs.prev30' <<<"$o")" '{"builds":1,"minutes":1,"usd":0.5}'
expect "costs: the dearest projects, no center set" "$(jq -c '[.costs.top[] | [.name, .center, .builds, .failed, .minutes, .usd, .failedUsd]]' <<<"$o")" \
  '[["atlas",null,3,0,6,3,0],["api-demo",null,2,1,1.5,1.5,1]]'
o="$(DEPLOYS_VERCEL_USD_PER_MIN=0.5 cli phone-feed --json)"
expect "costs: unknown, never 0, without a price" "$(jq -c '.costs | [.failedUsd, .perDayUsd[13], .perDayUsd[5], .days30.usd, .top[1].usd]' <<<"$o")" '[null,null,5,null,null]'
echo '{"centers":{"atlas":"marketing","api-*":"platform","bad":1}}' > "$DEPLOYS_CONFIG/cost-centers.json"
o="$(cli phone-feed --json)"; rm -f "$DEPLOYS_CONFIG/cost-centers.json"
expect "costs: cost centers, exact name and prefix" "$(jq -c '[.costs.top[].center], .costs.centers' <<<"$o" | tr -d '\n')" '["marketing","platform"]{"atlas":"marketing","api-*":"platform"}'
expect "costs: each project of 30 days, dearest first" "$(jq -c '[.costs.projects30[] | [.platform, .name, .builds]]' <<<"$o")" '[["vercel","atlas",5],["render","api-demo",2]]'

# --- the local day: two hours east of UTC, 23:30 UTC is already the next day ---
o="$(TZ=Etc/GMT-2 cli phone-feed --json)"
expect "local day: UTC+2" "$(jq -c '.deploys | [.day, .total, .perDay[-2:]]' <<<"$o")" '["2026-12-18",4,[0,4]]'

# The offset of a time zone under the bash macOS ships: a case inside $( ) is a syntax error there, and the offset was 0.
if [ -x /bin/bash ]; then
  expect "offset of a zone, in bash 3.2" "$(/bin/bash -c 'DEPLOYS_LIB=1 . ./deploys 2>/dev/null; pf_offset 1797606000 Asia/Tokyo; pf_offset 1797606000 America/New_York' | paste -sd' ' -)" "32400 -18000"
fi

# --- the window and who is on call, from their own files ---
printf '{"deny":[{"days":["fri"],"from":"14:00","to":"18:00","reason":"Friday afternoon"},{"dates":["2026-12-24"],"projects":["atlas"]}]}' > "$DEPLOYS_CONFIG/window.json"
cli oncall set team-web --from 2026-12-01 >/dev/null 2>&1
o="$(DEPLOYS_NOW="fri 15:00 2026-12-18" cli phone-feed --json)"
expect "window: closed now, with its reason" "$(jq -c '.freeze | [.configured, .closedNow, .reason, (.rules | length)]' <<<"$o")" '[true,true,"Friday afternoon",2]'
expect "window: opens again at the end of the rule" "$(jq -c '.freeze | [.changesAt, .nextReason]' <<<"$o")" '["2026-12-18T18:00:00Z",null]'
o="$(DEPLOYS_PHONE_FEED_NOW=$((now - 4 * 3600)) DEPLOYS_NOW="fri 11:00 2026-12-18" cli phone-feed --json)"
expect "window: open now, closes at 14:00 and says why" "$(jq -c '.freeze | [.closedNow, .changesAt, .nextReason]' <<<"$o")" '[false,"2026-12-18T14:00:00Z","Friday afternoon"]'
o="$(DEPLOYS_PHONE_FEED_NOW=$((now + 2 * 86400)) DEPLOYS_NOW="sun 15:00 2026-12-20" cli phone-feed --json)"
expect "window: a rule for one project does not close it for all" "$(jq -c '.freeze | [.changesAt, .nextReason]' <<<"$o")" '["2026-12-25T14:00:00Z","Friday afternoon"]'
printf '{"tz":"Etc/GMT-1","deny":[{"days":["fri"],"from":"14:00","to":"18:00","reason":"Friday afternoon"}]}' > "$DEPLOYS_CONFIG/window.json"
o="$(DEPLOYS_PHONE_FEED_NOW=$((now - 4 * 3600)) DEPLOYS_NOW="fri 12:00 2026-12-18" cli phone-feed --json)"
expect "window: in the window's own time zone (UTC+1)" "$(jq -c '.freeze.changesAt' <<<"$o")" '"2026-12-18T13:00:00Z"'
printf '{"deny":[{"from":"22:00","to":"06:00","reason":"night"}]}' > "$DEPLOYS_CONFIG/window.json"
o="$(DEPLOYS_PHONE_FEED_NOW=$((now + 8 * 3600)) DEPLOYS_NOW="fri 23:00 2026-12-18" cli phone-feed --json)"
expect "window: over midnight, open again in the morning" "$(jq -c '.freeze | [.closedNow, .changesAt]' <<<"$o")" '[true,"2026-12-19T06:00:00Z"]'
printf '{"deny":[{"days":["sat"],"reason":"weekend"}]}' > "$DEPLOYS_CONFIG/window.json"
o="$(DEPLOYS_PHONE_FEED_NOW=$((now - 4 * 3600)) DEPLOYS_NOW="fri 11:00 2026-12-18" cli phone-feed --json)"
expect "window: a whole day starts at midnight" "$(jq -c '.freeze | [.changesAt, .nextReason]' <<<"$o")" '["2026-12-19T00:00:00Z","weekend"]'
printf '{"deny":[{"days":["fri"],"from":"14:00","to":"18:00","reason":"Friday afternoon"},{"dates":["2026-12-24"],"projects":["atlas"]}]}' > "$DEPLOYS_CONFIG/window.json"
o="$(DEPLOYS_NOW="fri 15:00 2026-12-18" cli phone-feed --json)"
expect "window: a dated rule for one project" "$(jq -c '.freeze.rules[1] | [.dates, .from, .to, .projects, .reason]' <<<"$o")" '[["2026-12-24"],"00:00","24:00",["atlas"],null]'
o="$(DEPLOYS_NOW="thu 15:00 2026-12-17" cli phone-feed --json)"
expect "window: open on another day" "$(jq -c '[.freeze.closedNow, .freeze.reason]' <<<"$o")" '[false,null]'
expect "on call" "$(jq -c '.oncall' <<<"$o")" '{"name":"team-web","since":"2026-12-01","until":null,"swap":false}'

# --- --refresh: the parts read through deploys (a stand-in here) and kept ---
fake="$tmp/fake-deploys"
cat > "$fake" <<'SH'
case "$1" in
  budget) echo '{"monthlyUsd":50,"strict":false,"spentUsd":42.5,"addUsd":0,"over":false}' ;;
  project-budget) echo '{"month":"2026-12","projects":[{"project":"atlas","monthlyUsd":10,"deploys":12,"projectedUsd":14.2,"percent":142,"warning":"over"},{"project":"api-demo","monthlyUsd":20,"deploys":2,"projectedUsd":4,"percent":20,"warning":null}]}'; exit 1 ;;
  team-budget) echo '{"month":"2026-12","teams":[{"team":"team_demo","name":"Shop team","monthlyUsd":30,"spentUsd":20,"projectedUsd":27,"percent":90,"warning":"near"}]}' ;;
  ledger) echo '{"kind":"ledger","since":"2026-10-01","total":{"skipped":120,"usd":36.4,"usdComplete":true,"pushes":150,"builds":30}}' ;;
  domains) echo '{"warnDays":30,"problems":1,"domains":[{"platform":"vercel","name":"atlas","host":"shop.example.com","daysLeft":12,"kind":"custom","state":"warn"},{"platform":"vercel","name":"atlas","host":"atlas.vercel.app","daysLeft":50,"kind":"platform","state":"ok"}]}'; exit 1 ;;
  domains-expiry) echo '{"warnDays":30,"problems":0,"domains":[{"domain":"example.com","expires":"2027-06-01T00:00:00Z","daysLeft":164,"projects":["vercel:atlas"],"hosts":["shop.example.com"],"state":"ok"},{"domain":"example.org","expires":null,"daysLeft":null,"projects":[],"hosts":[],"state":"unknown"}]}' ;;
  dns-check) [ "$2 $3" = "--exit-zero --json" ] || exit 8
    echo '{"domains":[{"host":"old.example.com","platform":"vercel","projects":["vercel:atlas"],"answers":[{"type":"cname","value":"demo.netlify.app"}],"pointsTo":["netlify"],"lookupFailed":false,"state":"elsewhere"},{"host":"cdn.example.com","platform":"vercel","projects":["vercel:atlas"],"answers":[],"pointsTo":[],"lookupFailed":false,"state":"unknown"},{"host":"shop.example.com","platform":"vercel","projects":["vercel:atlas"],"answers":[{"type":"a","value":"76.76.21.21"}],"pointsTo":["vercel"],"lookupFailed":false,"state":"ok"}],"problems":1,"unchecked":0}' ;;
  desktop-sessions) echo '{"totals":{"accounts":2,"open":7,"done":3,"waiting":1,"running":2,"stopped":1,"closable":0},"accounts":[{"label":"secret title","sessions":[{"title":"do not leak"}]}],"cloud":{"totals":{"done":4,"open":5,"nopr":0}}}' ;;
  changed) echo '[{"platform":"vercel","name":"atlas","id":"prj_demo1","changed":true},{"platform":"render","name":"api-demo","id":"srv-demo2","changed":true},{"platform":"vercel","name":"blog-demo","id":"prj_demo3","changed":true}]' ;;
  secrets) case "$2" in
      vercel:atlas) echo '{"found":2,"hits":[{"file":"config/app.env","masked":"API_KEY=sk_live_PARTLYSHOWN"},{"file":"config/app.env","masked":"x"}],"partial":false,"notScanned":[]}'; exit 1 ;;
      render:api-demo) echo '{"found":0,"hits":[],"partial":true,"notScanned":["big.bin"]}'; exit 3 ;;
      *) echo "GitHub could not compare" >&2; exit 1 ;;
    esac ;;
  health) [ "$2 $3" = "--no-ci --json" ] || exit 8
    echo '{"days":30,"average":71,"projects":[{"platform":"vercel","name":"atlas","score":40,"rating":"poor","openOutage":true,"deploys":4},{"platform":"render","name":"api-demo","score":null,"rating":null,"openOutage":false}]}' ;;
  actions-audit) [ "$2 $3" = "--json --exit-zero" ] || exit 8
    echo '{"repos":[{"repo":"demo/atlas","projects":["vercel:atlas"],"workflows":[{"file":"ci.yml","problems":["permissions: write-all"],"warnings":["acme/deploy@v1 is not pinned to a commit","acme/lint@v2 is not pinned to a commit"]},{"file":"pages.yml","problems":[],"warnings":["no permissions: block: the token gets the repo default (often write)"]}],"problems":1,"warnings":3},{"repo":"demo/api","projects":["render:api-demo"],"workflows":[{"file":"ci.yml","problems":["untrusted ${{github.head_ref}} in a run: script (pass it through env:)"],"warnings":["acme/x@v3 is not pinned to a commit"]}],"problems":1,"warnings":1},{"repo":"demo/clean","projects":[],"workflows":[{"file":"ci.yml","problems":[],"warnings":[]}],"problems":0,"warnings":0}],"problems":2,"warnings":4,"unreadable":["demo/private"]}' ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac
SH
export DEPLOYS_PHONE_FEED_SELF="$fake"
echo '{"projects":{"atlas":{"monthlyUsd":10},"api-demo":{"monthlyUsd":20}}}' > "$DEPLOYS_CONFIG/project-budgets.json"
echo '{"teams":{"team_demo":{"monthlyUsd":30,"name":"Shop team"}}}' > "$DEPLOYS_CONFIG/team-budgets.json"
expect "slo: null without a goal" "$(cli phone-feed --json | jq -c .slo)" "null"
# A journal larger than the pipe's buffer: without a goal it is still read to the end (was exit 141)
o="$( ( DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e; set -o pipefail; head -c 1000000 /dev/zero | pf_slo 1773030600; echo "$?" ) 2>/dev/null | tr '\n' ' ')"
expect "slo: a large journal without a goal" "$o" "null 0 "
cli slo set 99.9 >/dev/null 2>&1
o="$(DEPLOYS_NOW="fri 15:00 2026-12-18" cli phone-feed --refresh --json)"
expect "slo: the goal, and each project's deploys and failures of 30 days, the worst first" \
  "$(jq -c '.slo | [.days, .goalPercent, .below, [.rows[] | [.project, .deploys, .failures, .met]]]' <<<"$o")" \
  '[30,99.9,2,[["Render/api-demo",0,1,false],["Vercel/atlas",3,1,false]]]'
has "text: the deploy goal" "$(cli phone-feed)" "Deploy goal 99.9% (30 days):"
expect "budget: spent, percent, not over" "$(jq -c '.budget | [.configured, .monthlyUsd, .spentUsd, .percent, .over, .asOf]' <<<"$o")" '[true,50,42.5,85,false,"2026-12-18T15:00:00Z"]'
expect "budget: only the project and team lines near or over, over first" "$(jq -c '.budget | [.linesTotal, [.lines[] | "\(.kind):\(.name):\(.warning):\(.percent)"]]' <<<"$o")" '[3,["project:atlas:over:142","team:Shop team:near:90"]]'
has "text: the lines near or over" "$(cli phone-feed)" "near or over a line: atlas, Shop team"
expect "savings: since, skipped, dollars" "$(jq -c '.savings | [.since, .skipped, .usd, .complete]' <<<"$o")" '["2026-10-01",120,36.4,true]'
expect "domains: custom TLS and registrations, soonest first, the platform's own address left out" \
  "$(jq -c '.domains | [.problems, .total, [.list[] | "\(.kind):\(.host):\(.daysLeft)"]]' <<<"$o")" '[1,3,["tls:shop.example.com:12","registration:example.com:164","registration:example.org:null"]]'
expect "dns: only the domains that do not point at their host; a proxy or ok is not listed" \
  "$(jq -c '.dns | [.problems, .total, [.list[] | [.host, .platform, .state, .pointsTo]]]' <<<"$o")" '[1,3,[["old.example.com","vercel","elsewhere",["netlify"]]]]'
has "text: DNS problems" "$(cli phone-feed)" "1 of 3 domain(s) do not point at their host"
expect "claude: counts only" "$(jq -c '.claude | del(.asOf)' <<<"$o")" '{"running":2,"waiting":1,"done":3,"stopped":1,"open":7,"cloudOpen":5,"cloudDone":4,"waiting30":0}'
case "$o" in *"secret title"*|*"do not leak"*) fail "claude: no session title or account label" "$o" ;; *) ok "claude: no session title or account label" ;; esac
expect "secrets: count and file names of the waiting changes, most found first; an unreadable scan is unknown" \
  "$(jq -c '.secrets | [.scanned, .found, [.projects[] | [.platform, .name, .id, .found, .files, .partial]]]' <<<"$o")" \
  '[2,2,[["vercel","atlas","prj_demo1",2,["config/app.env"],false],["render","api-demo","srv-demo2",0,[],true],["vercel","blog-demo","prj_demo3",null,[],false]]]'
sh() { ( DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e; pf_shape "$1" ) 2>/dev/null; }
expect "dns: every lookup failed is no reading" "$(echo '{"domains":[{"host":"a.example.com","platform":"vercel","pointsTo":[],"state":"unknown"}],"problems":0,"unchecked":1}' | sh dns | wc -c | tr -d ' ')" "0"
expect "dns: no custom domain is a reading" "$(echo '{"domains":[],"problems":0,"unchecked":0}' | sh dns | jq -c '.total')" "0"
expect "claude: waiting 30 minutes or longer" "$(echo '{"totals":{},"accounts":[{"sessions":[{"state":"waiting","idleMin":45},{"state":"waiting","idleMin":5},{"state":"running","idleMin":90}]}]}' | sh claude | jq -c '.waiting30')" '1'
expect "savings: 0 of an incomplete total is unknown, not \$0" "$(echo '{"since":"2026-10-01","total":{"skipped":4,"usd":0,"usdComplete":false}}' | sh savings | jq -c '[.usd, .complete]')" '[null,false]'
expect "savings: a partial sum stays, marked incomplete" "$(echo '{"since":"2026-10-01","total":{"skipped":4,"usd":12,"usdComplete":false}}' | sh savings | jq -c '[.usd, .complete]')" '[12,false]'
expect "domains: a list with a host that could not be read is no reading (the kept part stays)" \
  "$(echo '{"warnDays":30,"problems":0,"complete":false,"domains":[]}' | sh domains | wc -c | tr -d ' ')" "0"
expect "domains: a whole list reads" "$(echo '{"warnDays":30,"problems":0,"complete":true,"domains":[]}' | sh domains | jq -c '.total')" "0"
case "$o" in *PARTLYSHOWN*) fail "secrets: never the masked line" "$o" ;; *) ok "secrets: never the masked line" ;; esac
expect "health: the average, open failures, the projects with their score (IDEEN-74 1080)" \
  "$(jq -c '.health | [.average, .openOutages, [.projects[] | [.name, .score, .rating, .openOutage]]]' <<<"$o")" '[71,1,[["atlas",40,"poor",true],["api-demo",null,null,false]]]'
expect "actions: workflows with write-all and actions not pinned, the worst repos first; unreadable repos counted, no content" \
  "$(jq -c '.actions | [.repos, .unreadable, .workflows, .writeAll, .unpinned, [.list[] | [.repo, .writeAll, .unpinned]]]' <<<"$o")" '[3,1,4,1,3,[["demo/atlas",1,2],["demo/api",0,1]]]'
has "text: workflow permissions as a warning" "$(cli phone-feed)" "1 workflow(s) with permissions: write-all: deploys actions-audit, 3 action(s) not pinned to a commit"
expect "kept in the config folder, private" "$(ls "$DEPLOYS_CONFIG/phone-feed" | tr '\n' ' ')" "actions.json budget.json claude.json dns.json domains.json health.json savings.json secrets.json "
case "$(stat -c %a "$DEPLOYS_CONFIG/phone-feed" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/phone-feed")" in 700) ok "folder 700" ;; *) fail "folder 700" "$(ls -ld "$DEPLOYS_CONFIG/phone-feed")" ;; esac

# The golden file the iPhone tests decode (ios/Tests/main.swift) is what this CLI writes.
expect "the golden file is this output" "$(jq -S . <<<"$o")" "$(jq -S . "$golden")"

# --- not due yet: nothing is asked; due: asked again; a failed read keeps the old part ---
cat > "$tmp/broken" <<'SH'
echo "asked $1" >> "$(dirname "$0")/asked"; echo 'not json'
SH
DEPLOYS_PHONE_FEED_SELF="$tmp/broken" cli phone-feed --refresh --json >/dev/null
expect "within the interval nothing is asked" "$(cat "$tmp/asked" 2>/dev/null)" ""
o="$(DEPLOYS_PHONE_FEED_NOW=$((now + 900)) DEPLOYS_PHONE_FEED_SELF="$tmp/broken" cli phone-feed --refresh --json)"
expect "after 15 min only the Claude counts are due" "$(tr '\n' ' ' < "$tmp/asked")" "asked desktop-sessions "
expect "a failed read keeps the old part" "$(jq -c '.claude.running' <<<"$o")" "2"
: > "$tmp/asked"
DEPLOYS_PHONE_FEED_SELF="$tmp/broken" cli phone-feed --refresh-all --json >/dev/null
expect "--refresh-all asks for every part" "$(sort "$tmp/asked" | tr '\n' ' ')" "asked actions-audit asked budget asked changed asked desktop-sessions asked dns-check asked domains asked domains-expiry asked health asked ledger asked project-budget asked team-budget "

# --- too old: unknown again (Claude counts after an hour, budget after 12 h) ---
o="$(DEPLOYS_PHONE_FEED_NOW=$((now + 4000)) cli phone-feed --json)"
expect "old Claude counts are unknown" "$(jq -c '[.claude, (.budget.monthlyUsd)]' <<<"$o")" '[null,50]'
o="$(DEPLOYS_PHONE_FEED_NOW=$((now + 13 * 3600)) cli phone-feed --json)"
expect "an old budget is unknown, savings still known" "$(jq -c '[.budget, .savings.usd]' <<<"$o")" '[null,36.4]'
printf 'not json' > "$DEPLOYS_CONFIG/phone-feed/savings.json"
expect "a damaged part is unknown" "$(cli phone-feed --json | jq -c .savings)" "null"

# --- nothing waits: scanned 0, found 0 (known, not unknown) ---
cat > "$tmp/nothing" <<'SH'
case "$1" in changed) echo '[]' ;; *) exit 1 ;; esac
SH
o="$(DEPLOYS_PHONE_FEED_SELF="$tmp/nothing" cli phone-feed --refresh-all --json)"
expect "secrets: nothing waits" "$(jq -c '.secrets | [.scanned, .found, .projects]' <<<"$o")" '[0,0,[]]'

# --- no budget: configured false, not unknown ---
cat > "$tmp/nobudget" <<'SH'
echo "$1" >> "$(dirname "$0")/nb-asked"
case "$1" in budget) echo null ;; *) exit 1 ;; esac
SH
rm -f "$DEPLOYS_CONFIG/project-budgets.json" "$DEPLOYS_CONFIG/team-budgets.json"
o="$(DEPLOYS_PHONE_FEED_SELF="$tmp/nobudget" cli phone-feed --refresh-all --json)"
expect "no budget set, no lines" "$(jq -c '.budget | del(.asOf)' <<<"$o")" '{"configured":false,"lines":[],"linesTotal":0}'
expect "project-budget and team-budget are not asked without their files" "$(grep -c 'project-budget\|team-budget' "$tmp/nb-asked")" "0"

# --- nothing secret: no key, no env value, even with keys in the environment ---
o="$(VERCEL_TOKEN=vc_NOTAREALKEY RENDER_API_KEY=rnd_NOTAREALKEY cli phone-feed --json)"
case "$o" in *NOTAREALKEY*) fail "no key in the feed" "$o" ;; *) ok "no key in the feed" ;; esac
cli phone-feed --bogus >/dev/null 2>&1; expect "an unknown option: exit 2" "$?" "2"

# --- status: each part fresh, due, too old, never read or damaged; --part refreshes one part ---
rm -rf "$DEPLOYS_CONFIG/phone-feed"
DEPLOYS_PHONE_FEED_SELF="$fake" cli phone-feed --refresh-all --part budget --json >/dev/null
o="$(DEPLOYS_PHONE_FEED_NOW=$((now + 7 * 3600)) cli phone-feed status --json)"
expect "status: --part read only that part; due after its interval" "$(jq -c '[.parts[] | "\(.part):\(.state):\(.ageMinutes)"]' <<<"$o")" '["budget:due:420","savings:never:null","domains:never:null","dns:never:null","claude:never:null","secrets:never:null","health:never:null","actions:never:null"]'
o="$(DEPLOYS_PHONE_FEED_NOW=$((now + 13 * 3600)) cli phone-feed status --json)"
expect "status: too old" "$(jq -r '.parts[0].state' <<<"$o")" "too old"
expect "status: the feed's size" "$(jq '.bytes > 300 and .bytes < 4000' <<<"$o")" "true"
printf 'not json' > "$DEPLOYS_CONFIG/phone-feed/claude.json"
expect "status: damaged" "$(cli phone-feed status --json | jq -r '.parts[4].state')" "damaged"
has "status: text" "$(cli phone-feed status)" "budget   fresh"
cli phone-feed --part claude >/dev/null 2>&1; expect "--part without a refresh: exit 2" "$?" "2"
cli phone-feed --refresh --part nope >/dev/null 2>&1; expect "--part of no part: exit 2" "$?" "2"
cli phone-feed status extra >/dev/null 2>&1; expect "status with an extra word: exit 2" "$?" "2"
# Days across a change of summer time (US, 2026-03-08): now is Mon 00:30 EDT; a deploy at Sat 23:30 EST stays on Saturday
lf() { ( DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e; TZ=EST5EDT,M3.2.0/2,M11.1.0/2 pf_local_from 1773030600 '{}' ) 2>/dev/null; }
o="$(printf '%s\n' '{"at":"2026-03-08T04:30:00Z","platform":"vercel","name":"atlas","result":"live"}' '{"at":"2026-03-09T04:00:00Z","platform":"vercel","name":"atlas","result":"failed"}' | lf)"
expect "days: each time with the offset of its own date (summer time)" "$(jq -c '[.deploys.day, .deploys.perDay[11:14], .deploys.failed]' <<<"$o")" '["2026-03-09",[1,0,1],1]'
exit "$fails"
