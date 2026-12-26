#!/bin/bash
# maintenance.sh — announce planned work on the status page: edits `maintenance` in statuspage.json.
#
#   maintenance.sh add --title "Short update" --start 2027-01-05T22:00:00Z --for 30m [--id x] [--note "…"] [--project API]...
#   maintenance.sh planned [--for 15m] [--title "Short update"]   a window for each deploy planned with `deploys deploy-at`
#   maintenance.sh end <id>                                       a window is over now (one not started yet is removed)
#   maintenance.sh list
#   any of them: --config statuspage.json (default)
#
# `planned` reads `deploys deploy-at list --json` and announces only projects the page shows. It owns the windows
# whose id starts with "planned-": run it before each statuspage.sh and a new plan appears, a cancelled one goes, and
# a window whose time has come stays until its end. Your own windows are never touched. Nothing here deploys, and
# nothing is published until statuspage.sh makes the page again.
#
# Env: DEPLOYS         the CLI to call (default: deploys on PATH)
#      STATUSPAGE_NOW  the time, in seconds since 1970 (tests; default: now)
set -euo pipefail
DEPLOYS="${DEPLOYS:-deploys}"
now="${STATUSPAGE_NOW:-$(date +%s)}"; case "$now" in ''|*[!0-9]*) echo "STATUSPAGE_NOW must be seconds since 1970." >&2; exit 1 ;; esac
config="statuspage.json"; cmd="" title="" start="" len="" id="" note="" projects='[]'
bad() { echo "maintenance: $*" >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --config|--title|--start|--for|--id|--note|--project) [ $# -ge 2 ] || bad "$1 needs a value" ;;
  esac
  case "$1" in
    --config) config="$2"; shift ;;
    --title) title="$2"; shift ;;
    --start) start="$2"; shift ;;
    --for) len="$2"; shift ;;
    --id) id="$2"; shift ;;
    --note) note="$2"; shift ;;
    --project) projects="$(jq -c --arg p "$2" '. + [$p]' <<<"$projects")"; shift ;;
    -h|--help) sed -n '2,/^set /p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 0 ;;
    -*) bad "unknown option $1" ;;
    *) if [ -z "$cmd" ]; then cmd="$1"; elif [ "$cmd" = end ] && [ -z "$id" ]; then id="$1"; else bad "unexpected \"$1\""; fi ;;
  esac
  shift
