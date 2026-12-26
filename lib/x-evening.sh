# shellcheck shell=bash
# lib/x-evening.sh — `deploys evening`: the figures of the day, as a few lines, a saved report and one notification.
#
#   deploys evening [--hours N] [--json] [--no-notify] [--no-file] [--offline]
#   deploys evening last [--json]                                 the newest saved report (what the app shows)
#   deploys evening schedule on [HH:MM] | off | status [--json]   (launchd, 20:00 by default; off until turned on)
#
# The day is since local midnight (--hours N: the last N hours instead). The figures come from what this Mac already
# has: the journal (went live, failed), prs-state.json of `deploys prs` (merged by Deploy Center, per owner),
# autofix.json (fix pull requests of the autofix routine that were merged), and, unless --offline, two reads:
# `deploys merges --days 1` (every pull request merged today per GitHub owner; the local day; with --hours N the
# same hours as the rest of the report) and
# `deploys prs` (your pull requests still open). Reads only; starts, merges and deploys nothing.
# The report goes to $CONFIG_DIR/evening/<date>.json and .txt (the newest 30 days are kept) and one line to af_notify.
# Sourced by deploys; uses journal_file, prs_state, af_state, af_notify, job_on, job_off, job_plist, atomic_write,
# log_rotate, require_write, SELF, die and json from there.
# x-command: evening | the figures of the day: PRs merged per owner, live, failed, fixed by autofix, still open (a notification) | deploys evening [--hours N] [--json] [--offline] | last | schedule on [HH:MM]|off|status
EVENING_LABEL="app.deploycenter.evening"
EVENING_KEEP=30

