#!/bin/bash
# "<name> is being started already (try again in N s)" (start_lock) is no build failure: journaled as skipped, counted as
# skipped by deploy-changed, and not in `deploys failing`. A made-up platform, no network.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
team_gate_any() { printf "%s" "${4:-}"; }   # "fakep" lives in this shell only; the team rules have a test of their own
ship_for() { :; }; hook_run() { echo "hook $1" >> "$tmp/hooks"; }
fakep_deploy_json() { local l; l="$(start_lock "fakep-$1")" || exit 1; echo '{"id":"d1","state":"QUEUED"}'; }
out="$(deploy_one fakep shop "" 2>/dev/null)"; rc=$?
expect "the first start goes" "$rc:$(jq -r .id <<<"$out")" "0:d1"
: > "$tmp/hooks"
out="$(deploy_one fakep shop "" 2>"$tmp/err")"; rc=$?
expect "a second start within the minute: exit 75, not 1" "$rc" "75"
has "it still says why" "$(cat "$tmp/err")" "is being started already (try again in"
expect "the journal says skipped, not failed" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.result')" "skipped"
has "and why" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.detail')" "fakep-shop is being started already (not a build failure)"
expect "no on-failure hook for a skip" "$(grep -c 'on-failure' "$tmp/hooks")" "0"
expect "the mark is used up" "$(start_busy_is && echo left || echo gone)" "gone"
expect "deploys failing does not count it" "$(failing_from "$(date +%s)" < "$DEPLOYS_JOURNAL" | jq -r .failing)" "0"
# A start that really fails is still a failure.
fakep_deploy_json() { echo "boom" >&2; exit 1; }
deploy_one fakep blog "" >/dev/null 2>&1; rc=$?
expect "a real failure: exit 1 and journaled as failed" "$rc:$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.result')" "1:failed"
expect "and the on-failure hook runs" "$(grep -c 'on-failure' "$tmp/hooks")" "1"
# A mark left from another run long ago (same process id) is not this start's.
start_busy_mark "old"; touch -t 202001010000 "$(start_busy_file)"
journal_start_failed fakep blog "deploy: the start failed"; rc=$?
expect "an old mark: still failed" "$rc:$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.result')" "1:failed"
expect "and the old mark is gone" "$([ -f "$(start_busy_file)" ] && echo left || echo gone)" "gone"
exit "$fails"
