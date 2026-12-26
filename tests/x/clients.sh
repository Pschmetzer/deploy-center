#!/bin/bash
# deploys clients (lib/x-clients.sh): terms, invoice, quota, report, time entries and mail from a made-up journal and made-up
# charges. No account, no mail program (a stand-in `open`).
. "$(dirname "$0")/lib.sh"
set +e
cli cost-centers set 'shop-*' acme >/dev/null; cli cost-centers set blog globex >/dev/null
expect "set prints the terms" "$(cli clients set acme --markup 20 --included 2 --contact it@acme.example --lang de)" "acme: markup 20, included 2, contact it@acme.example, lang de"
cli clients set acme --markup 25 >/dev/null; expect "set changes one term and keeps the others" "$(jq -c .clients.acme "$DEPLOYS_CONFIG/clients.json")" '{"markup":25,"included":2,"contact":"it@acme.example","lang":"de"}'
has "a client without a project says so" "$(cli clients set nobody --included 1)" "No project belongs to nobody yet"
cli clients set nobody --included "" >/dev/null; expect "an empty value removes a term" "$(jq -c .clients.nobody "$DEPLOYS_CONFIG/clients.json")" '{}'
cli clients remove nobody >/dev/null; expect "remove" "$(cli clients list --json | jq -c 'map(.client)')" '["acme","globex"]'
has "list" "$(cli clients)" "acme: shop-* (markup 25 %, 2 deploys a month, it@acme.example, de)"
for bad in "--markup -5" "--included x" "--lang deu" "--contact a@b?cc=x" "--markup"; do
  read -ra words <<<"$bad"
  cli clients set acme "${words[@]}" >/dev/null 2>&1; expect "refused: $bad" "$?" 2
done

cat > "$tmp/j.jsonl" <<'J'
{"at":"2026-10-30T10:00:00Z","platform":"Vercel","name":"shop-web","result":"live","seconds":60}
{"at":"2026-11-02T10:00:00Z","platform":"vercel","name":"shop-web","result":"other","detail":"Started by deploy-changed from the terminal","prs":[{"n":12,"title":"feat(search): faster *search*"},{"n":13,"title":"Bump left-pad from 1 to 2"}]}
{"at":"2026-11-02T10:02:00Z","platform":"Vercel","name":"shop-web","result":"live","seconds":90}
{"at":"2026-11-03T10:00:00Z","platform":"Vercel","name":"shop-api","result":"failed","seconds":30}
{"at":"2026-11-03T16:00:00Z","platform":"Vercel","name":"shop-api","result":"live","seconds":45,"prs":[{"n":14,"title":"Fix login"}]}
{"at":"2026-11-04T10:00:00Z","platform":"render","name":"shop-api","result":"other","detail":"Started by deploy from the terminal"}
{"at":"2026-11-05T10:00:00Z","platform":"Vercel","name":"blog","result":"failed"}
{"at":"2026-11-05T11:00:00Z","platform":"cli","name":"disk","result":"live"}
{"at":"2026-11-30T23:59:00Z","platform":"vercel","name":"shop-web","result":"other","detail":"Started by deploy from the terminal"}
{"at":"2026-12-01T00:01:00Z","platform":"Vercel","name":"shop-web","result":"live","seconds":60}
{"at":"2026-11-06T10:00:00Z","platform":"Vercel","name":"blog","result":"forced","detail":"Tried to deploy in the window \"fri\" and it did not start: hotfix"}
{"at":"2026-09-02T10:00:00Z","platform":"Vercel","name":"docs-a","result":"live"}
{"at":"2026-09-03T10:00:00Z","platform":"Vercel","name":"docs-b","result":"forced","detail":"Deployed in the window \"thu\": hotfix"}
{"at":"2026-09-03T10:00:01Z","platform":"Vercel","name":"docs-b","result":"forced","detail":"Deployed over budget: hotfix"}
{"at":"2026-09-03T10:03:00Z","platform":"Vercel","name":"docs-b","result":"live"}
{"at":"2026-09-04T10:00:00Z","platform":"Vercel","name":"docs-b","result":"forced","detail":"Deployed in the window \"fri\": hotfix"}
{"at":"2026-09-04T10:00:01Z","platform":"Vercel","name":"docs-b","result":"forced","detail":"Deployed over budget: hotfix"}
{"at":"2026-10-01T00:00:00Z","platform":"Vercel","name":"docs-b","result":"failed"}
{"at":"2026-10-16T12:00:00Z","platform":"Vercel","name":"docs-b","result":"live"}
not json
J
cp "$tmp/j.jsonl" "$DEPLOYS_JOURNAL"
export TZ=UTC
q="$(cli clients quota --month 2026-11 --json 2>/dev/null)"; rc=$?
expect "quota: a start and its live line are one deploy, other months do not count" "$(jq -c '[.clients[] | [.client, .deploys, .over]]' <<<"$q")" '[["acme",3,1],["globex",0,null]]'
expect "quota: over is exit 1" "$rc" 1
cli clients quota --month 2026-11 --exit-zero >/dev/null; expect "quota: --exit-zero" "$?" 0
has "quota: printed" "$(cli clients quota --month 2026-11)" "  acme: 3 of 2 included, 1 OVER"
cli cost-centers set 'docs-*' initech >/dev/null
expect "quota: a deploy over the end of the month counts once, where it went live" "$(cli clients quota --month 2026-12 --json | jq -c '[.clients[] | select(.client == "acme") | .deploys]')" '[1]'
expect "quota: a forced start counts once, with its budget line and its live line" "$(cli clients quota --month 2026-09 --json | jq -c '[.clients[] | select(.client == "initech") | .deploys]')" '[3]'
expect "report: a project without a deploy in the month is part of the percentage" "$(cli clients report initech --month 2026-10 --json | jq -c '[.projects, .okPercent]')" '[["docs-a","docs-b"],75]'
r="$(cli clients report acme --month 2026-11)"
has "report: the time to a fix" "$r" "| Time until a failure was fixed (median) | 6 h |"
has "report: titles are escaped" "$r" '- feat(search): faster \*search\*'
expect "report: 6 h down in one of three projects of 30 days" "$(cli clients report acme --month 2026-11 --json | jq .okPercent)" "99.72"
expect "report: a failure that was never fixed is open until the end" "$(cli clients report globex --month 2026-11 --json | jq -c '[.openFailures, .okPercent, .complete]')" '[1,14.72,true]'
cli clients report initech --month 2026-11 >/dev/null 2>&1; expect "report: a client without entries is an error" "$?" 1

