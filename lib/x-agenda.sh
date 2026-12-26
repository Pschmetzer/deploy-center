# shellcheck shell=bash
# lib/x-agenda.sh — `deploys agenda [--days 7] [--json]`: everything planned in one list, soonest first: the daily deploy
# (schedule daily, with the days of skip-next), the morning prepare job, one-off deploys (deploy-at), and the nightly check
# and the morning report when their launchd job is there. A run that would deploy at a time the deploy window is closed is
# marked with the rule, so a plan that would only be refused shows before it is refused. Read only.
# Times are this machine's; a window with its own "tz" is read in that zone. Sourced by deploys; uses CONFIG_DIR, WINDOW,
# WINDOW_RULE, now_parts, job_plist, die_usage, json, team_on, team_eff_once and team_window_denied (lib/team.sh).
# x-command: agenda | everything planned (daily deploy, prepare, deploy-at, nightly) for the next days, with closed-window marks | deploys agenda [--days 7] [--zones [<a,b>]] [--json]

# agenda_epoch <YYYY-MM-DD> <HH:MM> [tz]: epoch seconds of that wall clock time (BSD date -j with seconds, or GNU date -d).
agenda_epoch() {
  if [ -n "${3:-}" ]; then TZ="$3" date -j -f '%Y-%m-%d %H:%M:%S' "$1 $2:00" '+%s' 2>/dev/null || TZ="$3" date -d "$1 $2:00" '+%s' 2>/dev/null
  else date -j -f '%Y-%m-%d %H:%M:%S' "$1 $2:00" '+%s' 2>/dev/null || date -d "$1 $2:00" '+%s' 2>/dev/null; fi
}
agenda_fmt() {  # agenda_fmt <epoch> <format> [tz]
  if [ -n "${3:-}" ]; then TZ="$3" LC_ALL=C date -r "$1" "+$2" 2>/dev/null || TZ="$3" LC_ALL=C date -d "@$1" "+$2"
  else LC_ALL=C date -r "$1" "+$2" 2>/dev/null || LC_ALL=C date -d "@$1" "+$2"; fi
}

