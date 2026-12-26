# shellcheck shell=bash
# lib/x-deploy-at.sh — `deploys deploy-at <project> <18:00|+2h|YYYY-MM-DD HH:MM> --yes`: one production deploy, once, later.
#
# The consent is the --yes given now, and it covers exactly what was seen now: this project, the commit at the head of its
# branch at this moment, and a start between the time and the grace after it (30m by default, --grace up to 6h). When the
# time comes, a job (launchd every 5 minutes; without launchd a cron line to add) runs `deploys deploy-at tick`, which:
#   - takes the plan off the list first, so it can never start twice,
#   - skips it when the time plus the grace is over (a Mac that wakes at 09:00 does not deploy what was meant for 18:00),
#   - skips it when the branch has a different head by then (nobody agreed to that commit),
#   - else runs `deploys deploy <project>`, which still keeps a closed deploy window, a freeze and the budget.
# Every skip goes to the journal. Without --yes nothing is planned: the plan is shown. Plans are at most 7 days ahead.
#
#   deploys deploy-at <project> <time> [--grace 30m] [--any-commit] [--yes]
#   deploys deploy-at [list] [--json] | cancel <project> | tick
#
# Sourced by deploys; uses CONFIG_DIR, SELF, resolve, PLAT, PID, PNAME, duration_s, require_write, job_on, job_off,
# journal_add, file_lock, file_unlock, atomic_write, die, die_usage, json.
# x-command: deploy-at | one production deploy at a later time, agreed to now with --yes for the commit seen now | deploys deploy-at <project> <18:00|+2h|YYYY-MM-DD HH:MM> [--grace 30m] [--any-commit] [--yes] | list | cancel <project>

DEPLOY_AT_LABEL="app.deploycenter.deploy-at"
deployat_file() { echo "$CONFIG_DIR/deploy-at.json"; }
deployat_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
deployat_fmt() { date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$1" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "$1"; }
# Only plans with a time, a name and a host; a plan from an older file or a hand edit without a grace gets the default (30m).
deployat_load() {
  local f; f="$(deployat_file)"
  jq -c 'if type == "array" then [.[] | select(type == "object" and (.at | type) == "number" and (.name | type) == "string" and (.platform | type) == "string")
    | .grace = (if (.grace | type) == "number" then .grace else 1800 end) | if (.sha | type) == "string" then . else del(.sha) end] else [] end' "$f" 2>/dev/null || echo '[]'
}

# deployat_epoch <"YYYY-MM-DD HH:MM">: epoch seconds, local time (BSD date -j, GNU date -d; the seconds are given: BSD takes them from the clock otherwise).
# A time that does not read back the same (2026-02-30, which BSD date rolls into March) is no time.
deployat_epoch() {
  local e; e="$(date -j -f '%Y-%m-%d %H:%M:%S' "$1:00" '+%s' 2>/dev/null || date -d "$1:00" '+%s' 2>/dev/null)" || return 1
  [ "$(date -r "$e" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$e" '+%Y-%m-%d %H:%M' 2>/dev/null)" = "$1" ] || return 1
  echo "$e"
}

# deployat_parse <time> <now>: epoch of 18:00 (today, or tomorrow when 18:00 is over) or of 2026-12-24 18:00.
deployat_parse() {
  local t="$1" now="$2" day e
  t="${t/T/ }"
  if [[ "$t" =~ ^\+[0-9]{1,5}[mh]$ ]]; then echo $((now + $(duration_s "${t#+}"))); return 0; fi   # +2h, +30m: from now
  if [[ "$t" =~ ^([0-2][0-9]):([0-5][0-9])$ ]]; then
    [ "$((10#${BASH_REMATCH[1]}))" -le 23 ] || return 1
    day="$(date -r "$now" '+%Y-%m-%d' 2>/dev/null || date -d "@$now" '+%Y-%m-%d')" || return 1
    e="$(deployat_epoch "$day $t")" || return 1
    # Tomorrow from today's noon: on the 25-hour day, now + 86400 just after midnight is still today.
    if [ "$e" -le "$now" ]; then
      local noon; noon="$(deployat_epoch "$day 12:00")" || return 1
      e="$(deployat_epoch "$(date -r "$((noon + 86400))" '+%Y-%m-%d' 2>/dev/null || date -d "@$((noon + 86400))" '+%Y-%m-%d') $t")" || return 1
    fi
  elif [[ "$t" =~ ^[0-9]{4}-[01][0-9]-[0-3][0-9]\ [0-2][0-9]:[0-5][0-9]$ ]]; then
    e="$(deployat_epoch "$t")" || return 1
  else return 1; fi
  [ -n "$e" ] && echo "$e"
}

