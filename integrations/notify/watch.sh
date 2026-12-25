#!/bin/bash
# watch.sh — post each deploy that ended since the last run (from the journal) to chat or e-mail, routed per
# project and per event, held back in quiet hours, a burst grouped into one message. Deploys nothing.
#
#   integrations/notify/watch.sh              run it every few minutes (launchd, cron): posts what is new
#   integrations/notify/watch.sh --dry-run    print what would be posted; remembers nothing
#
# The first run only remembers where the journal ends and posts nothing, so turning it on never sends the past.
# What it reads: the journal of the Mac app and of `deploys` (DEPLOYS_JOURNAL, else the app's file), lines whose
# result is live, failed or rollback, and the deploys refused until someone approves them (event approval). Where it posts: the routes file, else the targets of notify.sh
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
# failed, rolledback, failed-twice, slower, waiting, approval, escalated, forced (default: all). A route may have its own "quiet" (null: never quiet).
# Quiet hours: what is not in "except" waits and comes as one message after the quiet hours. The clock is
# DEPLOYS_NOTIFY_TZ, else DEPLOYS_TZ, else UTC.
# A burst: DEPLOYS_NOTIFY_BURST (default 3) or more messages for one target in one run become one list.
# Two more events a route can pick: failed-twice (a project failed again, the message says how often in a row) and
# slower (a build more than DEPLOYS_NOTIFY_SLOWER percent, default 40, over its usual time, as `deploys slowbuilds`
# sees it; 0 turns it off). And waiting: DEPLOYS_NOTIFY_REMIND_HOURS=24 reminds once of commits waiting longer.
# One project quieter for everyone who gets these: deploys notify-rule set shop-web failures|none [--until <date>].
# escalated: DEPLOYS_NOTIFY_ESCALATE_AFTER=30 posts a failure again when it is still not fixed 30 minutes later.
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
# A zone the system does not know would read the clock as UTC and hold messages at the wrong hours, without a word.
if [ "$tz" != UTC ] && [ -d /usr/share/zoneinfo ] && [ ! -f "/usr/share/zoneinfo/$tz" ]; then
  echo "Unknown time zone $tz (DEPLOYS_NOTIFY_TZ / DEPLOYS_TZ); a name like Europe/Berlin" >&2; exit 1
fi
burst="${DEPLOYS_NOTIFY_BURST:-3}"
case "$burst" in ''|*[!0-9]*|0|1) echo "DEPLOYS_NOTIFY_BURST must be a number of 2 or more" >&2; exit 1 ;; esac
lang="${DEPLOYS_LANG:-en}"; case "$lang" in en|de) ;; *) echo "DEPLOYS_LANG must be en or de" >&2; exit 1 ;; esac

