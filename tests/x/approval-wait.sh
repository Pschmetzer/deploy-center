#!/bin/bash
# deploys approval-wait: what waits for an approval too long, and the reminder (never without --yes, once per span).
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa
now="$(date +%s)"
ask() { jq -nc --arg p "$1" --arg s "$2" --argjson at "$((now - $3 * 3600))" '{at:$at, kind:"asked", project:$p, sha:$s, by:"dev-one"}'; }
{ ask web "$H" 30; ask web "$H" 2; ask api "$H" 1; ask docs "$H" 6; ask old "$H" 400; echo broken; ask moved bbbb 9; ask lost "$H" 8; } > "$DEPLOYS_CONFIG/team-journal.jsonl"
printf '%s\n' '#!/bin/bash' 'echo "$DEPLOYS_ASK_SHA" >> "$(dirname "$0")/shas"; [ -z "${GONE:-}" ] || exit 3; echo "$*" >> "$(dirname "$0")/sent"' > "$tmp/notify.sh"
out="$( export DEPLOYS_LIB=1 DEPLOYS_NOTIFY_SH="$tmp/notify.sh"; . ./deploys; set +e; json=1
  . lib/x-approval-wait.sh
  # team ask as it answers for each project; lost is one GitHub cannot be read for.
  team_ask() { case "$1" in lost) return 1 ;; docs) r=true ;; *) r=false ;; esac
    jq -nc --arg p "$1" --arg s "$H" --argjson r "$r" '{project:$p, sha:$s, need:2, have:[{user:"dev-two"}], ready:$r, approveUrl:"https://github.example/pull/7"}'; }
  x_approval_wait_main; echo "rc=$?"
  x_approval_wait_main --remind >/dev/null; [ -f "$tmp/sent" ] && echo "sent without --yes"
  GONE=1; export GONE; x_approval_wait_main --remind --yes 2>&1 >/dev/null | sed 's/^/gone: /'; unset GONE; [ -e "$DEPLOYS_CONFIG/approval-reminded.json" ] && echo "remembered without a post"
  mkdir -p "$DEPLOYS_CONFIG/locks/approval-wait"; echo "$PPID" > "$DEPLOYS_CONFIG/locks/approval-wait/pid"; ( x_approval_wait_main --remind --yes ) 2>&1 | grep -c 'Another deploys approval-wait' | sed 's/^/busy=/'; rm -rf "$DEPLOYS_CONFIG/locks/approval-wait"
  x_approval_wait_main --remind --yes >/dev/null 2>&1; x_approval_wait_main --remind --yes >/dev/null 2>&1
  json=0; x_approval_wait_main --hours 4 )"
expect "the first ask counts; ready, moved on, young and old asks do not wait" "$(sed -n '/^\[/,/^\]/p' <<<"$out" | jq -c 'map([.project, .hours, .have, .error])')" '[["lost",8,null,"the approvals could not be read"],["web",30,["dev-two"],null]]'
has "exit 1 when something waits" "$out" "rc=1"
hasnt() { case "$2" in *"$3"*) fail "$1" "$2" ;; *) ok "$1" ;; esac; }
hasnt "nothing is sent without --yes" "$out" "sent without"
expect "--yes: one reminder, a second run sends none" "$(cat "$tmp/sent")" "--ask web"
has "approved or moved on meanwhile: said, not remembered as sent" "$out" "gone: web does not wait at aaaa111 any more"
hasnt "and the next run may remind" "$out" "remembered without a post"
has "a second run at the same time sends nothing" "$out" "busy=1"
expect "the reminder is for the commit that waits" "$(sort -u "$tmp/shas")" "$H"
has "in words" "$out" "web at aaaa111: 1 of 2 approval(s), asked 30 h ago  https://github.example/pull/7"
# The exit code of a sending run: 0 once the reminders are out, 1 only when one could not be sent.
sendrc() ( export DEPLOYS_LIB=1 DEPLOYS_NOTIFY_SH="$1"; . ./deploys; set +e; . lib/x-approval-wait.sh
  team_ask() { jq -nc --arg p "$1" --arg s "$H" '{project:$p, sha:$s, need:2, have:[], ready:false}'; }
  rm -f "$DEPLOYS_CONFIG/approval-reminded.json"; x_approval_wait_main --remind --yes >/dev/null 2>&1; echo $? )
expect "--yes: reminders sent is 0 though approvals are open" "$(sendrc "$tmp/notify.sh")" "0"
printf '#!/bin/bash\nexit 1\n' > "$tmp/broken.sh"
expect "--yes: a reminder that cannot be sent is 1" "$(sendrc "$tmp/broken.sh")" "1"
cli approval-wait --yes >/dev/null 2>&1; expect "--yes alone is a usage error" "$?" 2
rm "$DEPLOYS_CONFIG/team-journal.jsonl"; has "no team journal: nothing waits" "$(cli approval-wait)" "No deploy waits"
[ "$fails" = 0 ]