# evening_from <now> <since> <prs state JSON> <autofix state JSON> <merges JSON or null> <open count or null>;
# stdin: the journal. Prints the report as one JSON object. Pure, so the tests feed it directly.
evening_from() {
  jq -cRs --argjson now "$1" --argjson since "$2" --slurpfile prs <(printf '%s' "$3") --argjson af "$4" --argjson gh "$5" --argjson open "$6" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
    def prmerge: .platform == "github" and ((.name // "") | tostring | contains("#"));
    def started: .followUp != true and ((.result == "live" and (.platform | IN("cli", "claude", "disk") | not)) or (.result == "other" and ((.detail // "") | tostring | test("^Started"))));
    [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t >= $since and .t <= $now) ] as $l
    | [($prs[0].events // [])[] | select(type == "object" and .kind == "merge" and .result == "merged" and (.at // 0) >= $since and (.at // 0) <= $now)
        | {repo: (.repo // "" | clean), pr: (.pr // null)}] | unique_by(.repo + "#" + (.pr | tostring)) as $dc
    | ($dc | map(.repo | split("/")[0] | select(length > 0)) | group_by(.) | map({owner: .[0], merged: length})) as $dcOwners
    | {since: ($since | todate), until: ($now | todate),
       merged: (if $gh != null and ($gh.today.total // null) != null
                then {total: $gh.today.total, source: "github", day: $gh.today.date,
                      owners: [$gh.today.owners[]? | select((.merged // 0) > 0) | {owner, merged}] | sort_by(-.merged),
                      byDeployCenter: ($dc | length)}
                else {total: ($dc | length), source: "deploy-center", day: null, owners: ($dcOwners | sort_by(-.merged)),
                      byDeployCenter: ($dc | length)} end),
       live: ($l | map(select(started)) | map({name: (.name // "" | clean), platform: (.platform // "" | clean)}) | unique),
       failed: ($l | map(select(.result == "failed" and (prmerge | not))) | sort_by(-.t)
         | map({name: (.name // "" | clean), platform: (.platform // "" | clean), detail: ((.detail // "") | clean)}) | unique_by(.name + .platform)),
       autofixed: [($af.fires // [])[] | select(type == "object" and .prState == "merged")
         | select(((.mergedSeenAt // .at // 0) >= $since) and ((.mergedSeenAt // .at // 0) <= $now))
         | {project: (.project // "" | clean), pr: (.prNumber // .pr // null)}] | unique_by(.project + "#" + (.pr | tostring)),
       open: $open}'
}

# evening_text: stdin is evening JSON; the lines of the report.
evening_text() {
  local j; j="$(cat)"
  jq -r '
    def owners: if (.merged.owners | length) > 0 then " (" + ([.merged.owners[] | "\(.owner) \(.merged)"] | join(", ")) + ")" else "" end;
    "Deploy Center, the day so far (\(.since[0:16] | sub("T"; " ")) to \(.until[0:16] | sub("T"; " ")) UTC)",
    "  PRs merged: \(.merged.total)\(owners)\(if .merged.source == "github" then " — GitHub, \(if .merged.day then "day \(.merged.day)" else "these hours" end); \(.merged.byDeployCenter) by Deploy Center" else " — merged by Deploy Center" end)",
    "  Went live: \(.live | length)\(if (.live | length) > 0 then " (\(.live | map(.name) | join(", ")))" else "" end)",
    "  Failed: \(.failed | length)", (.failed[] | "    \(.name) (\(.platform)): \(.detail)"),
    "  Fixed by autofix: \(.autofixed | length)\(if (.autofixed | length) > 0 then " (\(.autofixed | map(.project) | unique | join(", ")))" else "" end)",
    "  Still open: \(if .open == null then "not read (offline, or GitHub could not be asked)" else "\(.open) pull requests" end)"' <<<"$j"
  ! declare -F perfout_day >/dev/null || perfout_day <<<"$j"
}

# evening_line: stdin is evening JSON; the one line of the notification.
evening_line() {
  jq -r '"\(.merged.total) PRs merged, \(.live | length) live, \(.failed | length) failed, \(.autofixed | length) fixed by autofix"
    + (if .open == null then "" else ", \(.open) open" end)'
}

evening_dir() { echo "$CONFIG_DIR/evening"; }

evening_schedule() {
  case "${1:-status}" in
    on)
      local at="${2:-20:00}"
      case "$at" in [0-2][0-9]:[0-5][0-9]) [ "$((10#${at%%:*}))" -le 23 ] || die "The time is HH:MM, 00:00 to 23:59." ;; *) die "The time is HH:MM, 00:00 to 23:59." ;; esac
      require_write "evening schedule"
      job_on "$EVENING_LABEL" "@$at" DeployCenter-evening evening
      echo "The evening report runs every day at $at (file: $(evening_dir)/<date>.txt)." ;;
    off) job_off "$EVENING_LABEL"; echo "The evening report no longer runs by itself." ;;
    status)
      local on=false at=null p; p="$(job_plist "$EVENING_LABEL")"
      [ -f "$p" ] && { ! command -v launchctl >/dev/null 2>&1 || launchctl print "gui/$(id -u)/$EVENING_LABEL" >/dev/null 2>&1; } && on=true
      [ -f "$p" ] && at="$(sed -n 's|.*<key>Hour</key><integer>\([0-9]*\)</integer><key>Minute</key><integer>\([0-9]*\)</integer>.*|\1 \2|p' "$p" | head -n 1 | awk '{printf "\"%02d:%02d\"", $1, $2}')"
      [ -n "$at" ] || at=null
      if [ "${json:-0}" = 1 ]; then jq -n --argjson on "$on" --argjson at "$at" '{scheduled:$on, at:$at}'
      elif [ "$on" = true ]; then echo "on, every day at $(echo "$at" | tr -d '"')"; else echo off; fi ;;
    *) die "Usage: deploys evening schedule on [HH:MM] | off | status [--json]" ;;
  esac
}

# evening_last: the newest saved report, or exit 1 when there is none.
evening_last() {
  local f; f="$(printf '%s\n' "$(evening_dir)"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].json | sort -r | head -n 1)"
  [ -f "$f" ] || { echo "No evening report yet. Make one: deploys evening" >&2; return 1; }
  if [ "${json:-0}" = 1 ]; then jq . "$f"; else evening_text < "$f"; fi
}

x_evening_main() {
  local hours="" notify=1 file=1 offline=0 now since gh="null" open="null" out txt d f
  case "${1:-}" in
    schedule) shift; evening_schedule "$@"; return ;;
    last) shift; [ "${1:-}" != --json ] || json=1; evening_last; return ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --hours) case "${2:-}" in ''|*[!0-9]*|0|????*) die_usage "--hours takes a number of hours, 1 to 999" ;; esac; hours="$2"; shift ;;
      --no-notify) notify=0 ;;
      --no-file) file=0 ;;
      --offline) offline=1 ;;
      *) die "Unknown option $1. Usage: deploys evening [--hours N] [--json] [--no-notify] [--no-file] [--offline] | last [--json] | schedule on [HH:MM]|off|status" ;;
    esac
    shift
  done
  log_rotate DeployCenter-evening
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  if [ -n "$hours" ]; then since=$((now - 10#$hours * 3600))
  # Midnight itself, not "now minus the clock": on the days the clocks change that is an hour off.
  else since="$(date -j -r "$now" -v0H -v0M -v0S +%s 2>/dev/null || date -d "$(date -d "@$now" +%Y-%m-%d) 00:00" +%s)"; fi
  if [ "$offline" = 0 ]; then
    # Each read may fail on its own (no gh, signed out, rate limit): the report still comes, with what is known.
    # --hours: GitHub's count of exactly those hours (lib/x-merges.sh), not of the calendar day.
    if [ -n "$hours" ]; then gh="$(merges_window "$since" "$now" 2>/dev/null </dev/null)" || gh=""
    else gh="$("$SELF" merges --days 1 --json 2>/dev/null </dev/null)" || gh=""; fi
    jq -e 'type == "object" and (.today | type) == "object"' <<<"${gh:-x}" >/dev/null 2>&1 || gh="null"
    open="$("$SELF" prs --json 2>/dev/null </dev/null | jq -r 'if (.errors // [] | length) == 0 and (.summary.open | type) == "number" then .summary.open else "null" end' 2>/dev/null)" || open=""
    case "$open" in ''|*[!0-9]*) open="null" ;; esac
  fi
  d="$(prs_state 2>/dev/null)" || d='{}'; jq -e 'type == "object"' <<<"$d" >/dev/null 2>&1 || d='{}'
  f="$(af_state 2>/dev/null)" || f='{"fires":[]}'; jq -e 'type == "object"' <<<"$f" >/dev/null 2>&1 || f='{"fires":[]}'
  local jf; jf="$(journal_all_file)"
  if [ -s "$jf" ]; then out="$(evening_from "$now" "$since" "$d" "$f" "$gh" "$open" < "$jf")"; else out="$(evening_from "$now" "$since" "$d" "$f" "$gh" "$open" < /dev/null)"; fi
  [ -n "$out" ] || die "The evening report could not be made (a state file is not JSON?)."
  # The Mac's day (lib/x-perf-out.sh); today's figures, so not with --hours.
  if [ -z "$hours" ] && declare -F perfout_day_json >/dev/null; then out="$(jq -c --argjson m "$(perfout_day_json || echo null)" '. + {mac: $m}' <<<"$out")"; fi
  txt="$(evening_text <<<"$out")"
  if [ "$file" = 1 ]; then
    local day; day="$(date -r "$now" +%Y-%m-%d 2>/dev/null || date -d "@$now" +%Y-%m-%d)"
    mkdir -p "$(evening_dir)"
    printf '%s\n' "$txt" | atomic_write "$(evening_dir)/$day.txt"
    jq . <<<"$out" | atomic_write "$(evening_dir)/$day.json"
    # The newest EVENING_KEEP days stay.
    local old n=0
    for old in $(printf '%s\n' "$(evening_dir)"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].json | sort -r); do
      n=$((n + 1)); [ "$n" -le "$EVENING_KEEP" ] || rm -f "$old" "${old%.json}.txt"
    done
  fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else printf '%s\n' "$txt"; fi
  if [ "$notify" = 1 ]; then ( af_notify "Evening: $(evening_line <<<"$out")" >/dev/null ); fi
  return 0
}
