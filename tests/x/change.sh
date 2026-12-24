#!/bin/bash
# deploys change (lib/x-change.sh): the team journal's hash chain, the ticket on its lines, --force deploys and their
# follow-up, own commits deployed alone, deploys by ticket, and the ticket and cooldown gate. A stand-in gh, made-up
# projects and logins; never a real account.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
# repos/<r>/commits/<sha>: author and message of made-up commits; --jq is applied like gh does.
path="${2%%\?*}"; q=""; while [ $# -gt 0 ]; do [ "$1" != --jq ] || { q="$2"; break; }; shift; done
who() { a="[{\"author\":{\"login\":\"$1\"},\"committer\":{\"login\":\"web-flow\"}}]"; }
case "$path" in
  repos/acme/shop/commits/ccc333) a='{"author":{"login":"dev-two"},"committer":{"login":"web-flow"}}' ;;
  repos/acme/shop/commits/ccc333/pulls) a='[{"number":7}]' ;;
  repos/acme/shop/pulls/7/commits) who dev-pr ;;
  repos/acme/shop/compare/bbb222...ccc333) who dev-old; a="{\"commits\":$a}" ;;
  repos/acme/shop/commits/ddd444) a='{"author":null,"committer":null}' ;;
  repos/acme/shop/commits/ddd444/pulls) a='[{"number":7}]' ;;
  repos/*/pulls) a='[]' ;;
  repos/*/compare/*) a='{"commits":[]}' ;;
  repos/acme/shop/commits/aaa111) a='{"sha":"aaa111","author":{"login":"dev-one"},"committer":{"login":"web-flow"},"commit":{"message":"Fix the cart total","committer":{"date":"'"$GH_DATE"'"}}}' ;;
  repos/acme/shop/commits/bbb222) a='{"sha":"bbb222","author":{"login":"dev-two"},"committer":{"login":"web-flow"},"commit":{"message":"OPS-77 new checkout","committer":{"date":"'"$GH_DATE"'"}}}' ;;
  *) exit 1 ;;
esac
if [ -n "$q" ]; then jq -rc "$q" <<<"$a"; else echo "$a"; fi
G
chmod +x "$tmp/bin/gh"
export GH_DATE="2026-12-01T10:00:00Z"
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
lib() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; '"$1" _ "${@:2}"; }
tj="$DEPLOYS_CONFIG/team-journal.jsonl"

# Pure parts.
expect "ticket: key" "$(lib 'change_ticket_in "$1"' "Hotfix OPS-12 for the cart")" "OPS-12"
expect "ticket: issue number" "$(lib 'change_ticket_in "$1"' "fixes #42 today")" "#42"
expect "ticket: UTF-8 is none" "$(lib 'change_ticket_in "$1"' "UTF-8 and ISO-8601 only")" ""
expect "ticket: the pull request's own number is none" "$(lib 'change_ticket_in "$1"' $'Fix (#12)\r\n\r\nMore words')$(lib 'change_ticket_in "$1"' "Merge pull request #42 from acme/fix")" ""
expect "ticket: a real one beside it" "$(lib 'change_ticket_in "$1"' $'Fix (#12)\n\ncloses #7') $(lib 'change_ticket_in "$1"' "Fix (OPS-5) (#12)") $(lib 'change_ticket_in "$1"' "Undo (#12) by hand")" "#7 OPS-5 #12"
expect "rules: project replaces top" "$(lib 'change_rules_from "$1" shop' '{"requireTicket":true,"cooldownMinutes":30,"projects":{"shop":{"requireTicket":false}}}')" '{"requireTicket":false,"cooldownMinutes":30,"ticketExcepted":false}'
expect "rules: exception lifts the ticket" "$(lib 'change_rules_from "$1" shop | jq -r .ticketExcepted' '{"requireTicket":true,"exceptions":[{"project":"shop","rule":"ticket","reason":"migration week","until":"2099-01-01"}]}')" "true"
expect "rules: exception without a reason counts not" "$(lib 'change_rules_from "$1" shop | jq -r .ticketExcepted' '{"requireTicket":true,"exceptions":[{"project":"shop","rule":"ticket","until":"2099-01-01"}]}')" "false"

# change_seal: prevHash links each line to the one before; the ticket comes from --ticket or the --force reason.
lib 'change_seal "{\"kind\":\"asked\",\"project\":\"shop\"}"'
DEPLOYS_TICKET=OPS-9 lib 'change_seal "{\"kind\":\"approved\",\"project\":\"shop\",\"sha\":\"bbb222\",\"by\":\"dev-two\",\"approvals\":[{\"user\":\"dev-one\"}]}"'
DEPLOYS_FORCE_REASON="outage INC-5 at night" lib 'CHANGE_PROJECT=shop CHANGE_REPO=acme/shop; change_seal "{\"kind\":\"forced\",\"project\":\"shop\",\"sha\":\"aaa111\",\"by\":\"dev-one\",\"approvals\":[],\"reason\":\"outage INC-5 at night\"}"'
expect "seal: first line has no link" "$(head -n 1 "$tj" | jq -r '.prevHash // "none"')" "none"
expect "seal: second links the first" "$(sed -n 2p "$tj" | jq -r .prevHash)" "$(head -n 1 "$tj" | sha)"
expect "seal: ticket from --ticket" "$(sed -n 2p "$tj" | jq -r .ticket)" "OPS-9"
expect "seal: ticket from the reason, repo named" "$(sed -n 3p "$tj" | jq -c '[.ticket, .repo]')" '["INC-5","acme/shop"]'
json=""; out="$(lib 'json=1; x_change_main verify')"; rc=$?
expect "verify: holds" "$rc $(jq -c '[.lines, .linked, .broken]' <<<"$out")" '0 [3,2,[]]'
sed -i.bak '2s/dev-two/dev-six/' "$tj" && rm -f "$tj.bak"
lib 'x_change_main verify' >/dev/null; expect "verify: a changed line breaks it" "$?" "1"
sed -i.bak '2s/dev-six/dev-two/' "$tj" && rm -f "$tj.bak"

# breakglass and ack: the --force line is open, overdue after --hours 0, noted after ack.
b="$(lib 'json=1; x_change_main breakglass --hours 0')"; rc=$?
expect "breakglass: one open, overdue" "$rc $(jq -c '[length, .[0].project, .[0].overdue, .[0].ticket]' <<<"$b")" '1 [1,"shop",true,"INC-5"]'
id="$(jq -r '.[0].id' <<<"$b")"
lib 'x_change_main ack "$1" "Reviewed the hotfix with dev-two"' "$id" >/dev/null
b="$(lib 'json=1; x_change_main breakglass --hours 0')"; rc=$?
expect "breakglass: noted, nothing open" "$rc $(jq -c 'length' <<<"$b")" "0 0"
expect "breakglass --all: the note" "$(lib 'json=1; x_change_main breakglass --all' | jq -r '.[0].notes[0].note')" "Reviewed the hotfix with dev-two"
lib 'x_change_main ack 1-nothing "x"' >/dev/null 2>&1; expect "ack: unknown id refused" "$?" "1"
expect "ack: chain still holds" "$(lib 'json=1; x_change_main verify' | jq -c .broken)" "[]"

# sod: dev-one deployed their own commit with --force and nobody else; dev-two's deploy had dev-one's approval.
s="$(lib 'json=1; x_change_main sod')"
expect "sod: own commit alone" "$(jq -c '[.[] | [.by, .alone, .kind]]' <<<"$s")" '[["dev-one",true,"forced"]]'
expect "sod pure: approved by someone else is not alone" "$(lib 'change_sod_from "$1" "$2" | jq -c "[.[] | .alone]"' '[{"at":1,"kind":"approved","project":"shop","sha":"bbb222","by":"dev-two","approvals":[{"user":"dev-one"}]}]' '{"bbb222":["dev-two"]}')" "[false]"

# A merge commit: the pull request's authors and those of every commit since the project's deploy before count.
expect "sod: the commit, its pull request and all since the deploy before" "$(lib 'change_sod_authors acme/shop ccc333 bbb222')" '["dev-old","dev-pr","dev-two"]'
expect "sod: a commit without a linked account still reads its pull request" "$(lib 'change_sod_authors acme/shop ddd444')" '["dev-pr"]'
expect "sod ranges: the sha the project deployed before" \
  "$(lib 'change_sod_ranges_from "$1" 5' '[{"at":1,"kind":"approved","project":"shop","sha":"bbb222"},{"at":2,"kind":"approved","project":"blog","sha":"zzz999","repo":"acme/blog"},{"at":9,"kind":"forced","project":"shop","sha":"ccc333","repo":"acme/shop"}]')" \
  "$(printf 'acme/shop\tccc333\tbbb222')"

# tickets: grouped.
t="$(lib 'json=1; x_change_main tickets')"
expect "tickets: grouped" "$(jq -c 'keys' <<<"$t")" '["INC-5","OPS-9"]'

# The gate: requireTicket and cooldownMinutes from the team file (stubbed with a file in the working folder).
here="$PWD"
printf '{"requireTicket":true}' > "$tmp/deploy-center.json"
# The gates read the shared files only (identity_policy_files), so this stands in for them.
gate() { (cd "$tmp" && PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 TMPD="$tmp" bash -c '. "$1/deploys" 2>/dev/null; identity_policy_files() { jq -cs "map({config:.})" "$TMPD/deploy-center.json" "$TMPD/second.json" 2>/dev/null || true; }; set +e; '"$1" _ "$here") 2>&1; }
o="$(gate 'change_gate dev-one shop acme/shop aaa111; echo "passed $DEPLOYS_TICKET"' 2>&1)"
has "gate: no ticket refused" "$o" "needs a ticket"
o="$(gate 'change_gate dev-two shop acme/shop bbb222; echo "passed $DEPLOYS_TICKET"')"
has "gate: ticket in the commit" "$o" "passed OPS-77"
o="$(DEPLOYS_TICKET=OPS-1 gate 'change_gate dev-one shop acme/shop aaa111; echo passed')"
has "gate: --ticket" "$o" "passed"
printf '{"cooldownMinutes":30}' > "$tmp/deploy-center.json"
o="$(DEPLOYS_NOW="tue 10:10 2026-12-01" gate 'change_gate dev-one shop acme/shop aaa111; echo passed')"
has "gate: commit 10 min old, 30 asked" "$o" "cooldownMinutes"
o="$(DEPLOYS_NOW="tue 10:40 2026-12-01" gate 'change_gate dev-one shop acme/shop aaa111; echo passed')"
has "gate: 40 min later it passes" "$o" "passed"
o="$(DEPLOYS_NOW="tue 10:10 2026-12-01" DEPLOYS_FORCE_REASON="hotfix" gate 'change_gate dev-one shop acme/shop aaa111; echo passed')"
has "gate: --force goes past the cooldown" "$o" "passed"
# A second team file cannot switch a rule off.
printf '{"requireTicket":false,"cooldownMinutes":0,"projects":{"shop":{"requireTicket":false}}}' > "$tmp/second.json"
o="$(DEPLOYS_NOW="tue 10:10 2026-12-01" gate 'change_gate dev-one shop acme/shop aaa111; echo passed')"
has "gate: the other file keeps its cooldown" "$o" "cooldownMinutes"
printf '{"requireTicket":true}' > "$tmp/deploy-center.json"
o="$(gate 'change_gate dev-one shop acme/shop aaa111; echo passed')"
has "gate: the other file keeps its ticket" "$o" "needs a ticket"
rm -f "$tmp/deploy-center.json" "$tmp/second.json"
o="$(gate 'change_gate dev-one shop acme/shop aaa111; echo passed')"
expect "gate: no rule, no question" "$o" "passed"

# Rollbacks for the evidence: the deploy each undid, and how long it was out.
rb="$(printf '%s\n' '{"at":"2026-12-01T10:00:00Z","name":"shop","platform":"Vercel","result":"live"}' '{"at":"2026-12-01T10:25:00Z","name":"shop","platform":"Vercel","result":"rollback"}' '{"at":"2026-12-01T11:00:00Z","name":"blog","result":"rollback"}' \
  | DEPLOYS_LIB=1 bash -c '. ./deploys; change_rollbacks_from 0' | jq -c 'map([.project, .minutesOut])')"
expect "rollbacks: minutes out" "$rb" '[["shop",25],["blog",null]]'

[ "$fails" = 0 ]