# --pictures: the last two pictures of each live page, only of this client and only of the month.
shot() { mkdir -p "$DEPLOYS_CONFIG/shots/$1"; echo "$1 old" > "$DEPLOYS_CONFIG/shots/$1/previous.png"; echo "$1 new" > "$DEPLOYS_CONFIG/shots/$1/saved.png"
  touch -t 202610201200 "$DEPLOYS_CONFIG/shots/$1/previous.png"; touch -t "$2" "$DEPLOYS_CONFIG/shots/$1/saved.png"; }
shot vercel-shop-web 202611021200; shot vercel-shop-api 202610251200; shot vercel-blog 202611051200
out="$(cli clients report acme --month 2026-11 --pictures "$tmp/pics")"
has "pictures: said" "$out" "with pictures of 1 page."
expect "pictures: the client's page of this month, nothing else" "$(cd "$tmp/pics" && ls | tr '\n' ' ')" "report.md vercel-shop-web-after.png vercel-shop-web-before.png "
expect "pictures: the newer one is the after picture" "$(cat "$tmp/pics/vercel-shop-web-after.png")" "vercel-shop-web new"
r="$(cat "$tmp/pics/report.md")"
has "pictures: shown with their days" "$r" "![Before, 2026-10-20](vercel-shop-web-before.png)"
has "pictures: under their heading" "$r" "## Before and after"
has "pictures: the footer stays last" "$(tail -n 1 <<<"$r")" "_From the deploy journal"
has "pictures: none of the month" "$(cli clients report initech --month 2026-09 --pictures "$tmp/pics2")" "No pictures of 2026-09"
cli clients invoice --pictures "$tmp/pics" >/dev/null 2>&1; expect "pictures: only with report" "$?" 2
t="$(cli clients time --month 2026-11 --format toggl)"
expect "time: toggl columns" "$(head -n 1 <<<"$t")" "Client,Project,Description,Start date,Start time,Duration"
has "time: a build with its length" "$t" '"acme","shop-web","Deploy (live)",2026-11-02,10:00:30,00:01:30'
has "time: a fix is capped" "$t" '"acme","shop-api","Fix of a failed deploy",2026-11-03,10:00:00,02:00:00'
has "time: harvest, hours" "$(cli clients time --month 2026-11 --format harvest --fix-cap 30)" '2026-11-03,"acme","shop-api","Maintenance","Fix of a failed deploy",0.5'
cli clients time >/dev/null 2>&1; expect "time: without a format is a wrong call" "$?" 2

