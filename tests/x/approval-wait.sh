#!/bin/bash
# deploys approval-wait: what waits for an approval too long, and the reminder (never without --yes, once per span).
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa
now="$(date +%s)"
ask() { jq -nc --arg p "$1" --arg s "$2" --argjson at "$((now - $3 * 3600))" '{at:$at, kind:"asked", project:$p, sha:$s, by:"dev-one"}'; }
{ ask web "$H" 30; ask web "$H" 2; ask api "$H" 1; ask docs "$H" 6; ask old "$H" 400; echo broken; ask moved bbbb 9; ask lost "$H" 8; } > "$DEPLOYS_CONFIG/team-journal.jsonl"
printf '%s\n' '#!/bin/bash' 'echo "$*" >> "$(dirname "$0")/sent"' > "$tmp/notify.sh"
out="$( export DEPLOYS_LIB=1 DEPLOYS_NOTIFY_SH="$tmp/notify.sh"; . ./deploys; set +e; json=1
  . lib/x-approval-wait.sh
  # team ask as it answers for each project; lost is one GitHub cannot be read for.
  team_ask() { case "$1" in lost) return 1 ;; docs) r=true ;; *) r=false ;; esac
    jq -nc --arg p "$1" --arg s "$H" --argjson r "$r" '{project:$p, sha:$s, need:2, have:[{user:"dev-two"}], ready:$r, approveUrl:"https://github.example/pull/7"}'; }
  x_approval_wait_main; echo "rc=$?"
  x_approval_wait_main --remind >/dev/null; [ -f "$tmp/sent" ] && echo "sent without --yes"
  x_approval_wait_main --remind --yes >/dev/null 2>&1; x_approval_wait_main --remind --yes >/dev/null 2>&1
  json=0; x_approval_wait_main --hours 4 )"
expect "the first ask counts; ready, moved on, young and old asks do not wait" "$(sed -n '/^\[/,/^\]/p' <<<"$out" | jq -c 'map([.project, .hours, .have, .error])')" '[["lost",8,null,"the approvals could not be read"],["web",30,["dev-two"],null]]'
has "exit 1 when something waits" "$out" "rc=1"
hasnt() { case "$2" in *"$3"*) fail "$1" "$2" ;; *) ok "$1" ;; esac; }
hasnt "nothing is sent without --yes" "$out" "sent without"
expect "--yes: one reminder, a second run sends none" "$(cat "$tmp/sent")" "--ask web"
has "in words" "$out" "web at aaaa111: 1 of 2 approval(s), asked 30 h ago  https://github.example/pull/7"
cli approval-wait --yes >/dev/null 2>&1; expect "--yes alone is a usage error" "$?" 2
rm "$DEPLOYS_CONFIG/team-journal.jsonl"; has "no team journal: nothing waits" "$(cli approval-wait)" "No deploy waits"
[ "$fails" = 0 ]