# agenda_window <epoch>: the reason the deploy window is closed at that moment, or nothing.
agenda_window() {
  local tz p
  [ -f "$WINDOW" ] || return 0
  tz="$(jq -r '.tz // empty' "$WINDOW" 2>/dev/null)"
  [[ -z "$tz" || "$tz" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || return 0
  p="$(agenda_fmt "$1" '%a %H:%M %Y-%m-%d' "$tz" | tr '[:upper:]' '[:lower:]')"
  jq -r --arg day "${p%% *}" --arg time "$(echo "$p" | cut -d' ' -f2)" --arg date "${p##* }" "$WINDOW_RULE"' | select(.denied) | .reason' "$WINDOW" 2>/dev/null || true
}

# agenda_daily <settings JSON> <kind> <what> <deploys true|false> <days> <today> <now epoch> [skip json]: one TSV row per run of a daily job.
agenda_daily() {
  local f="$1" kind="$2" what="$3" dep="$4" days="$5" today="$6" now="$7" skip="${8:-[]}" at wd i=0 d e w
  at="$(jq -r '.at // .daily.at // empty' <<<"$f" 2>/dev/null)"
  [[ "$at" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || return 0
  wd="$(jq -r '.weekdays // .daily.weekdays // false' <<<"$f" 2>/dev/null)"
  while [ "$i" -le "$days" ]; do
    d="$(jq -nr --arg d "$today" --argjson i "$i" '($d + "T12:00:00Z") | fromdateiso8601 + $i * 86400 | strftime("%Y-%m-%d %u")')"
    i=$((i + 1)); w="${d#* }"; d="${d% *}"
    [ "$wd" != true ] || [ "$w" -le 5 ] || continue
    e="$(agenda_epoch "$d" "$at")" || continue
    [ "$e" -gt "$now" ] && [ "$e" -le $((now + days * 86400)) ] || continue
    if jq -e --arg d "$d" 'index($d)' <<<"$skip" >/dev/null 2>&1; then printf '%s\t%s\t%s\tskip\t\n' "$e" "$kind" "$what"
    else printf '%s\t%s\t%s\t%s\t\n' "$e" "$kind" "$what" "$dep"; fi
  done
}

# agenda_recurring: the jobs that run every so often (no single time to list), as a JSON list.
agenda_recurring() {
  local label kind what dep p s out=""
  while IFS='|' read -r label kind dep what; do
    p="$(job_plist "$label")"; [ -f "$p" ] || continue
    s="$(sed -n 's|.*<key>StartInterval</key><integer>\([0-9]*\)</integer>.*|\1|p' "$p" | head -n 1)"
    [ -n "$s" ] || continue
    out="$out$kind"$'\t'"$what"$'\t'"$dep"$'\t'"$((s / 60))"$'\n'
  done <<'ROWS'
app.deploycenter.every|every|true|deploy-changed --yes
app.deploycenter.autoship|autoship|true|autoship run
app.deploycenter.speed|speed|true|speed mode rounds
app.deploycenter.prs|prs|false|resolve and merge pull requests
app.deploycenter.tasks|tasks|false|send due prompts
ROWS
  printf '%s' "$out" | jq -cRn '[inputs | split("\t") | {kind:.[0], what:.[1], deploys:(.[2] == "true"), everyMinutes:(.[3] | tonumber)}]'
}

x_agenda_main() {
  local days=7 now np today rows f skip what e k w dep why zl="" z zs
  local -a zlist=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number, 1 to 31" ;; esac; days=$((10#$2)); shift ;;
      # --zones [<a,b>]: each time in those zones too; without names, the ones of zones.json (IDEEN-23-cli-b #8)
      --zones) case "${2:-}" in ''|-*) zl="@" ;; *) zl="$2"; shift ;; esac ;;
      *) die_usage "Usage: deploys agenda [--days 7] [--zones [<a,b>]] [--json]" ;;
    esac
    shift
  done
  [ "$days" -le 31 ] || die_usage "--days takes a number, 1 to 31"
  if [ "$zl" = "@" ]; then
    zl="$(jq -r 'if (.zones | type) == "array" then .zones | map(strings) | join(",") else empty end' "$CONFIG_DIR/zones.json" 2>/dev/null || true)"
    [ -n "$zl" ] || die_usage "No zones in zones.json: name them (--zones Europe/Berlin,America/New_York)"
  fi
  if [ -n "$zl" ]; then
    declare -F zones_valid >/dev/null && declare -F zones_day >/dev/null || die "agenda --zones needs lib/x-zones.sh next to deploys."
    IFS=',' read -r -a zlist <<<"$zl"
    [ "${#zlist[@]}" -le 6 ] || die_usage "At most 6 time zones"
    for z in "${zlist[@]}"; do zones_valid "$z" || die_usage "\"$z\" is no time zone known here (like Europe/Berlin)"; done
  fi
  np="$(now_parts)"; today="${np##* }"
  now="$(agenda_epoch "$today" "$(echo "$np" | cut -d' ' -f2)")" || now="$(date +%s)"
  rows="$(
    f="$CONFIG_DIR/schedule.json"
    if [ -s "$f" ]; then
      skip="$(jq -c --arg t "$today" '[(.dates // [])[] | strings | select(. >= $t)]' "$CONFIG_DIR/schedule-skip.json" 2>/dev/null || echo '[]')"
      what="deploy-changed --yes$(jq -r '(.daily.args // []) | map(" " + tostring) | join("")' "$f" 2>/dev/null)"
      agenda_daily "$(cat "$f")" daily "$what" true "$days" "$today" "$now" "$skip"
      # The named daily deploys (schedule daily --name): each its own time and options; a skipped day holds them too.
      local nm
      jq -c '(.named // {}) | objects | to_entries[] | {name:.key, at:(.value.at // ""), weekdays:(.value.weekdays // false), args:(.value.args // [])}' "$f" 2>/dev/null \
        | while IFS= read -r nm; do
            agenda_daily "$nm" daily "deploy-changed --yes$(jq -r '.args | map(" " + tostring) | join("")' <<<"$nm") (\"$(jq -r .name <<<"$nm")\")" true "$days" "$today" "$now" "$skip"
          done
    fi
    f="$CONFIG_DIR/prepare.json"
    if [ -s "$f" ]; then
      dep="$(jq -r 'if .yes == true then "true" else "false" end' "$f" 2>/dev/null || echo false)"
      agenda_daily "$(cat "$f")" prepare "prepare$( [ "$dep" = true ] && echo ' --yes')" "$dep" "$days" "$today" "$now"
    fi
    if [ -f "$(job_plist app.deploycenter.nightly)" ]; then
      f='{"at":"03:00"}'; [ ! -s "$CONFIG_DIR/nightly.json" ] || f="$(cat "$CONFIG_DIR/nightly.json")"
      agenda_daily "$f" nightly "security check of every repo" false "$days" "$today" "$now"
    fi
    f="$(job_plist app.deploycenter.evening)"
    if [ -f "$f" ]; then
      w="$(sed -n 's|.*<key>Hour</key><integer>\([0-9]*\)</integer><key>Minute</key><integer>\([0-9]*\)</integer>.*|\1 \2|p' "$f" | head -n 1)"
      [ -z "$w" ] || agenda_daily "{\"at\":\"$(printf '%02d:%02d' "${w% *}" "${w#* }")\"}" evening "evening report" false "$days" "$today" "$now"
    fi
    # the other calendar jobs (StartCalendarInterval): their times are in the plist only
    for e in "app.deploycenter.morning|morning|morning report" "app.deploycenter.codex|codex|scheduled codex run" \
             "app.deploycenter.nightqueue|night-queue|night queue" "app.deploycenter.settings-backup|settings-backup|settings backup" \
             "com.deploycenter.repos-clean|repos-clean|repos clean"; do
      f="$(job_plist "${e%%|*}")"; [ -f "$f" ] || continue
      w="$(sed -n 's|.*<key>Hour</key><integer>\([0-9]*\)</integer><key>Minute</key><integer>\([0-9]*\)</integer>.*|\1 \2|p' "$f" | head -n 1)"
      [ -n "$w" ] || continue
      k=false; ! grep -q '<key>Weekday</key>' "$f" || k=true
      e="${e#*|}"
      agenda_daily "{\"at\":\"$(printf '%02d:%02d' "${w% *}" "${w#* }")\",\"weekdays\":$k}" "${e%%|*}" "${e#*|}" false "$days" "$today" "$now"
    done
    if [ -s "$CONFIG_DIR/deploy-at.json" ]; then
      # A damaged file is no plan (as deployat_load), not a silent end of the whole agenda.
      jq -r --argjson now "$now" --argjson end "$((now + days * 86400))" 'if type == "array" then .[] else empty end
        | select(type == "object" and (.at | type) == "number" and .at > $now and .at <= $end)
        | "\(.at)\tdeploy-at\t\(.platform):\(.name)\(if .after then " once \(.after | join(", ")) merged (at the latest)" elif (.sha | type) == "string" then " if the branch is still at \(.sha[0:7])" else "" end)\ttrue\t\(.platform):\(.name)"' "$CONFIG_DIR/deploy-at.json" 2>/dev/null || true
    fi
  )"
  # Read once in this shell: team_window_denied runs in $(…), where a cache would be lost.
  ! team_on || team_eff_once >/dev/null
  rows="$(printf '%s\n' "$rows" | { grep . || true; } | sort -n | while IFS=$'\t' read -r e k w dep p; do
    why=""; [ "$dep" != true ] || why="$(agenda_window "$e" | head -n 1)"
    # A run for one project: the shared freeze and window of deploy-center.json at that time too.
    [ -n "$why" ] || [ -z "$p" ] || why="$(team_window_denied "$p" "$e" | head -n 1)"
    zs=""; for z in ${zlist[@]+"${zlist[@]}"}; do zs="$zs${zs:+, }$z $(zones_day "$z" "$e" '%a %H:%M')"; done
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$e" "$(agenda_fmt "$e" '%a %Y-%m-%d %H:%M')" "$k" "$w" "$dep" "${why:--}" "${zs:--}"
  done)"
  if [ "${json:-0}" = 1 ]; then
    printf '%s\n' "$rows" | jq -cRn --argjson d "$days" --argjson rec "$(agenda_recurring)" '{days:$d, recurring:$rec, runs:[inputs | select(length > 0) | split("\t")
      | {at:(.[0] | tonumber), local:.[1][4:], weekday:.[1][0:3], kind:.[2], what:.[3], deploys:(.[4] == "true"), skipped:(.[4] == "skip"),
         windowClosed:(if .[5] == "-" then null else .[5] end)}
         + (if .[6] == "-" then {} else {zones:(.[6] | split(", ") | map(capture("^(?<key>[^ ]+) (?<value>.*)$")) | from_entries)} end)]}'
    return 0
  fi
  local rec; rec="$(agenda_recurring | jq -r '.[] | "  every \(.everyMinutes) min  \(.kind)  \(.what)\(if .deploys then "  (can deploy)" else "" end)"')"
  [ -z "$rec" ] || printf 'Repeating:\n%s\n' "$rec"
  echo "Planned for the next $days day(s):"
  [ -n "$rows" ] || { echo "  nothing (deploys schedule daily, deploys prepare on, deploys deploy-at)"; return 0; }
  printf '%s\n' "$rows" | while IFS=$'\t' read -r e when k w dep why zs; do
    [ "$why" != - ] || why=""; [ "$zs" != - ] || zs=""
    if [ "$dep" = skip ]; then printf '  %s  %-10s skipped (schedule skip-next)%s\n' "$when" "$k" "${zs:+   ($zs)}"
    else printf '  %s  %-10s %s%s%s\n' "$when" "$k" "$w" "${zs:+   ($zs)}" "${why:+   CLOSED: $why (it would be refused)}"; fi
  done
}
