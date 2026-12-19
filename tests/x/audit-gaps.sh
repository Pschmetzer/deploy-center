#!/bin/bash
# deploys audit gaps (lib/x-audit.sh, IDEEN-74 304, 305): production deploys of projects that need approvals with no
# approval near them in the team journal. Made-up projects and people, no network; the app's rule is ios/App/ApprovalGaps.swift.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NO_GITHUB=1
now="$(date +%s)"
iso() { jq -rn --argjson t "$1" '$t | todate'; }
jline() {  # jline <seconds ago> <name> <result> [by]
  jq -nc --arg at "$(iso $((now - $1)))" --arg n "$2" --arg r "$3" --arg by "${4:-}" \
    '{at:$at, platform:"Vercel", name:$n, result:$r, seconds:null, detail:""} + (if $by == "" then {} else {by:$by} end)' >> "$DEPLOYS_JOURNAL"
}
tline() {  # tline <seconds ago> <kind> <project> [reason]
  jq -nc --argjson at "$((now - $1))" --arg k "$2" --arg p "$3" --arg why "${4:-}" \
    '{at:$at, kind:$k, project:$p, platform:"vercel", sha:"3f2a9c1", by:"dev-one", need:1, approvals:(if $k == "approved" then [{user:"dev-two", via:"review"}] else [] end)}
     + (if $why == "" then {} else {reason:$why} end)' >> "$DEPLOYS_CONFIG/team-journal.jsonl"
}

# No project needs approvals: nothing can be outside the rule.
jline 600 shop live dev-one
has "no rule: said so" "$(cli audit gaps)" "No project needs approvals"
cli audit gaps >/dev/null; expect "no rule: exit 0" "$?" "0"

printf '{"projects":{"shop":{"approvals":1},"blog":{"approvals":0},"admin":{"approvals":2,"ignored":true}}}' > "$DEPLOYS_CONFIG/overrides.json"
: > "$DEPLOYS_JOURNAL"
jline 7200 shop live dev-one        # approved 1 minute before: fine
tline 7260 approved shop
jline 5400 shop live dev-one        # approved 20 minutes before: too long ago, a gap
tline 6600 approved shop
jline 3600 shop forced dev-two      # --force 2 minutes before: listed apart
tline 3720 forced shop "hotfix for the checkout"
jline 1800 blog live                # blog needs none
jline 1200 shop preview dev-one     # a preview is not production
jline 900 shop failed dev-one       # nothing went live
jline 600 admin live                # ignored
jline 300 shop live                 # approved 4 minutes after (gh was slow): fine
tline 60 approved shop
jline 2400 shop live                # nothing near it: a gap
j="$(cli audit gaps --json)"; rc=$?
expect "json: exit 1 with a gap" "$rc" "1"
expect "json: projects" "$(jq -c .projects <<<"$j")" '["shop"]'
expect "json: counts" "$(jq -c '[.checked, .gaps, .forced]' <<<"$j")" '[5,2,1]'
expect "json: rows" "$(jq -c '[.rows[] | [.kind, .by, .need]]' <<<"$j")" '[["gap","dev-one",1],["forced","dev-two",1],["gap","",1]]'
expect "json: the reason of the --force" "$(jq -r '.rows[1].detail' <<<"$j")" "hotfix for the checkout"
expect "--exit-zero" "$(cli audit gaps --exit-zero >/dev/null; echo $?)" "0"
t="$(cli audit gaps)"
has "text: heading" "$t" "Production deploys of shop from"
has "text: a gap" "$t" "NO APPROVAL"
has "text: the --force with its reason" "$t" "(hotfix for the checkout)"
has "text: counts" "$t" "2 without an approval, 1 with --force"
expect "--project blog: none checked" "$(cli audit gaps --project blog --json | jq -c '[.checked, .gaps]')" '[0,0]'
expect "--days 1 --since: a later start" "$(cli audit gaps --since "$(date -u +%Y-%m-%d)" --json --exit-zero | jq '.checked <= 5')" "true"
cli audit gaps --days x >/dev/null 2>&1; expect "--days x: exit 2" "$?" "2"
cli audit gaps --nope >/dev/null 2>&1; expect "an unknown option: exit 2" "$?" "2"

# A key someone typed into a --force reason is masked, as in `audit list`.
tline 30 forced shop "token ghp_abcdefghijklmnopqrstuvwxyz0123456789 leaked"
jline 20 shop live
expect "a key in a reason is masked" "$(cli audit gaps --json --exit-zero | jq -r '.rows[-1].detail' | grep -c ghp_abcdefghijklmnop)" "0"

# An imported iPhone log: its deploy.started counts like a deploy from this Mac.
mkdir -p "$DEPLOYS_CONFIG/audit"; chmod 700 "$DEPLOYS_CONFIG/audit"
jq -nc --arg at "$(iso $((now - 4800)))" '{at:$at, event:"deploy.started", name:"shop", platform:"Vercel", by:"dev-three", source:"iphone"}' > "$DEPLOYS_CONFIG/audit/phone.jsonl"
expect "an iPhone deploy without approval" "$(cli audit gaps --json --exit-zero | jq -c '[.rows[] | select(.source == "iphone") | .by, .kind]')" '["dev-three","gap"]'
has "completion: the words after audit" "$(cli completion bash)" "summary gaps approvals retention"
exit "$fails"