# deployat_row <project>: {platform, name, headSha} of one project from its provider.
deployat_row() {
  local p j
  resolve "$1"; p="$PNAME"
  j="$(DEPLOYS_ONLY="$p" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json 2>/dev/null | jq -c --arg p "$p" --arg id "$PID" --arg pl "$PLAT" \
    '[.[] | select(.id == $id or .name == $p)][0] // empty | {platform:$pl, name, headSha:(.headSha // null)}')"
  [ -n "$j" ] || die "$p not found"
  printf '%s' "$j"
}

# deployat_edit <jq filter> [args...]: changes the list under a lock.
deployat_edit() {
  local f l="" rc=0 filter="$1"; shift; f="$(deployat_file)"
  config_lock "$f"; l=1
  { deployat_load | jq -c "$@" "$filter" | atomic_write "$f"; } || rc=1
  [ -z "$l" ] || file_unlock "$f"
  return "$rc"
}

deployat_list() {
  local l; l="$(deployat_load)"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$l"; return 0; fi
  if [ "$(jq length <<<"$l")" = 0 ]; then echo "No deploy is planned."; return 0; fi
  # "-" for no commit: read with a tab IFS, two tabs in a row would be one and shift the grace into the commit.
  jq -r '.[] | "\(.at)\t\(.platform):\(.name)\t\(.sha // "-")\t\(.grace)"' <<<"$l" | while IFS=$'\t' read -r at n s g; do
    printf '  %s  %-28s %s (starts until %s min after)\n' "$(deployat_fmt "$at")" "$n" "$(if [ "$s" = - ]; then echo "any commit"; else echo "at ${s:0:7}"; fi)" "$((g / 60))"
  done
}

deployat_plan() {
  local p="" when="" grace=1800 anyc=0 yes=0 now at row sha
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      --any-commit) anyc=1 ;;
      --grace) grace="$(duration_s "${2:-}")" || die_usage "--grace takes a time like 30m or 2h"; shift ;;
      -*) die_usage "Unknown option $1. Usage: deploys deploy-at <project> <18:00|+2h|YYYY-MM-DD HH:MM> [--grace 30m] [--any-commit] [--yes]" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$when" ]; then when="$1"; else die_usage "Usage: deploys deploy-at <project> <time> [--yes] (a date and a time go in quotes: \"2026-12-24 18:00\")"; fi ;;
    esac
    shift
  done
  [ -n "$p" ] && [ -n "$when" ] || die_usage "Usage: deploys deploy-at <project> <18:00|+2h|YYYY-MM-DD HH:MM> [--grace 30m] [--any-commit] [--yes]"
  [ "$grace" -ge 300 ] && [ "$grace" -le 21600 ] || die_usage "--grace is 5m at least and 6h at most"
  # An observer is refused before anything is looked up or asked of a host (the preview without --yes stays open to look at).
  [ "$yes" = 0 ] || require_write "deploy-at $p"
  now="$(deployat_now)"
  at="$(deployat_parse "$when" "$now")" || die_usage "\"$when\" is no time. Use 18:00, +2h or \"2026-12-24 18:00\" (local time)."
  [ "$at" -gt "$now" ] || die "$(deployat_fmt "$at") is over; plan a time to come"
  [ "$at" -le $((now + 7 * 86400)) ] || die "Plan at most 7 days ahead (the consent should be fresh). For every day: deploys schedule daily"
  row="$(deployat_row "$p")" || exit $?
  sha="$(jq -r '.headSha // empty' <<<"$row")"
  [ "$anyc" = 0 ] || sha=""
  [ "$anyc" = 1 ] || [ -n "$sha" ] || die "The branch head of $p is not known, so there is no commit to agree to. With --any-commit whatever is the head then goes out."
  if [ "$yes" = 0 ]; then
    echo "Would deploy $(jq -r '"\(.platform):\(.name)"' <<<"$row") at $(deployat_fmt "$at") (until $((grace / 60)) min later), $(if [ -n "$sha" ]; then echo "only if the branch is still at ${sha:0:7}"; else echo "whatever commit is the head then"; fi)."
    echo "Nothing was planned. To agree: deploys deploy-at $p \"$(deployat_fmt "$at")\"$([ "$anyc" = 0 ] || echo " --any-commit")$([ "$grace" = 1800 ] || if [ $((grace % 60)) = 0 ]; then echo " --grace $((grace / 60))m"; else echo " --grace ${grace}s"; fi) --yes"
    return 0
  fi
  deployat_edit '[.[] | select(.platform != $r.platform or .name != $r.name)] + [$r + {at:$at, sha:(if $s == "" then null else $s end), grace:$g, agreedAt:$now}] | sort_by(.at)' \
    --argjson r "$row" --argjson at "$at" --arg s "$sha" --argjson g "$grace" --argjson now "$now" || die "Could not write $(deployat_file)"
  echo "Planned: $(jq -r '"\(.platform):\(.name)"' <<<"$row") deploys at $(deployat_fmt "$at")$([ -n "$sha" ] && echo " if the branch is still at ${sha:0:7}"). Cancel: deploys deploy-at cancel $p"
  # launchd checks every 5 minutes; without it (Linux, a server) job_on prints the cron line that does the same.
  if command -v launchctl >/dev/null 2>&1; then job_on "$DEPLOY_AT_LABEL" 300 DeployCenter-deploy-at deploy-at tick >/dev/null 2>&1 || echo "The job could not be installed: run deploys deploy-at tick yourself."
  else job_on "$DEPLOY_AT_LABEL" 300 DeployCenter-deploy-at deploy-at tick; fi
}