m="$(cli clients mail acme --month 2026-11 --lang en)"
has "mail: to" "$m" "To: it@acme.example"
has "mail: titles without their prefix" "$m" "- Faster *search*"
has "mail: dependencies only as a number" "$m" "Plus 1 technical improvement in the background."
expect "mail: no dependency title" "$(grep -c left-pad <<<"$m")" 0
has "mail: the client's language" "$(cli clients mail acme --month 2026-11)" "das ist in diesem Monat neu:"
mkdir -p "$tmp/bin"; printf '#!/bin/bash\nprintf "%%s\\n" "$1" > "$OPENED"\n' > "$tmp/bin/open"; chmod +x "$tmp/bin/open"
OPENED="$tmp/opened" PATH="$tmp/bin:$PATH" cli clients mail acme --month 2026-11 --open >/dev/null
printf '#!/bin/bash\nexit 1\n' > "$tmp/no-open"; chmod +x "$tmp/no-open"; mkdir -p "$tmp/bin2"; mv "$tmp/no-open" "$tmp/bin2/open"
o="$(PATH="$tmp/bin2:$PATH" cli clients mail acme --month 2026-11 --open 2>/dev/null)"; expect "mail: a mail program that does not open is an error" "$?:$o" "1:"
expect "mail: --open makes one draft" "$(cut -c1-42 "$tmp/opened")" "mailto:it@acme.example?subject=Neu%20auf%2"

run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; "$@"' _ "$@"; }
c='{"currency":"USD","projects":[{"name":"shop-web","build":3.5,"total":10},{"name":"blog","build":1,"total":1}],"unassigned":20}'
i="$(run clients_invoice 2026-11 "$(cli cost-centers list --json)" "$(jq -c .clients "$DEPLOYS_CONFIG/clients.json")" <<<"$c")"
expect "invoice: build, runtime, markup; what has no project stays out" "$(jq -c '[[.rows[] | [.client, .build, .runtime, .amount]], .unassigned]' <<<"$i")" '[[["acme",3.5,6.5,12.5],["globex",1,0,1]],20]'
expect "invoice: a build without a project is only in unassigned" "$(jq -c '.projects += [{name:"?",build:10,total:10}]' <<<"$c" | run clients_invoice 2026-11 '{"*":"acme"}' '{"acme":{"markup":25}}' | jq -c '[(.rows | map(.projects) | add), .unassigned]')" '[["blog","shop-web"],20]'
expect "invoice: csv" "$(run clients_invoice_csv point <<<"$i" | sed -n 2p)" '"acme","Hosting 2026-11: shop-web",2026-11,1,12.50,USD'
expect "invoice: csv with a decimal comma" "$(run clients_invoice_csv comma <<<"$i" | sed -n 2p)" '"acme";"Hosting 2026-11: shop-web";2026-11;1;12,50;USD'
expect "invoice: cents keep their zeros" "$(jq '.rows[0].amount = 0.05' <<<"$i" | run clients_invoice_csv point | sed -n 2p | cut -d, -f5)" "0.05"
cli clients invoice --month 2026-11 >/dev/null 2>&1; expect "invoice: without Vercel exit 1" "$?" 1

# clients notes: `deploys ai notes` per project in the client's language (a stand-in deploys)
printf '#!/bin/bash\n[ "$1" = list ] && { echo "$LIST"; exit; }\necho "$*"\n' > "$tmp/bin/self"; chmod +x "$tmp/bin/self"
cli cost-centers set shop acme >/dev/null; cli cost-centers set shop-lab globex >/dev/null
notes() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; x_clients_main notes acme 2>/dev/null' _ "$tmp/bin/self"; }
export LIST='[{"name":"shop-web"},{"name":"shop-lab"},{"name":"blog"}]'
expect "notes: in the client's language, a prefix as its projects" "$(notes | grep '^ai')" "ai notes shop --lang de
ai notes shop-web --lang de"
o="$(LIST=oops notes)"; expect "notes: an unreadable list is exit 1, the named project still comes" "$?:$(grep '^ai' <<<"$o")" "1:ai notes shop --lang de"
echo '{broken' > "$DEPLOYS_CONFIG/clients.json"
cli clients set acme --markup 1 >/dev/null 2>&1; expect "a damaged file is not overwritten" "$?:$(cat "$DEPLOYS_CONFIG/clients.json")" "1:{broken"
[ "$fails" = 0 ]
