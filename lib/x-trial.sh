# shellcheck shell=bash
# lib/x-trial.sh — `deploys trial`: a week without auto-deploy, with a way back to exactly what was on before.
#
#   deploys trial start [--days 7] [--yes]   auto-deploy off for every project it is on for, and remember which
#   deploys trial [status]                   the day of the trial, what waits and what was saved so far (exit 0)
#   deploys trial end [--yes]                auto-deploy on again for the remembered projects, no others
#   deploys trial keep                       leave it off: only the note goes
#
# Without --yes start and end only list. Nothing happens by itself when the days are over: status says so. Turning auto-deploy
# on starts no build now; the next push does. The guard (`deploys guard`), when it is on, would turn it off again: end says so and
# leaves the guard alone. The note is trial.json. Sourced by deploys; uses SELF, CONFIG_DIR, atomic_write, require_write, die,
# die_usage, json.
# x-command: trial | a week with auto-deploy off everywhere, then the balance and a way back to exactly what was on before | deploys trial start [--days 7] [--yes] | [status] | end [--yes] | keep

TRIAL_USAGE="Usage: deploys trial start [--days 7] [--yes] | [status] [--json] | end [--yes] | keep"

trial_read() {  # the note, or nothing without a trial; a damaged one ends the command, it is the only list of the way back
  local f="$CONFIG_DIR/trial.json"
  [ -s "$f" ] || return 0
  jq -ce 'if (.projects | type) == "array" and (.startedAt | type) == "number" and (.days | type) == "number" then . else error end' "$f" 2>/dev/null \
    || die "$f could not be read (damaged JSON): it holds the projects to turn on again; fix it by hand."
}

# trial_switch <autodeploy-off|autodeploy-on>: stdin is a JSON array of {platform, name}; prints those that worked, as an array.
trial_switch() {
  local row pl nm done_='[]'
  while IFS= read -r row; do
    pl="$(jq -r .platform <<<"$row")"; nm="$(jq -r .name <<<"$row")"
    if "$SELF" "$pl" "$1" "$nm" </dev/null >&2; then done_="$(jq -c --argjson r "$row" '. + [$r]' <<<"$done_")"
    else echo "$pl/$nm: $1 did not work (see above)" >&2; fi
  done < <(jq -c '.[]' | jq -c '{platform, name}')
  echo "$done_"
}