# deployat_take_due <now>: prints the due plans and takes them off the list in one step under the lock, so two ticks
# at once (launchd and a hand-run tick) never both get the same plan.
deployat_take_due() {
  local f all rc=0; f="$(deployat_file)"
  # No lock, no plans: a tick that read them without it could start a plan another tick has taken. The next tick retries.
  file_lock "$f" || { echo "The deploy-at list is busy; tried again at the next tick." >&2; return 1; }
  all="$(deployat_load)"
  if jq -e --argjson now "$1" 'any(.[]; .at <= $now)' <<<"$all" >/dev/null; then
    jq -c --argjson now "$1" '[.[] | select(.at > $now)]' <<<"$all" | atomic_write "$f" || rc=1
  fi
  file_unlock "$f"
  [ "$rc" = 0 ] || return 1
  jq -c --argjson now "$1" '[.[] | select(.at <= $now)]' <<<"$all"
}

deployat_tell() { ! declare -F af_notify >/dev/null || af_notify "$1" || true; }

# deployat_check: a damaged list is not an empty one. Reading it as [] let a tick switch the job off and a new plan overwrite it.
# Dies with a sentence; the tick tells the user once per state of the file (a marker beside it) and leaves the job on.
deployat_check() {
  local f; f="$(deployat_file)"
  [ -s "$f" ] || return 0
  jq -e 'type == "array"' "$f" >/dev/null 2>&1 && { rm -f "$f.broken" 2>/dev/null; return 0; }
  return 1
}

