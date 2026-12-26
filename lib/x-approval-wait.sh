# shellcheck shell=bash
# lib/x-approval-wait.sh — `deploys approval-wait`: production deploys whose approval (docs/TEAM.md, the two-person rule)
# was asked for a while ago and is still missing, and a reminder to the people who can give it.
#
#   deploys approval-wait [--hours 4] [--json]     what waits longer than that, and for whom; exit 1 when there is any
#   deploys approval-wait --remind [--hours 4]     the same, and what a reminder would send
#   deploys approval-wait --remind --yes           asks again in the team chat (integrations/notify/notify.sh --ask), at most
#                                                  once per project, commit and span of --hours. Exit 1 then only when a
#                                                  reminder could not be sent
#
# "Asked" is the first `deploys team ask` of the project's newest asked commit in the team journal (at most 14 days old). A
# commit that is no longer the head of the branch, or that has its approvals, does not wait. The approvals are read from
# GitHub as team ask does; nothing is written to the team journal and nothing is deployed. Sourced by deploys; uses
# TEAM_JOURNAL, team_ask, team_now, CONFIG_DIR, require_write, atomic_write, job_lock, die, die_usage, json.
# x-command: approval-wait | deploys that wait for an approval longer than some hours, and a reminder in the team chat (only with --remind --yes) | deploys approval-wait [--hours 4] [--remind [--yes]] [--json]

# aw_asked <now>: stdin is the team journal. [{project, sha, at}] the first ask of each project's newest asked commit. Pure.
aw_asked() {
  jq -cRs --argjson now "$1" '[split("\n")[] | fromjson? | objects | select(.kind == "asked" and (.at | type) == "number" and (.sha | type) == "string"
      and (.project | type) == "string" and .at > $now - 14 * 86400 and .at <= $now)]
    | group_by(.project) | map(sort_by(.at) | (last.sha) as $s | {project:.[0].project, sha:$s, at:([.[] | select(.sha == $s) | .at] | min)})'
}

# aw_notify <project> <commit>: the reminder itself, for that commit only; 3 when it does not wait any more (nothing posted). DEPLOYS_NOTIFY_SH stands in for notify.sh in tests.
aw_notify() {
  local n="$LIB_DIR/../integrations/notify/notify.sh"
  [ "${DEPLOYS_TESTING:-}" != 1 ] || n="${DEPLOYS_NOTIFY_SH:-$n}"
  [ -f "$n" ] || { echo "integrations/notify/notify.sh is not next to deploys." >&2; return 1; }
  DEPLOYS="$SELF" DEPLOYS_ASK_SHA="$2" bash "$n" --ask "$1" >/dev/null </dev/null
}