# The routes, checked: a bad file says what is wrong instead of silently posting nowhere (or everywhere).
if [ -n "$routes_file" ]; then
  [ -f "$routes_file" ] || { echo "Routes file not found: $routes_file" >&2; exit 1; }
  routes="$(jq -c '
    def kind: . == "live" or . == "failed" or . == "rolledback" or . == "failed-twice" or . == "slower" or . == "waiting" or . == "approval" or . == "escalated" or . == "forced";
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
        elif ((.events // []) | type != "array" or any(.[]; kind | not)) then error("route \($i + 1): \"events\" may hold live, failed, rolledback, failed-twice, slower, waiting, approval, escalated, forced")
        elif (.format != null and ((.format | type) != "string" or (.format | test("^[a-z]{1,20}$") | not))) then error("route \($i + 1): \"format\" must be a format name like slack")
        elif (has("quiet") and (.quiet | quietok | not)) then error("route \($i + 1): \"quiet\" needs \"from\" and \"to\" as HH:MM")
        else {id:({to, format:(.format // ""), projects:(.projects // []), events:(.events // [])} | tojson), n:($i + 1), to, format:(.format // ""), projects:(.projects // []), events:(.events // []),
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
# The lock holds the pid of its run. It is taken over when that run is gone (or, with no pid in it, after
# 10 minutes), and after DEPLOYS_NOTIFY_LOCK_MINUTES (default 60) whatever its pid says: after a crash or a reboot the
# pid can belong to another process by now, and a run takes seconds, so the lock would otherwise block for good.
# Taken over with one mv (only one of two runs can win it); a run removes only its own lock.
lock_max="${DEPLOYS_NOTIFY_LOCK_MINUTES:-60}"; case "$lock_max" in ''|*[!0-9]*|0) lock_max=60 ;; esac
if ! mkdir "$lock" 2>/dev/null; then
  owner="$(cat "$lock/pid" 2>/dev/null || true)"
  case "$owner" in ''|*[!0-9]*) owner="" ;; esac
  if { [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; } || { [ -z "$owner" ] && [ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]; } \
     || [ -n "$(find "$lock" -maxdepth 0 -mmin "+$lock_max" 2>/dev/null)" ]; then
    mv "$lock" "$lock.stale.$$" 2>/dev/null || { echo "Another run is posting; nothing done." >&2; exit 0; }
    rm -rf "$lock.stale.$$"
    mkdir "$lock" 2>/dev/null || { echo "Another run is posting; nothing done." >&2; exit 0; }
  else echo "Another run is posting${owner:+ (pid $owner)}; nothing done." >&2; exit 0; fi
fi
echo "$$" > "$lock/pid"
trap '[ "$(cat "$lock/pid" 2>/dev/null)" != "$$" ] || rm -rf "$lock"' EXIT

old='{}'
if [ -s "$state" ]; then
  old="$(jq -c 'if type == "object" then . else error("not an object") end' "$state" 2>/dev/null)" || {
    echo "watch: $state is damaged and is read as empty (events since the last good run are not posted); it is written again now." >&2; old='{}'; }
fi
take=3000; lines='[]'
# From where the last run ended: when the 3000 newest lines start after it (a busy journal), read further back.
last="$(jq -r '.lastAt // 0' <<<"$old")"; case "$last" in ''|*[!0-9]*) last=0 ;; esac
while [ -s "$journal" ] && [ "$take" -lt 96000 ] && [ "$(wc -l < "$journal" | tr -d ' ')" -gt "$take" ] && [ "$last" -gt 0 ]; do
  # sed reads to the end: head would close the pipe early, and tail's SIGPIPE ends the whole run (pipefail).
  first="$(tail -n "$take" "$journal" | sed -n 1p | jq -r '.at // empty | try fromdateiso8601 catch 0' 2>/dev/null)"
  case "$first" in ''|*[!0-9]*) break ;; esac
  [ "$first" -gt $((last - 600)) ] || break
  take=$((take * 2))
done
[ ! -s "$journal" ] || lines="$(tail -n "$take" "$journal" | jq -cRs '[split("\n")[] | select(length > 0) | . as $raw
  | (try fromjson catch null) | select(type == "object" and (.at | type) == "string")
  | {raw:$raw, at, t:(.at | try fromdateiso8601 catch null)} + . | select(.t != null)
  # A deploy forced past a gate (--force "why"). The app writes "forced" instead of "live" once it is live, and says so
  # inside the detail of a failed one (app/Store.swift); a "forced" line of the CLI only says it was started.
  | (.detail // "" | tostring) as $d
  | if .result == "forced" and ($d | test("^(Deployed inside the deploy window|Im Deploy-Fenster deployt): ")) then . + {result:"live", forced:true}
    elif .result == "failed" and ($d | test("(Forced inside the deploy window|Im Deploy-Fenster erzwungen) \\(")) then . + {forced:true}
    else .forced = (.result == "forced") end] | to_entries | map(.value + {i:.key})')"

if [ "$(jq -r 'has("lastAt")' <<<"$old")" != true ]; then
  [ "$dry" = 1 ] || { jq -c '{lastAt:(map(.t) | max // 0), seen:((map(.t) | max // 0) as $m | map(select(.t > $m - 600) | .raw)), held:[]}' <<<"$lines" > "$state.$$" \
    && mv "$state.$$" "$state" || { rm -f "$state.$$"; exit 1; }; }
  echo "Watching the journal from now on; nothing posted the first time."
  exit 0
fi

# What is new, as events. The app stamps a line before it is written, so a line can come in a little after a later
# one: the last 10 minutes are looked at again, and the lines of them already seen are skipped by their text.
# A failure after a failure carries how many came in a row (event failed-twice).
found="$(jq -c --argjson old "$old" --argjson now "$now" '
  def plat: ascii_downcase | gsub("[^a-z0-9]"; "") | .[0:30];
  . as $all
  | ($old.lastAt // 0) as $last
  | ($old.seen // []) as $seen
  | map(select(.t > $last - 600 and (.raw as $r | $seen | index([$r])) == null)) as $new
  | ([$last] + ($new | map(.t)) | max) as $mark
  | {lastAt:$mark,
     # What is older than a day (the Mac slept) is not posted any more; it is counted and said.
     expired:([$new[] | select(.t < $now - 86400 and (.result == "live" or .result == "failed" or .result == "rollback" or .result == "rolledback" or .result == "forced") and .platform != "cli")] | length),
     seen:([$all[] | select(.t > $mark - 600) | .raw] | unique),
     events:[$new[] | select(.t >= $now - 86400)
      # A production deploy refused for missing approvals (lib/team.sh writes it as skipped, with what it needs):
      # event approval, with the pull request to approve as its link (", from g of N groups" with approvalsFromGroups).
      | (if .result == "skipped" then ((.detail // "") | tostring
          | capture("^Waiting for approval: (?<h>[0-9]+) of (?<n>[0-9]+)(, from [0-9]+ of [0-9]+ groups)? for (?<c>[0-9a-f]{7,40})( \\((?<u>[^ ()]*)\\))?$")?) else null end) as $ap
      | (if $ap then "approval" else {live:"live", failed:"failed", rollback:"rolledback", rolledback:"rolledback", forced:"forced"}[.result // ""] end) as $s
      # "cli" lines are chores of the CLI (disk, clean), not deploys.
      | select($s != null and (.name | type) == "string" and .platform != "cli")
      | select(.name | test("^(?=.{1,100}$)[A-Za-z0-9._:-]+(/[A-Za-z0-9._-]+)?$"))
      | . as $line
      | {project:.name, status:$s, t:.t, alerts:(if .forced then ["forced"] else [] end)}
        # Why it was forced, with the gate it passed, as the journal has it: keys and logins in a URL are masked again.
        + (if .forced then {forcedReason:(.detail // "" | tostring | gsub("[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069]+"; " ")
             | gsub("://[^/@ ]*@"; "://[masked]@") | gsub("[A-Za-z0-9_-]{24,}"; "[masked]") | .[0:240])} else {} end)
        + (if (.platform | type) == "string" then {platform:(.platform | plat)} else {} end)
        + (if (.seconds | type) == "number" and .seconds > 0 then {duration:(.seconds | floor)} else {} end)
        + (if (.sha | type) == "string" and (.sha | test("^[0-9a-fA-F]{4,40}$")) then {commit:.sha} else {} end)
        + (if (.by | type) == "string" then {by:.by} else {} end)
        # The pull requests it took live (lib/x-shipped.sh), cut here: an event travels as a jq argument.
        + (if $s == "live" and (.prs | type) == "array" and (.prs | length) > 0
           then {prs:[.prs[0:10][] | objects | {n, title:(.title | if type == "string" then .[0:80] else "" end)}]}
             + (if (.prs | length) > 10 then {prsMore:((.prs | length) - 10)} else {} end)
             + (if .prsPartial == true then {prsPartial:true} else {} end) else {} end)
        + (if $ap then {approvalsHave:($ap.h | tonumber), approvalsNeeded:($ap.n | tonumber), commit:$ap.c} + (if ($ap.u // "") | test("^https://github\\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[0-9]+$") then {url:$ap.u} else {} end) else {} end)
      | if $s != "failed" then . else
          # The results of this project up to this line, newest last; the failures at the end are the streak.
          ([$all[] | select(.name == $line.name and ((.platform // "") | tostring | plat) == (($line.platform // "") | tostring | plat)
              and .i <= $line.i and (.result == "live" or .result == "failed"))] | map(.result) | reverse
           | (map(. == "failed") | index(false) // length)) as $n
          | if $n >= 2 then .failedInARow = $n | .alerts += ["failed-twice"] else . end end]}' <<<"$lines")"

expired="$(jq -r '.expired // 0' <<<"$found")"
[ "$expired" = 0 ] || echo "$expired event(s) older than 24 h were not posted." >&2

# A refused deploy is asked for once a day per commit: trying again (or from two Macs) posts nothing new.
asked="$(jq -c --argjson now "$now" '(.approvalSent // {}) | if type == "object" then with_entries(select((.value | type) == "number" and .value > $now - 86400)) else {} end' <<<"$old")"
found="$(jq -c --argjson a "$asked" '
  (reduce .events[] as $e ({out:[], a:$a};
    if $e.status != "approval" then .out += [$e]
    elif .a["\($e.project)@\($e.commit)"] then .
    else .out += [$e] | .a["\($e.project)@\($e.commit)"] = $e.t end)) as $r
  | .events = $r.out | .approvalSent = $r.a' <<<"$found")"
asked="$(jq -c '.approvalSent' <<<"$found")"

# A build much slower than usual (event slower): the same test as `deploys slowbuilds` (its slowbuilds_from:
# the median of the older timed builds of the last 30 days, at least 4 of them), for the new build alone.
slow_pct="${DEPLOYS_NOTIFY_SLOWER:-40}"
case "$slow_pct" in ''|*[!0-9]*) echo "DEPLOYS_NOTIFY_SLOWER must be a percent, like 40" >&2; exit 1 ;; esac
slowlib="$here/../../lib/x-slowbuilds.sh"
if [ -f "$slowlib" ] && [ "$slow_pct" != 0 ]; then
  # shellcheck source=../../lib/x-slowbuilds.sh
  . "$slowlib"
  i=0
  while IFS='|' read -r name t plat; do
    [ "$name" != - ] || { i=$((i + 1)); continue; }
    # Only this platform's builds: a project of the same name elsewhere has its own usual time. The lines as read
    # above, not their raw text: a forced deploy that went live counts as a build.
    r="$(jq -r --arg n "$name" --argjson t "$t" --arg p "$plat" '.[] | select(.name == $n and .t <= $t
        and ((.platform // "") | tostring | ascii_downcase | gsub("[^a-z0-9]"; "") | .[0:30]) == $p) | del(.raw) | tojson' <<<"$lines" \
      | slowbuilds_from "$t" 30 1 "$slow_pct" "$name" 2>/dev/null \
      | jq -c '[.projects[] | select(.slower)][0] // empty' 2>/dev/null)" || r=""
    if [ -n "$r" ]; then
      found="$(jq -c --argjson i "$i" --argjson r "$r" '.events[$i] += {usualDuration:($r.usualSeconds | floor), slowerPercent:$r.percent} | .events[$i].alerts += ["slower"]' <<<"$found")"
    fi
    i=$((i + 1))
  done < <(jq -r '.events[] | if .status == "live" and .duration then "\(.project)|\(.t)|\(.platform // "")" else "-|0|" end' <<<"$found")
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
    # A project listed without its oldest waiting commit (the GitHub budget was low) keeps its record: only a project
    # that no longer waits at all has gone live, and only then is it reminded again later.
    r="$(jq -c --argjson now "$now" --argjson h "$remind_h" --argjson rem "$reminded" '
      [.[] | select((.name | type) == "string" and (.name | test("^(?=.{1,100}$)[A-Za-z0-9._:-]+(/[A-Za-z0-9._-]+)?$"))) | . + {key:"\(.platform // ""):\(.name)"}] as $all
      | [$all[] | select((.oldestPendingAt | type) == "number" and $now - .oldestPendingAt >= $h * 3600)] as $long
      | {reminded:(($long | map({key, value:.oldestPendingAt}) | from_entries)
           + ([$all[] | select((.oldestPendingAt | type) != "number" and $rem[.key] != null) | {key, value:$rem[.key]}] | from_entries)),
         events:[$long[] | select($rem[.key] != .oldestPendingAt)
           | {project:.name, status:"waiting", t:$now, alerts:[], waitingHours:((($now - .oldestPendingAt) / 3600) | floor)}
             + (if (.pendingCommits | type) == "number" then {pendingCommits} else {} end)
             + (if (.platform | type) == "string" and (.platform | test("^[a-z0-9]{1,30}$")) then {platform} else {} end)]}' <<<"$waiting")"
    reminded="$(jq -c .reminded <<<"$r")"; remind_at="$now"
    found="$(jq -c --argjson e "$(jq -c .events <<<"$r")" '.events += $e' <<<"$found")"
  else
    # Asked again in an hour, not at every run.
    remind_at="$now"; echo "Could not read what waits (deploys changed); no reminder this time." >&2
  fi
fi

# Escalation (IDEEN-12 E #52, off by default): a project whose newest result is still a failure
# DEPLOYS_NOTIFY_ESCALATE_AFTER minutes later is posted once more, as a failure with the alert "escalated" (a route can
# pick it: "events": ["escalated"]), for example to a second chat or the person on call. Once per failure; a deploy that
# goes live clears it. Failures older than a day are not escalated.
esc_min="${DEPLOYS_NOTIFY_ESCALATE_AFTER:-0}"
case "$esc_min" in ''|*[!0-9]*) echo "DEPLOYS_NOTIFY_ESCALATE_AFTER must be a number of minutes (0: off)" >&2; exit 1 ;; esac
escalated="$(jq -c '(.escalated // {}) | if type == "object" then . else {} end' <<<"$old")"
if [ "$esc_min" -gt 0 ]; then
  r="$(jq -c --argjson now "$now" --argjson m "$esc_min" --argjson esc "$escalated" '
    def plat: ascii_downcase | gsub("[^a-z0-9]"; "") | .[0:30];
    [.[] | select((.result == "live" or .result == "failed") and (.name | type) == "string" and .platform != "cli"
        and (.name | test("^(?=.{1,100}$)[A-Za-z0-9._:-]+(/[A-Za-z0-9._-]+)?$")))
      | . + {key:"\((.platform // "") | tostring | plat):\(.name)"}]
    | group_by(.key) | map(max_by(.t)) | map(select(.result == "failed" and .t >= $now - 86400)) as $open
    | {escalated:($open | map(select($now - .t >= $m * 60 or $esc[.key] == .t) | {key, value:.t}) | from_entries),
       events:[$open[] | select($now - .t >= $m * 60 and $esc[.key] != .t)
         | {project:.name, status:"failed", t:$now, alerts:["escalated"], failingMinutes:((($now - .t) / 60) | floor)}
           + (if (.platform | type) == "string" then {platform:(.platform | plat)} else {} end)
           + (if (.sha | type) == "string" and (.sha | test("^[0-9a-fA-F]{4,40}$")) then {commit:.sha} else {} end)]}' <<<"$lines")"
  escalated="$(jq -c '.escalated' <<<"$r")"
  found="$(jq -c --argjson e "$(jq -c .events <<<"$r")" '.events += $e' <<<"$found")"
fi

# A project's own rule (`deploys notify-rule`, notify-rules.json, lib/x-notify-rule.sh): "none" posts nothing, "failures" only
# what went wrong or waits for a person. A rule whose last day is over does not count.
if [ -s "$config/notify-rules.json" ]; then
  found_all="$found"
  found="$(TZ="$tz" jq -c --slurpfile r "$config/notify-rules.json" --argjson now "$now" '($now | strflocaltime("%Y-%m-%d")) as $t
    | (($r[0].rules // {}) | if type == "object" then . else {} end) as $rules
    | .events |= map(. as $e | ([$rules | to_entries[] | select((.value | type) == "object" and (.value.until // "9999") >= $t)
          | select(.key == $e.project or ((.key | endswith("*")) and (.key[:-1] as $p | $e.project | startswith($p))))]
        | max_by([(.key == $e.project), (.key | length)]) | if . then .value.level else null end) as $l
      | select($l != "none" and ($l != "failures" or (.status | IN("failed", "rolledback", "approval", "forced")) or ((.alerts // []) | index("forced")))))' <<<"$found" 2>/dev/null)" \
    || { echo "watch: $config/notify-rules.json could not be read; its rules do not count this time." >&2; found="$found_all"; }
fi

# Who looks after the project (`deploys owners`, owners.json; IDEEN-12 E #48): named in the message as "Owner". The most
# exact entry wins: platform:name, then the name, then the longest prefix with *.
owners='{}'; [ ! -s "$config/owners.json" ] || owners="$(jq -c '(.owners // {}) | if type == "object" then with_entries(select((.value | type) == "string"
  and (.value | length) >= 1 and (.value | length) <= 60 and (.value | test("[\u0000-\u001f]") | not))) else {} end' "$config/owners.json" 2>/dev/null || echo '{}')"
if [ "$owners" != '{}' ]; then
  found="$(jq -c --argjson o "$owners" '.events |= map(. as $e
    | ($o["\($e.platform // ""):\($e.project)"] // $o[$e.project]
       // ([$o | to_entries[] | select(.key | endswith("*")) | select(.key[:-1] as $p | $e.project | startswith($p))] | max_by(.key | length) | .value?)) as $w
    | if $w then . + {owner:$w} else . end)' <<<"$found")"
  # An owner who is away (`deploys deputies`, deputies.json): the stand-in for today is named with them, "team-web (away: sam)".
  if [ -s "$config/deputies.json" ]; then
    found="$(TZ="$tz" jq -c --slurpfile d "$config/deputies.json" --argjson now "$now" '($now | strflocaltime("%Y-%m-%d")) as $t | (($d[0].deputies // {}) | if type == "object" then . else {} end) as $d
      | .events |= map(if .owner and (($d[.owner] | type) == "object") and (($d[.owner].deputy | type) == "string") then
          $d[.owner] as $x
          | if (($x.from // "") != "" and $x.from > $t) or (($x.until // "") != "" and $x.until < $t)
              or ($x.deputy | length) < 1 or ($x.deputy | length) > 60 or ($x.deputy | test("[\u0000-\u001f]")) then .
            else .owner = "\(.owner) (away: \($x.deputy))" end
        else . end)' <<<"$found" 2>/dev/null || printf '%s' "$found")"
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
  # Held (or not yet delivered) messages: none older than a day, and only for a route that is still there; a
  # changed or removed route does not pass its messages on to another (they are counted as dropped).
  | [($old.held // [])[] | select((.t // 0) >= $now - 86400)] as $kept
  | ($kept | map(select(.route as $r | $routes | any(.id == $r) | not)) | length) as $dropped
  | [($kept[] | select(.route as $r | $routes | any(.id == $r)) | . + {wasHeld:true}), ($found.events[] as $e | $routes[]
        | select((.projects | length) == 0 or (.projects | any(. as $p | $e.project | test($p | glob))))
        | select((.events | length) == 0 or any(.events[]; . as $k | $e | kinds | index($k)))
        | $e + {route:.id})]
  | map(. as $x | ($routes[] | select(.id == $x.route)) as $r
        | . + {hold:(inquiet($r.quiet) and (any(($r.quiet.except // [])[]; . as $k | $x | kinds | index($k)) | not))})
  | {send:map(select(.hold | not) | del(.hold, .wasHeld)), held:map(select(.hold) | del(.hold, .wasHeld)),
     dropped:$dropped, lastAt:$found.lastAt, seen:$found.seen}' <<<"$found")"
plan="$(jq -c --argjson rem "$reminded" --argjson at "$remind_at" --argjson sent "$asked" --argjson esc "$escalated" '. + {reminded:$rem, remindCheckedAt:$at, approvalSent:$sent, escalated:$esc}' <<<"$plan")"

title() {  # title <event json>: the one line of a list
  jq -r --arg lang "$lang" '
    def pad: tostring | if length < 2 then "0" + . else . end;
    def dur: floor as $s | if $s >= 60 then "\($s / 60 | floor) min \($s % 60 | pad) s" else "\($s) s" end;
    (if $lang == "de" then {live:"ist live", failed:"fehlgeschlagen", rolledback:"zurückgerollt", waiting:"wartet seit", approval:"wartet auf Freigabe", forced:"wurde erzwungen"}
     else {live:"is live", failed:"failed", rolledback:"rolled back", waiting:"has waited for", approval:"waits for approval", forced:"was forced"} end) as $w
    | "\(.project) \($w[.status])" + (if .status == "waiting" then " \(.waitingHours) h" + (if .pendingCommits then
        (if $lang == "de" then " (\(.pendingCommits) Commits)" else " (\(.pendingCommits) commits)" end) else "" end) else "" end) + (if .duration then " (\(.duration | dur))" else "" end)
      + (if .approvalsNeeded then " (\(.approvalsHave) / \(.approvalsNeeded))" else "" end)
      + (if .commit then ", \(.commit[0:7])" else "" end) + (if .by then ", \(.by)" else "" end) + (if .owner then " (\(.owner))" else "" end)
      + (if .failedInARow then (if $lang == "de" then " – \(.failedInARow) Mal in Folge" else " – \(.failedInARow) times in a row" end) else "" end)
      + (if .failingMinutes then (if $lang == "de" then " – seit \(.failingMinutes) min nicht behoben" else " – still failing after \(.failingMinutes) min" end) else "" end)
      + (if .usualDuration then (if $lang == "de" then " – langsamer, sonst \(.usualDuration | dur)" else " – slower, usually \(.usualDuration | dur)" end) else "" end)
      + (if .forcedReason then (if $lang == "de" then " – erzwungen: " else " – forced: " end) + .forcedReason else "" end)' <<<"$1"
}

post_one() {  # posts $WEBHOOK_BODY to $url as $format (or prints it in a dry run)
  if [ "$dry" = 1 ]; then printf 'route: %s\nformat: %s\n%s\n' "${rto:-default}" "$format" "$WEBHOOK_BODY"; return 0; fi
  DEPLOYS_NOTIFY_PRIORITY="$prio" DEPLOYS_NOTIFY_TAGS="$tags" webhook_send "$url" "$format" || return 1
  echo "Posted ($format, route ${rto:-default})."
}

# A message that reached none of its route's targets is kept (with the held ones) and tried again at the next
# run, for up to a day; one that reached some of them is not sent again to those.
rc=0; retry='[]'
keep() { retry="$(jq -c --argjson e "$1" '. + $e' <<<"$retry")"; }
while IFS='|' read -r rid rto rformat; do
  full="$(jq -c --arg r "$rid" '[.send[] | select((.route | @base64) == $r)]' <<<"$plan")"
  n="$(jq length <<<"$full")"; [ "$n" -gt 0 ] || continue
  batch="$(jq -c 'map(del(.route, .t, .alerts))' <<<"$full")"
  urls="$(route_urls "$rto")" || { rc=1; keep "$full"; continue; }
  if [ -z "$urls" ]; then
    [ "$dry" = 1 ] && urls="(no url)" || { echo "Route ${rto:-default}: no URL (set ${rto:-DEPLOYS_NOTIFY_URL}); $n message(s) kept for the next run" >&2; rc=1; keep "$full"; continue; }
  fi
  # A failure among them: ntfy priority high, unless set.
  prio="${DEPLOYS_NOTIFY_PRIORITY:-}"; tags="${DEPLOYS_NOTIFY_TAGS:-}"
  if [ "$(jq 'any(.[]; .status == "failed")' <<<"$batch")" = true ]; then prio="${prio:-high}"; tags="${tags:-rotating_light}"; fi
  # ok[k]: message k reached at least one target (in a burst, the one list counts for all).
  ok=""; k=0; while [ "$k" -lt "$n" ]; do ok="${ok}0"; k=$((k + 1)); done
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    if [ -n "$rformat" ]; then format="$rformat"; else format="$(webhook_format "$url")"; fi
    if [ "$n" -ge "$burst" ] && [ "$format" != pagerduty ]; then
      # A burst: one list instead of n messages. Not for PagerDuty: a list is an info event there, so a
      # failure in it would open no incident and a live deploy would close none.
      if [ "$lang" = de ]; then text="Deploy Center: $n Deploys"; else text="Deploy Center: $n deploys"; fi
      while IFS= read -r ev; do text="$text
- $(title "$ev")$(jq -r 'if (.url // "") | startswith("https://") then " " + .url else "" end' <<<"$ev")"; done < <(jq -c '.[]' <<<"$batch")
      # The pull requests come after every line: a list too long for the target is cut there, never a failure.
      shipped="$(jq -r --arg lang "$lang" "$WEBHOOK_SHIPPED_DEF"'
        .[] | shipped($lang) as $s | select($s != [])
        | (if $lang == "de" then "Jetzt live, " else "Now live, " end) + .project + ":", ($s[] | "    " + .)' <<<"$batch")"
      [ -z "$shipped" ] || text="$text
$shipped"
      if webhook_body "$format" "$text" "${DEPLOYS_NOTIFY_LINK:-}" "Open" && post_one; then ok="${ok//0/1}"; else rc=1; fi
    else
      k=0
      while IFS= read -r ev; do
        lbl=Open; [ "$(jq -r .status <<<"$ev")" != approval ] || { lbl=Approve; [ "$lang" != de ] || lbl=Freigeben; }
        if webhook_event_body "$format" "$ev" "${DEPLOYS_NOTIFY_LINK:-}" "$lbl" && post_one; then ok="${ok:0:k}1${ok:k+1}"; else rc=1; fi
        k=$((k + 1))
      done < <(jq -c '.[]' <<<"$batch")
    fi
  done <<<"$urls"
  [ "$dry" = 1 ] || keep "$(jq -c --arg ok "$ok" '[to_entries[] | select($ok[.key:.key + 1] == "0") | .value]' <<<"$full")"
done < <(jq -r '.[] | [(.id | @base64), .to, .format] | join("|")' <<<"$routes")

retry_n="$(jq length <<<"$retry")"
[ "$retry_n" = 0 ] || echo "Not delivered: $retry_n message(s); tried again at the next run (for up to a day)." >&2
dropped="$(jq '.dropped' <<<"$plan")"
[ "$dropped" = 0 ] || echo "$dropped held message(s) dropped: their route was changed or removed." >&2
held_n="$(jq '.held | length' <<<"$plan")"
[ "$held_n" = 0 ] || echo "Quiet hours: $held_n message(s) wait until they end."
plan="$(jq -c --argjson r "$retry" '.held += $r' <<<"$plan")"
[ "$dry" = 1 ] || { jq -c '{lastAt, seen, held, reminded, remindCheckedAt, approvalSent, escalated}' <<<"$plan" > "$state.$$" && mv "$state.$$" "$state" || { rm -f "$state.$$"; exit 1; }; }
exit "$rc"
