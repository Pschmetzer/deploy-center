# shellcheck shell=bash
# lib/teamwindow.sh — what holds a deploy back by time and history: requireRollbackPlan, the shared freeze and window of
# deploy-center.json, and a shared file that cannot be read. Sourced by lib/team.sh (moved out of it for its line ceiling). Uses team_now, team_effective,
# team_on, die, journal_add, journal_all_file, is_provider, now_parts.

# DEPLOYS_TEAM_FILE_REPO=owner/name (docs/TEAM.md): the one repo whose deploy-center.json holds the team rules for every
# project of this computer, as teamFileRepo does for the iPhone app; the files of the other repos are not read. Prints it,
# or nothing. A value that names no repo is an error, never "no central file": the team's rules would be gone unnoticed.
team_central() {
  local r="${DEPLOYS_TEAM_FILE_REPO:-}"
  [ -n "$r" ] || return 0
  { [[ "$r" =~ $TEAM_REPO_RE ]] && ! [[ "$r" =~ (^|/)\.{1,2}(/|$) ]]; } \
    || die "DEPLOYS_TEAM_FILE_REPO must be owner/name, not \"$r\". Name the repo with the team's deploy-center.json, or unset it."
  printf '%s\n' "$r"
}

# team_unread_gate <platform> <project> <owner/repo> <effective JSON>: a shared file that was never read well (broken, rate
# limit, no access) leaves approvals, observers and freezes unknown: refused; --force goes past it, journaled. Counted are
# the repo of the project and the repos named on this Mac (team add, overrides.json). A gh never signed in is no team setup.
team_unread_gate() {
  local mine why said="${DEPLOYS_FORCE_REASON:-}"
  [ -n "$said" ] || [ "${forced:-}" != 1 ] || said="${force_reason:-}"   # deploys vercel deploy / promote --force "why"
  mine="$({ printf '%s\n' "$3" "${DEPLOYS_TEAM_FILE_REPO:-}"; cat "$TEAM_REPOS" 2>/dev/null; jq -r '.projects // {} | .[] | .repo // empty' "$TEAM_OVERRIDES" 2>/dev/null; } \
    | jq -Rsc 'split("\n") | map(select(. != "") | ascii_downcase)')"
  why="$(jq -r --arg p "$2" --argjson mine "$mine" '($mine + [.projects[$p].repo.value // empty | ascii_downcase]) as $m
    | [.sources[] | select((.found | not) and .error != null and (.error | contains("gh is not signed in") | not)
        and (.repo | ascii_downcase | IN($m[]))) | "\(.repo): \(.error)"] | join("; ")' <<< "$4")"
  [ -n "$why" ] || return 0
  [ -n "$said" ] || die "$2 is not deployed: the shared deploy-center.json cannot be read and there is no good copy ($why), so its approvals, observers and freezes are unknown. Fix it (deploys team doctor), or: --force \"why\""
  team_journal "$(jq -nc --arg p "$2" --arg pl "$1" --arg w "$why" --arg why "$said" '{kind:"forced", project:$p, platform:$pl, rule:"unreadable", held:$w, reason:$why}')"
  echo "$2: the shared deploy-center.json cannot be read ($why); deploying anyway (--force: $said)." >&2
}

# team_live_deploy <platform> <project>: the production deploy the host serves now, as {sha, at (epoch seconds)}. Fails
# with 2 when the host answered and has none yet, else with 1 (it cannot be read or told). Reads only.
team_live_deploy() {
  local id raw
  case "$1" in
    vercel) raw="$(vercel_call "/v9/projects/$2" 2>/dev/null)" || return 1
      jq -e '.id != null and .targets.production == null' <<< "$raw" >/dev/null 2>&1 && return 2
      jq -ec "$VERCEL_META"'.targets.production
        | select(.id != null and (.readyState // "READY") == "READY") | {sha:(.meta // {} | vsha), at:(((.createdAt // 0) / 1000) | floor)}' <<< "$raw" 2>/dev/null ;;
    render) id="$(render_id_of "$2" 2>/dev/null)" && raw="$(render_call GET "/services/$id/deploys?limit=100" 2>/dev/null)" || return 1
      jq -e 'type == "array" and length < 100 and all(.[]; .deploy.status != "live")' <<< "$raw" >/dev/null 2>&1 && return 2
      jq -ec "${JQ_T-}"'[.[]?.deploy | select(.status == "live")][0] // empty | {sha:(.commit.id // null), at:((.finishedAt // .createdAt) | t)}' <<< "$raw" 2>/dev/null ;;
    *) return 1 ;;
  esac
}

