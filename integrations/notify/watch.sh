#!/bin/bash
# watch.sh — post each deploy that ended since the last run (from the journal) to chat or e-mail, routed per
# project and per event, held back in quiet hours, a burst grouped into one message. Deploys nothing.
#
#   integrations/notify/watch.sh              run it every few minutes (launchd, cron): posts what is new
#   integrations/notify/watch.sh --dry-run    print what would be posted; remembers nothing
#
# The first run only remembers where the journal ends and posts nothing, so turning it on never sends the past.
# What it reads: the journal of the Mac app and of `deploys` (DEPLOYS_JOURNAL, else the app's file), lines whose
# result is live, failed or rollback. Where it posts: the routes file, else the targets of notify.sh
# (DEPLOYS_NOTIFY_URL, _URLS, _URL_FILE, every format notify.sh knows, e-mail too).
#
# Routes ($DEPLOYS_CONFIG/notify-routes.json, or DEPLOYS_NOTIFY_ROUTES): the file names environment VARIABLES that
# hold the URLs, never a URL, so it can be shared and checked in.
#   {"routes": [
#      {"to": "OPS_CHAT_URL", "projects": ["api", "web-*"], "events": ["failed", "rolledback"]},
#      {"to": "TEAM_MAIL_URL", "format": "email"},
#      {"to": "DEPLOYS_NOTIFY_URL"}],
#    "quiet": {"from": "22:00", "to": "07:00", "except": ["failed"]}}
# Every route that matches gets the message. projects: names, `*` matches any text (default: all). events: live,
# failed, rolledback, failed-twice, slower, waiting (default: all). A route may have its own "quiet" (null: never quiet).
# Quiet hours: what is not in "except" waits and comes as one message after the quiet hours. The clock is
# DEPLOYS_NOTIFY_TZ, else DEPLOYS_TZ, else UTC.
# A burst: DEPLOYS_NOTIFY_BURST (default 3) or more messages for one target in one run become one list.
# Two more events a route can pick: failed-twice (a project failed again, the message says how often in a row) and
# slower (a build more than DEPLOYS_NOTIFY_SLOWER percent, default 40, over its usual time, as `deploys slowbuilds`
# sees it; 0 turns it off). And waiting: DEPLOYS_NOTIFY_REMIND_HOURS=24 reminds once of commits waiting longer.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../lib/post.sh
. "$here/../lib/post.sh"

config="${DEPLOYS_CONFIG:-$HOME/.config/deploys}"
dry=0 now="" journal="" routes_file="${DEPLOYS_NOTIFY_ROUTES:-}" state=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --journal) journal="${2:?--journal <file>}"; shift ;;
    --routes) routes_file="${2:?--routes <file>}"; shift ;;
    --state) state="${2:?--state <file>}"; shift ;;
    --now) now="${2:?--now <epoch seconds>}"; shift ;;   # for tests
    *) echo "Unknown option $1 (--dry-run, --journal <file>, --routes <file>, --state <file>)" >&2; exit 1 ;;
  esac
  shift
done
[ -n "$now" ] || now="$(date +%s)"
case "$now" in *[!0-9]*) echo "--now takes epoch seconds" >&2; exit 1 ;; esac
if [ -z "$journal" ]; then
  if [ -n "${DEPLOYS_JOURNAL:-}" ]; then journal="$DEPLOYS_JOURNAL"
  elif [ "$(uname)" = Darwin ]; then journal="$HOME/Library/Application Support/app.deploycenter.mac/journal.jsonl"
  else journal="$config/journal.jsonl"; fi