x_approval_wait_main() {
  local hours=4 remind=0 yes=0 now asked p sha at a rows='[]' f seen='{}' key failed=0 rc lock="$CONFIG_DIR/locks/approval-wait" usage="Usage: deploys approval-wait [--hours 4] [--remind [--yes]] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --hours) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--hours takes a number of hours, 1 or more"; hours="$2"; shift ;;
      --remind) remind=1 ;;
      --yes) yes=1 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  [ "$yes" = 0 ] || [ "$remind" = 1 ] || die_usage "$usage"
  if [ "$yes" = 1 ]; then
    require_write "approval-wait"
    # One run at a time from reading what was sent to writing it down: two would remind twice.
    mkdir -p "$CONFIG_DIR/locks"; job_lock "$lock" || die "Another deploys approval-wait is sending reminders right now; nothing was sent."
    trap_fn job_unlock "$lock"
  fi
  now="$(team_now)"
  asked='[]'; [ ! -s "$TEAM_JOURNAL" ] || asked="$(aw_asked "$now" < "$TEAM_JOURNAL")" || die "The team journal could not be read ($TEAM_JOURNAL)."
  while IFS=$'\t' read -r p sha at; do
    [ -n "$p" ] || continue
    # In a subshell: team_ask ends the command when GitHub or the config cannot be read; here that is one line more.
    if ! a="$(team_ask "$p" json --no-journal 2>/dev/null </dev/null)" || [ -z "$a" ]; then
      rows="$(jq -c --arg p "$p" --arg s "$sha" --argjson h "$(( (now - at) / 3600 ))" '. + [{project:$p, sha:$s, hours:$h, error:"the approvals could not be read"}]' <<<"$rows")"; continue
    fi
    rows="$(jq -c --arg s "$sha" --argjson h "$(( (now - at) / 3600 ))" --argjson rows "$rows" '. as $a
      | $rows + (if $a.ready or $a.sha != $s then [] else [{project:$a.project, sha:$s, hours:$h, need:$a.need, have:[($a.have // [])[].user], url:$a.approveUrl,
          missing:(($a.groups.missing // []) | map(tostring))}] end)' <<<"$a")"
  done < <(jq -r --argjson now "$now" --argjson h "$hours" '.[] | select($now - .at >= $h * 3600) | "\(.project)\t\(.sha)\t\(.at)"' <<<"$asked")
  if [ "$remind" = 1 ]; then
    f="$CONFIG_DIR/approval-reminded.json"
    if [ -s "$f" ]; then seen="$(jq -c 'if type == "object" then . else error end' "$f" 2>/dev/null)" || die "$f could not be read; it was left as it is (fix or remove it)."; fi
    rows="$(jq -c --argjson s "$seen" --argjson now "$now" --argjson h "$hours" 'map(. + {remind:(.error == null and ($now - ($s["\(.project)@\(.sha)"] // 0)) >= $h * 3600)})' <<<"$rows")"
  fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$rows"
  else jq -r --argjson h "$hours" 'if length == 0 then "No deploy waits for an approval longer than \($h) h." else .[]
      | "\(.project) at \(.sha[0:7]): " + (if .error then .error else "\(.have | length) of \(.need) approval(s), asked \(.hours) h ago"
        + (if (.missing | length) > 0 then ", still open: \(.missing | join(", "))" else "" end) + (if .url then "  \(.url)" else "" end) end) end' <<<"$rows"; fi
  if [ "$remind" = 1 ]; then
    if [ "$yes" = 0 ]; then
      [ "${json:-0}" = 1 ] || [ "$(jq 'any(.[]; .remind)' <<<"$rows")" = false ] || echo "Remind the team: deploys approval-wait --remind --yes  (posts each once in $hours h)"
    else
      while IFS=$'\t' read -r p sha; do
        [ -n "$p" ] || continue
        key="$p@$sha"
        rc=0; aw_notify "$p" "$sha" || rc=$?
        if [ "$rc" = 0 ]; then
          # Written after each one: a run that stops here does not remind twice. Older than a month goes.
          seen="$(jq -c --arg k "$key" --argjson now "$now" 'with_entries(select((.value | type) == "number" and .value > $now - 30 * 86400)) + {($k): $now}' <<<"$seen")"
          printf '%s\n' "$seen" | atomic_write "$f" || die "Could not write $f"
          echo "Reminded the team of $p." >&2
        elif [ "$rc" = 3 ]; then echo "$p does not wait at ${sha:0:7} any more: nothing was sent." >&2
        else echo "The reminder for $p could not be sent." >&2; failed=1; fi
      done < <(jq -r '.[] | select(.remind) | "\(.project)\t\(.sha)"' <<<"$rows")
    fi
  fi
  if [ "$yes" = 1 ]; then
    job_unlock "$lock"
    # A sending run (a cron job) fails only when a reminder could not go out, not because approvals are still open.
    # A project whose approvals could not be read got none.
    [ "$failed" = 0 ] && [ "$(jq 'any(.[]; .error)' <<<"$rows")" = false ]
    return
  fi
  [ "$(jq length <<<"$rows")" = 0 ]
}