# requireRollbackPlan (docs/CHANGE-MANAGEMENT.md): a production deploy needs a successful one of the project to roll back
# to (no older than N days with a number): in the journal, else the one live at the host (a new Mac, a colleague, or a
# start from the terminal, which the journal only has as started). team_rollback_target <project> [<days>]: its time.
team_rollback_target() {
  local f; f="$(journal_all_file 2>/dev/null)"; [ -s "$f" ] || return 0
  jq -Rrn --arg n "$1" --arg d "${2:-}" --argjson now "$(team_now)" '[inputs | fromjson? | select(type == "object" and .name == $n
      and (.result == "live" or .result == "rollback")) | .at | strings | select(test("^[0-9]{4}-"))] | sort | last // empty
    | select($d == "" or (((sub("\\.[0-9]+"; "") | fromdateiso8601? // 0)) >= $now - (($d | tonumber) * 86400)))' "$f" 2>/dev/null
}
# team_rollback_gate <platform> <project> <effective JSON>: refuses (exit) without a rollback target; --force goes past it, journaled.
team_rollback_gate() {
  local need days="" why
  need="$(jq -r --arg p "$2" '.projects[$p].requireRollbackPlan.value // false' <<< "$3")"
  case "$need" in false|null|'') return 0 ;; true) ;; *[!0-9]*) die "\"requireRollbackPlan\" for $2 is \"$need\": true, false or a number of days. Fix the file; until then $2 is not deployed." ;; *) days="$need" ;; esac
  [ -z "$(team_rollback_target "$2" "$days")" ] || return 0
  local live; live="$(team_live_deploy "$1" "$2")" || live=""
  [ -z "$live" ] || [ "$(jq -r --arg d "$days" --argjson now "$(team_now)" '$d == "" or .at >= $now - (($d | tonumber) * 86400)' <<< "$live")" != true ] || return 0
  why="no successful production deploy of $2 in the history or live at the host to roll back to$([ -z "$days" ] || echo " from the last $days days") (requireRollbackPlan, $(jq -r --arg p "$2" '.projects[$p].requireRollbackPlan.from' <<< "$3"))"
  if [ "${forced:-}" != 1 ] && [ -z "${DEPLOYS_FORCE_REASON:-}" ]; then die "No rollback plan for $2: $why. A first deploy, deliberately: --force \"why\""; fi
  ! declare -F journal_add >/dev/null || journal_add "$1" "$2" forced "Deployed without a rollback target ($why): ${DEPLOYS_FORCE_REASON:-${force_reason:-}}"
}

