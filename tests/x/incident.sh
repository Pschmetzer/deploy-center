#!/bin/bash
# deploys incident (lib/x-incident.sh): shows the plan, acts only with --yes (stand-in rollback and note).
. "$(dirname "$0")/lib.sh"
set +e
o="$(cli incident start "site is down" --rollback shop)"
has "plan: freeze" "$o" 'deploys freeze add daily 00:00 --reason "incident: site is down"'
has "plan: rollback" "$o" "deploys rollback shop --yes"
has "plan: nothing done" "$o" "Nothing was done."
expect "no window.json without --yes" "$(ls "$DEPLOYS_CONFIG" | grep -c window.json)" "0"
expect "no template without --yes" "$(ls "$DEPLOYS_CONFIG" | grep -c incidents)" "0"
# --yes: freeze and template (no rollback project: a rollback would need a real host)
o="$(cli incident start "db migration broke login" --yes)"; rc=$?
expect "--yes: exit 0" "$rc" "0"
expect "--yes: every day closed" "$(jq -c '.deny[0] | [.days, .from, .reason]' "$DEPLOYS_CONFIG/window.json")" '[null,"00:00","incident: db migration broke login"]'
f="$(ls "$DEPLOYS_CONFIG"/incidents/*-db-migration-broke-login.md)"
has "template" "$(cat "$f")" "# Postmortem: db migration broke login"
has "template: sections" "$(cat "$f")" "## Root cause"
cli incident end >/dev/null; expect "end without --yes keeps the rule" "$(jq '.deny | length' "$DEPLOYS_CONFIG/window.json")" "1"
cli incident end --yes >/dev/null; expect "end --yes removes it" "$(jq '.deny | length' "$DEPLOYS_CONFIG/window.json")" "0"
cli incident start >/dev/null 2>&1; expect "no text: exit 2" "$?" "2"
cli incident start "x" --rollback "a b" >/dev/null 2>&1; expect "a bad project: exit 2" "$?" "2"
mkdir -p "$tmp/ro"; : > "$tmp/ro/readonly"
has "observers are refused" "$(DEPLOYS_CONFIG="$tmp/ro" cli incident start "x" --yes 2>&1)" "Observer mode"
exit "$fails"