deployat_tick() {
  local now due e n pl sha grace at row head pin why rc=0 f stamp
  f="$(deployat_file)"
  if ! deployat_check; then
    stamp="$(cksum <"$f" 2>/dev/null | cut -d' ' -f1)"
    if [ "$(cat "$f.broken" 2>/dev/null)" != "$stamp" ]; then
      printf '%s\n' "$stamp" >"$f.broken" 2>/dev/null || true
      deployat_tell "Planned deploys cannot be read: $f is damaged. Nothing was started and nothing was changed; fix the file or move it away."
    fi
    die "$f could not be read (damaged JSON): fix it or move it away; nothing was changed, the job stays on."
  fi
  now="$(deployat_now)"
  # Off the list before anything starts: a plan runs once, also when this run is cut off.
  due="$(deployat_take_due "$now")" || die "Could not write $(deployat_file)"
  # The plans on fd 3: a deploy below that reads stdin must not swallow the due plans after it (they are off the list).
  while IFS= read -r -u 3 e; do
    [ -n "$e" ] || continue
    n="$(jq -r .name <<<"$e")"; pl="$(jq -r .platform <<<"$e")"; sha="$(jq -r '.sha // empty' <<<"$e")"
    grace="$(jq -r .grace <<<"$e")"; at="$(jq -r .at <<<"$e")"
    if [ "$now" -gt $((at + grace)) ]; then
      why="was missed"; [ -z "$(jq -r '.unread // empty' <<<"$e")" ] || why="passed and the host could not be read"
      echo "Skipped $pl:$n: planned for $(deployat_fmt "$at"), and the $((grace / 60)) minutes after it are over."
      journal_add "$pl" "$n" skipped "deploy-at: not started, the time ($(deployat_fmt "$at")) $why" 2>/dev/null || true
      deployat_tell "$pl:$n was not deployed: the planned time ($(deployat_fmt "$at")) $why."
      continue
    fi
    if [ -n "$sha" ]; then
      row="$(deployat_row "$pl:$n" 2>/dev/null)" || row=""
      head="$(jq -r '.headSha // empty' <<<"${row:-null}" 2>/dev/null)"
      if [ -z "$head" ]; then
        # No answer is not "the branch moved" (a Mac that just woke up, no network): back on the list until the grace ends.
        echo "Could not read $pl:$n; tried again at the next tick."
        deployat_edit 'if any(.[]; .name == $e.name and .platform == $e.platform) then . else . + [$e + {unread: true}] end' \
          --argjson e "$e" || { echo "Could not write $(deployat_file)" >&2; rc=1; }
        continue
      fi
      if [ "$head" != "$sha" ]; then
        echo "Skipped $pl:$n: the branch is at $head now, not at ${sha:0:7} as agreed."
        journal_add "$pl" "$n" skipped "deploy-at: not started, the branch moved from ${sha:0:7} to ${head:0:7}" 2>/dev/null || true
        deployat_tell "$pl:$n was not deployed: the branch moved since it was planned."
        continue
      fi
    fi
    echo "Deploying $pl:$n (planned for $(deployat_fmt "$at"))"
    # The agreed commit, not whatever is pushed between the check above and the start (where the host can pin one).
    pin=""; if [ -n "$sha" ] && meta_flag "$pl" sha 2>/dev/null; then pin=1; fi
    "$SELF" deploy "$pl:$n" ${pin:+--sha "$sha"} --yes || { rc=1; journal_add "$pl" "$n" failed "deploy-at: the start was refused or failed" 2>/dev/null || true
      deployat_tell "$pl:$n did not start at its planned time: refused or failed (deploys history)."; }
  done 3< <(jq -c '.[]' <<<"$due")
  if [ "$(deployat_load | jq length)" = 0 ]; then job_off "$DEPLOY_AT_LABEL" >/dev/null 2>&1 || true; fi
  return "$rc"
}

x_deploy_at_main() {
  case "${1:-}" in
    tick) ;;
    *) json_keep "$(deployat_file)" 'type == "array"' ;;
  esac
  case "${1:-}" in
    ""|list|--list) deployat_list ;;
    tick) deployat_tick ;;
    cancel)
      [ -n "${2:-}" ] || die_usage "Usage: deploys deploy-at cancel <project>"
      require_write "deploy-at cancel $2"
      local c="$2" f cur new both=""
      # One lock around look and write: the list changing meanwhile must not read as "cancelled".
      f="$(deployat_file)"; config_lock "$f"
      cur="$(deployat_load)"
      case "$c" in *:*) ;; *)
        both="$(jq -r --arg c "$c" '[.[] | select(.name == $c) | "\(.platform):\(.name)"] | unique | if length > 1 then join(", ") else empty end' <<<"$cur")" ;;
      esac
      [ -z "$both" ] || { file_unlock "$f"; die "\"$c\" is planned on more than one platform: name it as platform:name ($both)"; }
      new="$(jq -c --arg c "$c" '[.[] | select(.name != $c and "\(.platform):\(.name)" != $c)]' <<<"$cur")" || { file_unlock "$f"; die "Could not read $f"; }
      [ "$(jq length <<<"$cur")" != "$(jq length <<<"$new")" ] || { file_unlock "$f"; die "No deploy of \"$c\" is planned (deploys deploy-at list)"; }
      printf '%s\n' "$new" | atomic_write "$f" || { file_unlock "$f"; die "Could not write $f"; }
      # Still under the lock: a plan added meanwhile must not lose its job.
      [ "$(jq length <<<"$new")" != 0 ] || job_off "$DEPLOY_AT_LABEL" >/dev/null 2>&1 || true
      file_unlock "$f"
      echo "Cancelled: $c is no longer planned." ;;
    *) deployat_plan "$@" ;;
  esac
}
