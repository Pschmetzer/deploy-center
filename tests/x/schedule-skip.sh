#!/bin/bash
# deploys schedule skip-next (lib/schedule.sh): the daily deploy leaves out days without being turned off.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOW="fri 10:00 2026-12-11"
# a stand-in launchctl: schedule off must not reach the real launchd of the macOS runner
mkdir -p "$tmp/lc"; printf '#!/bin/bash\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"; export PATH="$tmp/lc:$PATH"
cli schedule skip-next >/dev/null 2>&1; expect "no daily deploy: nothing to skip, exit 1" "$?" "1"
echo '{"daily":{"at":"09:00","args":["--when-green"]}}' > "$DEPLOYS_CONFIG/schedule.json"
has "09:00 is over today: tomorrow is skipped" "$(cli schedule skip-next)" "skips 2026-12-12."
expect "stored" "$(jq -c .dates "$DEPLOYS_CONFIG/schedule-skip.json")" '["2026-12-12"]'
has "status names it" "$(cli schedule status)" "skips 2026-12-12"
expect "status --json" "$(cli schedule status --json | jq -c .skipped)" '["2026-12-12"]'
echo '{"daily":{"at":"18:00","args":[],"weekdays":true}}' > "$DEPLOYS_CONFIG/schedule.json"
cli schedule skip-clear >/dev/null
has "18:00 is still to come: today, then Monday and Tuesday (weekdays)" "$(cli schedule skip-next --days 3)" "skips 2026-12-11, 2026-12-14, 2026-12-15."
cli schedule skip-next --days 0 >/dev/null 2>&1; expect "--days 0: exit 1" "$?" "2"
cp "$DEPLOYS_CONFIG/schedule.json" "$tmp/sched.keep"
echo '{"named":{"night":{"at":"03:00","args":[]},"noon":{"at":"12:00","args":[]}}}' > "$DEPLOYS_CONFIG/schedule.json"; cli schedule skip-clear >/dev/null
has "named daily deploys only: the next day any of them runs" "$(cli schedule skip-next)" "skips 2026-12-11."
cp "$tmp/sched.keep" "$DEPLOYS_CONFIG/schedule.json"; cli schedule skip-clear >/dev/null; cli schedule skip-next --days 3 >/dev/null
# env, not `XPC_SERVICE_NAME=x cli`: the bash 3.2 of a Mac hands on the value macOS set.
# the run of the job on a skipped day starts nothing and says so
out="$(DEPLOYS_LOG_ROTATE=1 cli deploy-changed --yes 2>&1)"; rc=$?
has "the job's run on a skipped day stops" "$out" "skips today (2026-12-11)"
expect "without an error" "$rc" "0"
has "the journal says so" "$(tail -n 1 "$DEPLOYS_JOURNAL")" "skipped 2026-12-11"
out="$(env XPC_SERVICE_NAME=app.deploycenter.daily bash ./deploys deploy-changed --yes 2>&1)"
has "launchd's run too" "$out" "skips today"
out="$(cli deploy-changed --yes 2>&1)"
case "$out" in *"skips today"*) fail "a run by hand is not skipped" "$out" ;; *) ok "a run by hand is not skipped" ;; esac
out="$(env XPC_SERVICE_NAME=app.deploycenter.guard bash ./deploys deploy-changed --yes 2>&1)"
case "$out" in *"skips today"*) fail "another job is not skipped" "$out" ;; *) ok "another job is not skipped" ;; esac
out="$(DEPLOYS_LOG_ROTATE=1 cli deploy-changed 2>&1)"
case "$out" in *"skips today"*) fail "without --yes nothing is skipped (it starts nothing anyway)" "$out" ;; *) ok "without --yes nothing is skipped (it starts nothing anyway)" ;; esac
# the next day the old date counts as nothing
export DEPLOYS_NOW="sat 10:00 2026-12-12"
expect "a past date is not listed" "$(cli schedule status --json | jq -c .skipped)" '["2026-12-14","2026-12-15"]'
has "skip-clear" "$(cli schedule skip-clear)" "No day is skipped."
# skip <date>...: fixed days (IDEEN-21-cli-b #4)
has "skip two dates" "$(cli schedule skip 2026-12-24 2026-12-31)" "skips 2026-12-24, 2026-12-31"
expect "stored" "$(jq -c .dates "$DEPLOYS_CONFIG/schedule-skip.json")" '["2026-12-24","2026-12-31"]'
expect "status names them" "$(cli schedule status --json | jq -c .skipped)" '["2026-12-24","2026-12-31"]'
has "undo one" "$(cli schedule skip 2026-12-24 --undo)" "Not skipped any more: 2026-12-24"
expect "the other stays" "$(jq -c .dates "$DEPLOYS_CONFIG/schedule-skip.json")" '["2026-12-31"]'
cli schedule skip 2026-12-01 >/dev/null 2>&1; expect "a day that is over: exit 1" "$?" "1"
out="$(cli schedule skip 2026-12-24)"; [[ "$out" != *"interval deploy"* ]] && ok "no interval note without one" || fail "no interval note without one" "$out"
echo '{"minutes":30,"args":[]}' > "$DEPLOYS_CONFIG/schedule-every.json"
has "the interval deploy skips the days too, and skip says so" "$(cli schedule skip 2026-12-25)" "skips these days too"
# [dc-task:3309686211] skip-next works with the interval deploy alone: today and the following days
cli schedule skip-clear >/dev/null; rm -f "$DEPLOYS_CONFIG/schedule.json"
has "interval only: skip-next skips the next days from today" "$(cli schedule skip-next --days 2)" "skips 2026-12-12, 2026-12-13."
rm -f "$DEPLOYS_CONFIG/schedule-every.json"; cli schedule skip-clear >/dev/null
# daily replaces interval only once its own job is there: a launchctl that refuses must not leave neither
mkdir -p "$tmp/bad"; printf '#!/bin/bash\n[ "$1" = bootstrap ] || [ "$1" = load ] && exit 1\nexit 0\n' > "$tmp/bad/launchctl"; chmod +x "$tmp/bad/launchctl"
echo '{"minutes":30,"args":[]}' > "$DEPLOYS_CONFIG/schedule-every.json"
DEPLOYS_LAUNCH_DIR="$tmp/agents" PATH="$tmp/bad:$PATH" cli schedule daily 04:00 >/dev/null 2>&1
[ -f "$DEPLOYS_CONFIG/schedule-every.json" ] && ok "a daily job that does not load keeps the interval one" || fail "a daily job that does not load keeps the interval one" "removed"
rm -f "$DEPLOYS_CONFIG/schedule-every.json"; echo '{"daily":{"at":"09:00","args":["--when-green"]}}' > "$DEPLOYS_CONFIG/schedule.json"
cli schedule skip 2026-02-30 >/dev/null 2>&1; expect "no such date: exit 1" "$?" "1"
cli schedule skip >/dev/null 2>&1; expect "no date: a usage error" "$?" "2"
cli schedule skip-clear >/dev/null
cli schedule off >/dev/null 2>&1
[ ! -e "$DEPLOYS_CONFIG/schedule-skip.json" ] && ok "off removes the skipped days" || fail "off removes the skipped days" "still there"
exit "$fails"