x_trial_main() {
  local verb="${1:-status}" days=7 yes=0 note list rows ok rc=0 now led waiting out left
  [ "$#" = 0 ] || shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) [ "$verb" = start ] && [[ "${2:-}" =~ ^[1-9][0-9]?$ ]] || die_usage "--days takes 1 to 99, with start"; days="$2"; shift ;;
      --yes) case "$verb" in start|end) yes=1 ;; *) die_usage "$TRIAL_USAGE" ;; esac ;;
      *) die_usage "$TRIAL_USAGE" ;;
    esac
    shift
  done
  now="$(date +%s)"; note="$(trial_read)" || exit 1
  case "$verb" in
    start)
      [ -z "$note" ] || die "A trial runs already (deploys trial status); end or keep it first."
      list="$("$SELF" list --auto --json </dev/null)" || die "Not every project could be read, so the way back would not be complete. Nothing was changed."
      rows="$(jq -c 'map({platform, name})' <<<"$list")"
      [ "$rows" != '[]' ] || { echo "Auto-deploy is off everywhere already: there is nothing to try."; return 0; }
      if [ "$yes" != 1 ]; then
        echo "Would turn auto-deploy off for $days day(s), and remember these for the way back:"; jq -r '.[] | "  \(.platform)/\(.name)"' <<<"$rows"
        echo "Do it: deploys trial start --days $days --yes"; return 0
      fi
      require_write "trial start"
      # The note first, with every project: a stop halfway must not lose the way back.
      jq -n --argjson at "$now" --argjson d "$days" --argjson p "$rows" '{startedAt: $at, days: $d, projects: $p}' | atomic_write "$CONFIG_DIR/trial.json" || die "Could not write $CONFIG_DIR/trial.json; nothing was changed."
      ok="$(trial_switch autodeploy-off <<<"$rows")"
      if [ "$ok" = '[]' ]; then rm -f "$CONFIG_DIR/trial.json"; die "Auto-deploy could not be turned off for any project; no trial was started."; fi
      jq -n --argjson at "$now" --argjson d "$days" --argjson p "$ok" '{startedAt: $at, days: $d, projects: $p}' | atomic_write "$CONFIG_DIR/trial.json" || die "Could not write $CONFIG_DIR/trial.json."
      echo "Auto-deploy is off for $(jq length <<<"$ok") project(s). Deploy by hand (deploys deploy-changed), and look again with deploys trial in $days day(s)."
      [ "$ok" = "$rows" ] || return 1 ;;
    status)
      [ -n "$note" ] || { if [ "${json:-0}" = 1 ]; then echo '{"running":false}'; else echo "No trial runs. Start one: deploys trial start"; fi; return 0; }
      led="$("$SELF" ledger --json </dev/null 2>/dev/null)" || true; jq -e '(.total | type) == "object"' <<<"${led:-x}" >/dev/null 2>&1 || led=null
      waiting="$("$SELF" changed --json </dev/null 2>/dev/null | jq 'if type == "array" then length else null end' 2>/dev/null)" && [ -n "$waiting" ] || waiting=null
      # Only the trial's own projects, and only pushes since its first day: the ledger goes back to when a project first went off.
      out="$(jq -c --argjson now "$now" --argjson l "$led" --argjson w "$waiting" '(.startedAt | strftime("%Y-%m-%d")) as $day
        | (.projects | map("\(.platform)/\(.name)")) as $mine
        | {running: true, day: ([(($now - .startedAt) / 86400 | floor) + 1, 1] | max), days, over: ($now >= .startedAt + .days * 86400), projects, waiting: $w}
        + (if $l == null then {skipped: null, usd: null} else
            [$l.projects[] | select("\(.platform)/\(.name)" as $k | $mine | index($k)) | . + {n: ([(.skippedDays // [])[] | select(.day >= $day) | .n] | add // 0)}] as $p
            | {skipped: ([$p[].n] | add // 0), usd: (if any($p[]; .n > 0 and .usdPerBuild == null) then null else ([$p[] | .n * (.usdPerBuild // 0)] | add // 0 | . * 100 | round / 100) end)} end)' <<<"$note")"
      if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
      jq -r '(if .over then "The trial of \(.days) day\(if .days == 1 then "" else "s" end) is over." else "Day \(.day) of \(.days) without auto-deploy (\(.projects | length) project\(if (.projects | length) == 1 then "" else "s" end))." end),
        "  Builds not run: \(.skipped // "unknown")\(if .usd != null and .usd > 0 then ", about $\(.usd) (estimate)" else "" end)",
        "  Waiting to go live: \(.waiting // "unknown")\(if (.waiting // 0) > 0 then " (deploys deploy-changed)" else "" end)",
        "  Stay with it: deploys trial keep   Back to before: deploys trial end"' <<<"$out" ;;
    end)
      [ -n "$note" ] || die "No trial runs, so there is nothing to turn back on."
      rows="$(jq -c .projects <<<"$note")"
      if [ "$yes" != 1 ]; then
        echo "Would turn auto-deploy on again for the projects it was on for before (every push builds again):"; jq -r '.[] | "  \(.platform)/\(.name)"' <<<"$rows"
        echo "Do it: deploys trial end --yes"; return 0
      fi
      require_write "trial end"
      ok="$(trial_switch autodeploy-on <<<"$rows")"
      left="$(jq -c --argjson ok "$ok" '. - $ok' <<<"$rows")"
      if [ "$left" = '[]' ]; then rm -f "$CONFIG_DIR/trial.json"
      else jq --argjson p "$left" '.projects = $p' <<<"$note" | atomic_write "$CONFIG_DIR/trial.json" || die "Could not write $CONFIG_DIR/trial.json."; rc=1; fi
      echo "Auto-deploy is on again for $(jq length <<<"$ok") project(s).$([ "$rc" = 0 ] || echo " $(jq length <<<"$left") did not work and stay on the list: deploys trial end --yes")"
      ! "$SELF" guard status --json </dev/null 2>/dev/null | jq -e '.enabled == true' >/dev/null 2>&1 \
        || echo "The guard is on and turns auto-deploy off again: deploys autodeploy allow, or deploys guard schedule off."
      return "$rc" ;;
    keep)
      [ -n "$note" ] || die "No trial runs."
      require_write "trial keep"
      rm -f "$CONFIG_DIR/trial.json"; echo "Auto-deploy stays off. The list for the way back is gone; single projects: deploys <platform> autodeploy-on <project>." ;;
    *) die_usage "$TRIAL_USAGE" ;;
  esac
}