done
seconds() {  # 30m, 2h, 1h30m → seconds
  jq -ern --arg t "$1" '$t | capture("^((?<h>[0-9]{1,3})h)?((?<m>[0-9]{1,4})m)?$") | ((.h // "0" | tonumber) * 3600 + (.m // "0" | tonumber) * 60) | select(. > 0)' 2>/dev/null \
    || bad "--for takes a length like 30m, 2h or 1h30m"
}
[ -f "$config" ] || { echo "No config at $config. Start from integrations/statuspage/statuspage.example.json." >&2; exit 1; }
jq -e 'type == "object" and ((.maintenance // []) | type) == "array"' "$config" >/dev/null 2>&1 || { echo "$config is not a status page config (maintenance must be a list)." >&2; exit 1; }
# edit <jq filter> <args>...: written beside the file and moved into place, so a page made meanwhile never reads half a file.
edit() {
  local f="$1" t; shift
  t="$(mktemp "$config.XXXXXX")"
  if jq "$@" "$f" "$config" > "$t" && [ -s "$t" ] && chmod "$(stat -c %a "$config" 2>/dev/null || stat -f %Lp "$config")" "$t" && mv -f "$t" "$config"; then :
  else rm -f "$t"; echo "Could not write $config." >&2; exit 1; fi
}
case "$cmd" in
  add)
    [ -n "$title" ] || bad "add needs --title"
    [ -n "$start" ] && [ -n "$len" ] || bad "add needs --start 2027-01-05T22:00:00Z and --for 30m"
    s="$(jq -ern --arg s "$start" '$s | fromdateiso8601' 2>/dev/null)" || bad "--start must look like 2027-01-05T22:00:00Z (UTC)"
    n="$(seconds "$len")"; [ $((s + n)) -gt "$now" ] || bad "that window is already over"
    [ -n "$id" ] || id="window-$(jq -rn --argjson s "$s" '$s | strftime("%Y%m%d-%H%M")')"
    case "$id" in *[!A-Za-z0-9._-]*) bad "--id may hold letters, digits and . _ - only" ;; planned-*) bad "ids that start with planned- belong to \"maintenance.sh planned\"" ;; esac
    ! jq -e --arg id "$id" 'any(.maintenance // [] | .[]; .id == $id)' "$config" >/dev/null || bad "a window with the id $id exists (end it first, or give another --id)"
    # A name the page does not show would announce the window to nobody.
    unknown="$(jq -r --argjson p "$projects" '[.projects // [] | .[] | if type == "string" then ., (split("/") | last) else .name, .label end | select(. != null)] as $k | $p - $k | join(", ")' "$config")"
    [ -z "$unknown" ] || bad "not on this page: $unknown"
    edit '.maintenance = ((.maintenance // []) + [{id:$id, title:$t, start:($s | todate), end:($s + $n | todate)}
          + (if $note != "" then {note:$note} else {} end) + (if $p != [] then {projects:$p} else {} end)])' \
      --arg id "$id" --arg t "$title" --arg note "$note" --argjson s "$s" --argjson n "$n" --argjson p "$projects"
    echo "Announced: $title ($id). The page shows it when statuspage.sh runs next." ;;
  planned)
    n="$(seconds "${len:-15m}")"
    plans="$("$DEPLOYS" deploy-at list --json </dev/null)" && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$plans" \
      || { echo "The planned deploys could not be read; $config is left as it is." >&2; exit 1; }
    [ -n "$title" ] || title="$(jq -r 'if (.lang | if type == "array" then .[0] else . end) == "de" then "Kurze Aktualisierung" else "Short update" end' "$config")"
    # Only what the page shows, under the name it shows (the label). A window that has begun stays until its end, although
    # its plan is off the list by then; the ones that ended stay a week, as statuspage.sh lists them.
    edit '
      ([.projects // [] | .[] | if type == "string" then (if test("^[a-z][a-z0-9]*/[^/]") then {platform:split("/")[0], name:(split("/")[1:] | join("/"))} else {name:.} end)
          else {name, platform, label} end]) as $shown
      | def ts: (try fromdateiso8601 catch 0);
      ([$plans[] | select((.at | type) == "number" and .at + $n > $now) | . as $p
          | ([$shown[] | select(.name == $p.name and (.platform == null or .platform == $p.platform))][0]) as $s | select($s != null)
          | {id:("planned-\($p.at)-\($p.platform // "x")-\($p.name)" | gsub("[^A-Za-z0-9._-]"; "-")), title:$t, start:($p.at | todate), end:($p.at + $n | todate), projects:[$s.label // $s.name]}]) as $new
      | ([$new[].id]) as $ids
      | .maintenance = ([.maintenance // [] | .[] | select(((.id // "") | startswith("planned-") | not)
            or ((.id as $i | $ids | index($i)) == null and (.start | ts) <= $now and (.end | ts) > $now - 604800))] + $new)
      | if .maintenance == [] then del(.maintenance) else . end' \
      --argjson plans "$plans" --arg t "$title" --argjson n "$n" --argjson now "$now"
    echo "Windows from planned deploys: $(jq '[.maintenance // [] | .[] | select((.id // "") | startswith("planned-"))] | length' "$config")." ;;
  end)
    [ -n "$id" ] || bad "end needs the id of a window (maintenance.sh list)"
    jq -e --arg id "$id" 'any(.maintenance // [] | .[]; .id == $id)' "$config" >/dev/null || { echo "No window with the id $id." >&2; exit 1; }
    edit 'def ts: (try fromdateiso8601 catch 0);
      .maintenance |= map(if .id != $id then . elif (.start | ts) >= $now then empty elif (.end | ts) > $now then .end = ($now | todate) else . end)' \
      --arg id "$id" --argjson now "$now"
    echo "Ended: $id." ;;
  list)
    jq -r --argjson now "$now" 'def ts: (try fromdateiso8601 catch 0);
      (.maintenance // []) | if length == 0 then "No maintenance window." else .[]
        | "\(.id // "-")\t\(if (.end | ts) <= $now then "over" elif (.start | ts) <= $now then "active" else "scheduled" end)\t\(.start) – \(.end)\t\(.title)\(if (.projects // []) != [] then " (\(.projects | join(", ")))" else "" end)" end' "$config" ;;
  "") bad "say add, planned, end or list (--help)" ;;
  *) bad "unknown command $cmd (add, planned, end, list)" ;;
esac