# The shared window of deploy-center.json (docs/TEAM.md) is the other way round: when deploys
# are allowed, {"days":["mon",…], "from":"09:00", "to":"16:00", "tz":"Europe/Berlin"} (or a
# list of them: any one open is enough). Outside it is closed. A window.json-style {"deny":…}
# that reaches a project through overrides is the local window, checked by window_json.
TEAM_WINDOW_RULE='def hm: split(":") | (.[0] | tonumber) * 60 + ((.[1] // "0") | tonumber);
  def on($d; $dt): ((.days == null) or (.days | map(ascii_downcase | .[0:3]) | index($d)))
      and ((.dates == null) or (.dates | index($dt)));
  def prev($dt): (($dt + "T00:00:00Z") | fromdateiso8601 - 86400) as $y
      | {date: ($y | strftime("%Y-%m-%d")), day: ($y | strftime("%a") | ascii_downcase)};
  def open1: ($nows[.tz // ""] // $nows[""]) as $n | ($n.time | hm) as $t | prev($n.date) as $p
      | ((.from // "00:00") | hm) as $f | ((.to // "24:00") | hm) as $u
      | if $f <= $u then on($n.day; $n.date) and $t >= $f and $t < $u
        else (on($n.day; $n.date) and $t >= $f) or (on($p.day; $p.date) and $t < $u) end;
  def says: "\((.days // ["every day"]) | join(", ")) \(.from // "00:00")–\(.to // "24:00")\(if .tz then " " + .tz else "" end)";
  (if type == "array" then . else [.] end) as $w
  | if any($w[]; open1) then {denied:false} else {denied:true, reason:"outside the shared deploy window (\($w | map(says) | join("; ")))"} end'
# A shared freeze of deploy-center.json (docs/TEAM.md): closed from "from" to "to", both included, in "tz" (default UTC).
# Each is a date (2026-12-20: the whole day) or a date and time (2026-12-20 15:00). Prints why it is closed now, or nothing.
TEAM_FREEZE_RULE='def at($z): ($nows[$z] // $nows[""]) | "\(.date) \(.time)";
  def start: (.from // "0000-01-01") | tostring | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") then . + " 00:00" else sub("T"; " ") | .[0:16] end;
  # Both ends included: "to" as a date is that whole day, with HH:MM that whole minute (the clock reads to the minute).
  def stop: (.to // "9999-12-31") | tostring | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") then . + " 24:00" else sub("T"; " ") | .[0:16] end;
  [.[] | at(.tz // "UTC") as $n | select(start <= $n and $n <= stop)][0] // empty
  | "the shared deploy freeze\(if .reason then " \"" + (.reason | tostring | gsub("[\\x00-\\x1f\"]"; " ") | .[0:80]) + "\"" else "" end) (until \(.to // "further notice")\(if .tz then " " + .tz else "" end), \(.source // "deploy-center.json"))"'
TEAM_EFF_CACHE=""
team_eff_once() { if [ -z "$TEAM_EFF_CACHE" ]; then TEAM_EFF_CACHE="$(team_effective 2>/dev/null)" || TEAM_EFF_CACHE='{}'; fi; echo "$TEAM_EFF_CACHE"; }
# team_window_denied <name> [<epoch>]: why the shared window of that project is closed now (at <epoch>), or nothing.
team_window_denied() {
  team_on || return 0
  local n="${1#*:}" w now fz
  is_provider "${1%%:*}" || n="$1"
  w="$(team_eff_once | jq -c --arg n "$n" '.projects[$n].window.value // null | if type == "object" and has("deny") then null else . end' 2>/dev/null)"
  fz="$(team_eff_once | jq -c --arg n "$n" '.projects[$n].freeze.value // [] | if type == "array" then . else [] end' 2>/dev/null)" || fz='[]'
  [ -n "$fz" ] || fz='[]'
  { [ -n "$w" ] && [ "$w" != null ]; } || [ "$fz" != '[]' ] || return 0
  [ -n "$w" ] || w=null
  # DEPLOYS_NOW counts only with DEPLOYS_TESTING=1, as in now_parts.
  local testnow=""; [ -z "${DEPLOYS_NOW:-}" ] || [ "${DEPLOYS_TESTING:-}" != 1 ] || testnow=1
  # Every window reads the clock in its own zone ("" = this machine's).
  local nows='{}' z
  while IFS= read -r z; do
    # An unknown zone would silently read as UTC: refused instead.
    if [ -n "$z" ] && [ -z "$testnow" ] && [ ! -f "/usr/share/zoneinfo/$z" ]; then
      echo "the shared deploy window of $n names an unknown time zone \"$z\""; return 0
    fi
    if [ -n "${2:-}" ]; then
      now="$([ -z "$z" ] || export TZ="$z"; LC_ALL=C date -r "$2" '+%a %H:%M %Y-%m-%d' 2>/dev/null || LC_ALL=C date -d "@$2" '+%a %H:%M %Y-%m-%d')"
      now="$(tr '[:upper:]' '[:lower:]' <<<"$now")"
    elif [ -n "$testnow" ] || [ -z "$z" ]; then now="$(now_parts)"
    else now="$(TZ="$z" LC_ALL=C date '+%a %H:%M %Y-%m-%d' | tr '[:upper:]' '[:lower:]')"; fi
    nows="$(jq -c --arg z "$z" --arg d "${now%% *}" --arg t "$(echo "$now" | cut -d' ' -f2)" --arg dt "${now##* }" \
      '. + {($z): {day:$d, time:$t, date:$dt}}' <<<"$nows")"
  done < <({ echo "$w" | jq -r 'if . == null then empty else (if type == "array" then . else [.] end)[] | (.tz // "") end'
              echo "$fz" | jq -r '.[] | (.tz // "UTC")'; } | sort -u)
  # A freeze first: it closes whatever the window says.
  local why
  why="$(echo "$fz" | jq -r --argjson nows "$nows" "$TEAM_FREEZE_RULE" 2>/dev/null)" || why="the shared deploy freeze of $n could not be read"
  if [ -n "$why" ]; then echo "$why"; return 0; fi
  [ "$w" != null ] || return 0
  # An exception of the team file (a reason and an end day) opens the window, never a freeze, as on the iPhone (lib/x-policy.sh).
  [ "$(team_eff_once | jq -r --arg n "$n" --argjson now "${2:-$(team_now)}" "${POLICY_EXTRAS_JQ-}"'
      {exceptions:(.projects[$n].exceptions.value // [] | arrays)} | ext($n; $now) | .excepted | index("window") != null' 2>/dev/null)" != true ] || return 0
  echo "$w" | jq -r --argjson nows "$nows" "$TEAM_WINDOW_RULE"' | if .denied then .reason else empty end' 2>/dev/null || echo "the shared deploy window of $n could not be read"
}