fi
[ -n "$state" ] || state="$config/notify-watch.json"
[ -n "$routes_file" ] || { [ ! -f "$config/notify-routes.json" ] || routes_file="$config/notify-routes.json"; }
tz="${DEPLOYS_NOTIFY_TZ:-${DEPLOYS_TZ:-UTC}}"
tz_ok=1; [[ "$tz" =~ ^[A-Za-z0-9/_+-]+$ ]] || tz_ok=0; case "$tz" in *..*|/*) tz_ok=0 ;; esac
[ "$tz_ok" = 1 ] || { echo "DEPLOYS_NOTIFY_TZ / DEPLOYS_TZ must be a zone name like Europe/Berlin" >&2; exit 1; }
burst="${DEPLOYS_NOTIFY_BURST:-3}"
case "$burst" in ''|*[!0-9]*|0|1) echo "DEPLOYS_NOTIFY_BURST must be a number of 2 or more" >&2; exit 1 ;; esac
lang="${DEPLOYS_LANG:-en}"; case "$lang" in en|de) ;; *) echo "DEPLOYS_LANG must be en or de" >&2; exit 1 ;; esac

# The routes, checked: a bad file says what is wrong instead of silently posting nowhere (or everywhere).
if [ -n "$routes_file" ]; then
  [ -f "$routes_file" ] || { echo "Routes file not found: $routes_file" >&2; exit 1; }
  routes="$(jq -c '
    def kind: . == "live" or . == "failed" or . == "rolledback" or . == "failed-twice" or . == "slower" or . == "waiting";
    def hhmm: type == "string" and test("^([01][0-9]|2[0-3]):[0-5][0-9]$");
    def quietok: . == null or (type == "object" and (.from | hhmm) and (.to | hhmm)
      and ((.except // []) | type == "array" and all(.[]; kind)));
    if type != "object" or (.routes | type) != "array" or (.routes | length) == 0 then error("needs \"routes\": a list of at least one route")
    elif (.quiet | quietok | not) then error("\"quiet\" needs \"from\" and \"to\" as HH:MM, \"except\" a list of events")
    else . end
    | .quiet as $q
    | .routes | to_entries | map(.key as $i | .value
      | if type != "object" or ((.to // "") | test("^[A-Z][A-Z0-9_]{0,63}$") | not) then error("route \($i + 1): \"to\" must name an environment variable, like OPS_CHAT_URL")
        elif ((.projects // []) | type != "array" or any(.[]; type != "string" or (test("^[A-Za-z0-9._:*-]{1,100}$") | not))) then error("route \($i + 1): \"projects\" must be a list of names (* for any text)")
        elif ((.events // []) | type != "array" or any(.[]; kind | not)) then error("route \($i + 1): \"events\" may hold live, failed, rolledback, failed-twice, slower, waiting")
        elif (.format != null and ((.format | type) != "string" or (.format | test("^[a-z]{1,20}$") | not))) then error("route \($i + 1): \"format\" must be a format name like slack")
        elif (has("quiet") and (.quiet | quietok | not)) then error("route \($i + 1): \"quiet\" needs \"from\" and \"to\" as HH:MM")
        else {id:"r\($i + 1)", to, format:(.format // ""), projects:(.projects // []), events:(.events // []),
              quiet:(if has("quiet") then .quiet else $q end)} end)' "$routes_file" 2>&1)" \
    || { echo "Routes file $routes_file: $(printf '%s' "$routes" | sed -n 's/^jq: error (at [^)]*): //p' | head -n 1)" >&2; exit 1; }
else
  routes='[{"id":"default","to":"","format":"","projects":[],"events":[],"quiet":null}]'
fi

# The URLs of one route, one per line. The default route: notify.sh's targets.
route_urls() {  # route_urls <variable name or empty>
  if [ -z "$1" ]; then webhook_urls; return; fi
  printf '%s\n' "${!1:-}" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sed '/^$/d'
}

mkdir -p "$(dirname "$state")"
lock="$state.lock"
if ! mkdir "$lock" 2>/dev/null; then
  # A lock older than 10 minutes is from a run that died.
  if [ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]; then rmdir "$lock" 2>/dev/null || true; mkdir "$lock" 2>/dev/null || exit 0
  else echo "Another run is posting; nothing done." >&2; exit 0; fi
fi
trap 'rmdir "$lock" 2>/dev/null || true' EXIT

lines='[]'
[ ! -s "$journal" ] || lines="$(tail -n 3000 "$journal" | jq -cRs '[split("\n")[] | select(length > 0) | . as $raw
  | (try fromjson catch null) | select(type == "object" and (.at | type) == "string")
  | {raw:$raw, at, t:(.at | try fromdateiso8601 catch null)} + . | select(.t != null)]')"
old='{}'; [ ! -s "$state" ] || old="$(jq -c 'if type == "object" then . else {} end' "$state" 2>/dev/null || echo '{}')"

if [ "$(jq -r 'has("lastAt")' <<<"$old")" != true ]; then
  [ "$dry" = 1 ] || jq -c '{lastAt:(map(.t) | max // 0), seen:((map(.t) | max) as $m | map(select(.t == $m) | .raw)), held:[]}' <<<"$lines" > "$state"
  echo "Watching the journal from now on; nothing posted the first time."
  exit 0
fi

# What is new, as events. A failure after a failure carries how many came in a row (event failed-twice).
found="$(jq -c --argjson old "$old" --argjson now "$now" '
  def plat: ascii_downcase | gsub("[^a-z0-9]"; "") | .[0:30];
  . as $all
  | ($old.lastAt // 0) as $last
  | map(select(.t > $last or (.t == $last and ((.raw as $r | $old.seen // [] | index($r)) == null)))) as $new
  | ([$last] + ($new | map(.t)) | max) as $mark
  | {lastAt:$mark,
     seen:(($old.seen // []) as $s | (if $mark == $last then $s else [] end) + ($new | map(select(.t == $mark) | .raw)) | unique),
     events:[$new[] | select(.t >= $now - 86400)
      | {live:"live", failed:"failed", rollback:"rolledback", rolledback:"rolledback"}[.result // ""] as $s
      # "cli" lines are chores of the CLI (disk, clean), not deploys.
      | select($s != null and (.name | type) == "string" and .platform != "cli")
      | select(.name | test("^[A-Za-z0-9._:-]{1,100}$"))
      | . as $line
      | {project:.name, status:$s, t:.t, alerts:[]}
        + (if (.platform | type) == "string" then {platform:(.platform | plat)} else {} end)
        + (if (.seconds | type) == "number" and .seconds > 0 then {duration:(.seconds | floor)} else {} end)
        + (if (.sha | type) == "string" and (.sha | test("^[0-9a-fA-F]{4,40}$")) then {commit:.sha} else {} end)
        + (if (.by | type) == "string" then {by:.by} else {} end)
      | if $s != "failed" then . else
          # The results of this project up to this line, newest last; the failures at the end are the streak.
          ([$all[] | select(.name == $line.name and ((.platform // "") | tostring | plat) == (($line.platform // "") | tostring | plat)
              and .t <= $line.t and (.result == "live" or .result == "failed"))] | map(.result) | reverse
           | (map(. == "failed") | index(false) // length)) as $n
          | if $n >= 2 then . + {failedInARow:$n, alerts:["failed-twice"]} else . end end]}' <<<"$lines")"

# A build much slower than usual (event slower): the same test as `deploys slowbuilds` (its slowbuilds_from:
# the median of the older timed builds of the last 30 days, at least 4 of them), for the new build alone.
slow_pct="${DEPLOYS_NOTIFY_SLOWER:-40}"
case "$slow_pct" in ''|*[!0-9]*) echo "DEPLOYS_NOTIFY_SLOWER must be a percent, like 40" >&2; exit 1 ;; esac
slowlib="$here/../../lib/x-slowbuilds.sh"
if [ -f "$slowlib" ] && [ "$slow_pct" != 0 ]; then
  # shellcheck source=../../lib/x-slowbuilds.sh
  . "$slowlib"
  i=0
  while IFS='|' read -r name t; do
    [ "$name" != - ] || { i=$((i + 1)); continue; }
    r="$(jq -r --arg n "$name" --argjson t "$t" '.[] | select(.name == $n and .t <= $t) | .raw' <<<"$lines" \
      | slowbuilds_from "$t" 30 1 "$slow_pct" "$name" 2>/dev/null \
      | jq -c '[.projects[] | select(.slower)][0] // empty' 2>/dev/null)" || r=""
    if [ -n "$r" ]; then
      found="$(jq -c --argjson i "$i" --argjson r "$r" '.events[$i] += {usualDuration:($r.usualSeconds | floor), slowerPercent:$r.percent} | .events[$i].alerts += ["slower"]' <<<"$found")"
    fi
    i=$((i + 1))
  done < <(jq -r '.events[] | if .status == "live" and .duration then "\(.project)|\(.t)" else "-|0" end' <<<"$found")
fi

# A reminder, once, for each project whose commits have waited longer than DEPLOYS_NOTIFY_REMIND_HOURS (event waiting;
# off by default). It asks `deploys changed` at most once an hour; a project is reminded again only after it went live
# and waits anew.
remind_h="${DEPLOYS_NOTIFY_REMIND_HOURS:-0}"
case "$remind_h" in ''|*[!0-9]*) echo "DEPLOYS_NOTIFY_REMIND_HOURS must be a number of hours (0: off)" >&2; exit 1 ;; esac
reminded="$(jq -c '.reminded // {}' <<<"$old")"; remind_at="$(jq -c '.remindCheckedAt // 0' <<<"$old")"
if [ "$remind_h" -gt 0 ] && [ $((now - remind_at)) -ge 3600 ]; then
  DEPLOYS="${DEPLOYS:-deploys}"
  # shellcheck source=../lib/projects.sh
  . "$here/../lib/projects.sh"
  if waiting="$(changed_projects 2>/dev/null)"; then
    r="$(jq -c --argjson now "$now" --argjson h "$remind_h" --argjson rem "$reminded" '
      [.[] | select((.name | type) == "string" and (.name | test("^[A-Za-z0-9._:-]{1,100}$")) and (.oldestPendingAt | type) == "number")
        | select($now - .oldestPendingAt >= $h * 3600) | . + {key:"\(.platform // ""):\(.name)"}] as $long
      | {reminded:($long | map({key, value:.oldestPendingAt}) | from_entries),
         events:[$long[] | select($rem[.key] != .oldestPendingAt)
           | {project:.name, status:"waiting", t:$now, alerts:[], waitingHours:((($now - .oldestPendingAt) / 3600) | floor)}
             + (if (.pendingCommits | type) == "number" then {pendingCommits} else {} end)
             + (if (.platform | type) == "string" and (.platform | test("^[a-z0-9]{1,30}$")) then {platform} else {} end)]}' <<<"$waiting")"
    reminded="$(jq -c .reminded <<<"$r")"; remind_at="$now"
    found="$(jq -c --argjson e "$(jq -c .events <<<"$r")" '.events += $e' <<<"$found")"
  else
    echo "Could not read what waits (deploys changed); no reminder this time." >&2
  fi
fi

# Each event with the routes it goes to, and whether it waits for the quiet hours to end. An event matches a
# route's "events" by its status or by an alert (failed-twice, slower).
plan="$(TZ="$tz" jq -c --argjson old "$old" --argjson routes "$routes" --argjson now "$now" '
  def glob: "^" + (gsub("(?<c>[.+?^${}()|\\[\\]\\\\])"; "\\\(.c)") | gsub("\\*"; ".*")) + "$";
  def mins: split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber);
  def inquiet($q): if $q == null then false else
      ($now | strflocaltime("%H:%M") | mins) as $m | ($q.from | mins) as $f | ($q.to | mins) as $t
      | if $f == $t then false elif $f < $t then ($m >= $f and $m < $t) else ($m >= $f or $m < $t) end end;
  def kinds: [.status] + (.alerts // []);
  . as $found
  | [(($old.held // [])[] | . + {wasHeld:true}), ($found.events[] as $e | $routes[]
        | select((.projects | length) == 0 or (.projects | any(. as $p | $e.project | test($p | glob))))
        | select((.events | length) == 0 or any(.events[]; . as $k | $e | kinds | index($k)))
        | $e + {route:.id})]
  | map(. as $x | ($routes[] | select(.id == $x.route)) as $r
        | . + {hold:(inquiet($r.quiet) and (any(($r.quiet.except // [])[]; . as $k | $x | kinds | index($k)) | not))})
  | {send:map(select(.hold | not) | del(.hold, .wasHeld)), held:map(select(.hold) | del(.hold, .wasHeld)),
     lastAt:$found.lastAt, seen:$found.seen}' <<<"$found")"
plan="$(jq -c --argjson rem "$reminded" --argjson at "$remind_at" '. + {reminded:$rem, remindCheckedAt:$at}' <<<"$plan")"

title() {  # title <event json>: the one line of a list
  jq -r --arg lang "$lang" '
    def pad: tostring | if length < 2 then "0" + . else . end;
    def dur: floor as $s | if $s >= 60 then "\($s / 60 | floor) min \($s % 60 | pad) s" else "\($s) s" end;
    (if $lang == "de" then {live:"ist live", failed:"fehlgeschlagen", rolledback:"zurückgerollt", waiting:"wartet seit"}
     else {live:"is live", failed:"failed", rolledback:"rolled back", waiting:"has waited for"} end) as $w
    | "\(.project) \($w[.status])" + (if .status == "waiting" then " \(.waitingHours) h" + (if .pendingCommits then
        (if $lang == "de" then " (\(.pendingCommits) Commits)" else " (\(.pendingCommits) commits)" end) else "" end) else "" end) + (if .duration then " (\(.duration | dur))" else "" end)
      + (if .commit then ", \(.commit[0:7])" else "" end) + (if .by then ", \(.by)" else "" end)
      + (if .failedInARow then (if $lang == "de" then " – \(.failedInARow) Mal in Folge" else " – \(.failedInARow) times in a row" end) else "" end)
      + (if .usualDuration then (if $lang == "de" then " – langsamer, sonst \(.usualDuration | dur)" else " – slower, usually \(.usualDuration | dur)" end) else "" end)' <<<"$1"
}

post_one() {  # posts $WEBHOOK_BODY to $url as $format (or prints it in a dry run)
  if [ "$dry" = 1 ]; then printf 'route: %s\nformat: %s\n%s\n' "${rto:-default}" "$format" "$WEBHOOK_BODY"; return 0; fi
  DEPLOYS_NOTIFY_PRIORITY="$prio" DEPLOYS_NOTIFY_TAGS="$tags" webhook_send "$url" "$format" || return 1
  echo "Posted ($format, route ${rto:-default})."
}

rc=0
while IFS='|' read -r rid rto rformat; do
  batch="$(jq -c --arg r "$rid" '[.send[] | select(.route == $r) | del(.route, .t, .alerts)]' <<<"$plan")"
  n="$(jq length <<<"$batch")"; [ "$n" -gt 0 ] || continue
  urls="$(route_urls "$rto")" || { rc=1; continue; }
  if [ -z "$urls" ]; then
    [ "$dry" = 1 ] && urls="(no url)" || { echo "Route ${rto:-default}: no URL (set ${rto:-DEPLOYS_NOTIFY_URL}); $n message(s) not posted" >&2; rc=1; continue; }
  fi
  # A failure among them: ntfy priority high, unless set.
  prio="${DEPLOYS_NOTIFY_PRIORITY:-}"; tags="${DEPLOYS_NOTIFY_TAGS:-}"
  if [ "$(jq 'any(.[]; .status == "failed")' <<<"$batch")" = true ]; then prio="${prio:-high}"; tags="${tags:-rotating_light}"; fi
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    if [ -n "$rformat" ]; then format="$rformat"; else format="$(webhook_format "$url")"; fi
    if [ "$n" -ge "$burst" ]; then
      # A burst: one list instead of n messages.
      if [ "$lang" = de ]; then text="Deploy Center: $n Deploys"; else text="Deploy Center: $n deploys"; fi
      while IFS= read -r ev; do text="$text
- $(title "$ev")"; done < <(jq -c '.[]' <<<"$batch")
      if webhook_body "$format" "$text" "${DEPLOYS_NOTIFY_LINK:-}" "Open"; then post_one || rc=1; else rc=1; fi
    else
      while IFS= read -r ev; do
        if webhook_event_body "$format" "$ev" "${DEPLOYS_NOTIFY_LINK:-}" "Open"; then post_one || rc=1; else rc=1; fi
      done < <(jq -c '.[]' <<<"$batch")
    fi
  done <<<"$urls"
done < <(jq -r '.[] | [.id, .to, .format] | join("|")' <<<"$routes")

held_n="$(jq '.held | length' <<<"$plan")"
[ "$held_n" = 0 ] || echo "Quiet hours: $held_n message(s) wait until they end."
[ "$dry" = 1 ] || { jq -c '{lastAt, seen, held, reminded, remindCheckedAt}' <<<"$plan" > "$state.$$" && mv "$state.$$" "$state"; }
exit "$rc"
