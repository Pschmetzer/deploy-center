# shellcheck shell=bash
# lib/insights.sh — three read-only views of the journal: `deploys timeline`, `deploys recovery`, `deploys when`.
#
# The timeline also shows events.jsonl: guard, allow, revoke, handover and settings entries (event_add in deploys).
#
#   deploys timeline [--days 3] [--project <name>] [--limit 50] [--result <kind>] [--grep <text>] [--platform <p>] [--tz <zone>] [--cost] [--json] what happened, newest day first
#   deploys recovery [--days 30] [--project <name>] [--json]               how long a failure lasted until the next deploy
#   deploys outages [--days 30] [--project <name>] [--limit 20] [--open] [--csv] [--json]   every outage, longest first
#   deploys quiet-days [--days 30] [--project <name>] [--json]   days without a deploy and without a failure
#   deploys when [--days 90] [--by weekday|hour] [--json]                  when deploys fail more often (UTC, a hint, not a rule)
#
# Same journal and same counting as `deploys digest` (lib/digest.sh): a "deploy" is a line with the result
# live or a journaled start; "failed" is a failure. Times are UTC, as the journal writes them. Nothing here
# starts, changes or sends anything; the journal is only read. Sourced by deploys; uses journal_file and die.

# The part every view shares: parse the lines, keep those in the window, name the kind, and pair failures with the
# deploy that ended them (outage_spans, on one project's lines in time order). Only a deploy ends an outage (a live
# result or a journaled start); a rollback, a skipped project or a note leaves it open.
# Lines of the platforms cli, claude and disk are housekeeping (a disk cleared, a session archived): "live" there is no deploy.
# ignored_list: the projects `deploys ignore` leaves out (the team's list with team mode), as a JSON list.
ignored_list() {
  local l=""
  if declare -F team_on >/dev/null && team_on; then l="$(team_ignored 2>/dev/null)" || l=""; fi
  [ -n "$l" ] || l="$(jq -c 'if type == "array" then . else [] end' "${CONFIG_DIR:-}/ignored.json" 2>/dev/null)" || l=""
  printf '%s' "${l:-[]}"
}

# A pull request merge that failed (lib/prsfix.sh: platform github, owner/repo#N) is no failed deploy: the figures leave it
# out. `failing` still lists it and `timeline` still shows it.
PRMERGE_JQ='def prmerge_failed: .result == "failed" and .platform == "github" and ((.name // "") | tostring | contains("#"));'

# zone: the offset of the local zone at that time, "UTC+2" ("UTC" when it is none). Not %Z: jq gives the winter name in summer.
ZONE_JQ='def zone: (floor) as $t | (((($t | strflocaltime("%Y-%m-%dT%H:%M:%SZ") | fromdateiso8601) - $t) / 60) | floor) as $m
  | if $m == 0 then "UTC" else "UTC" + (if $m < 0 then "-" else "+" end) + (($m | fabs) as $a | "\($a / 60 | floor)" + (if $a % 60 > 0 then ":\($a % 60)" else "" end)) end;'

INSIGHTS_JQ="$PRMERGE_JQ$ZONE_JQ"'
  def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
  def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
  # The local calendar day of an epoch time as a day number, and the name of the zone it was taken in.
  def localday: strflocaltime("%Y-%m-%d") + "T00:00:00Z" | fromdateiso8601 / 86400;
  def started: .followUp != true and ((.result == "live" and (.platform | IN("cli", "claude", "disk") | not)) or (.result == "other" and ((.detail // "") | tostring | test("^Started"))));
  def kind: if started then "deploy" else (.result // "other" | clean) end;
  # The starts from a terminal (result other) that no later line of that project on that host says the end of. Platform
  # "cli" is the upkeep of Deploy Center itself (disk, repos), never a deploy.
  def open_starts:
    def host: .platform // "" | tostring | ascii_downcase;
    . as $l | [ $l[] | select(.result == "other" and started and host != "cli") | . as $s | ($s | host) as $h
      | select(any($l[]; (.result | IN("live", "forced", "failed", "cancelled", "rollback")) and .name == $s.name
          and .t >= $s.t and .t <= $s.t + 7200 and (host as $o | ($o | startswith($h)) or ($h | startswith($o)))) | not) ];
  def every_line($now; $days): ($now - $days * 86400) as $since
    | [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts}
        | select(.t != null and .t >= $since and .t <= $now) ];
  def lines($now; $days): every_line($now; $days) | map(select(prmerge_failed | not));
  def outage_spans: reduce .[] as $e ({open: null, done: []};
    if $e.result == "failed" then (if .open == null then .open = $e.t else . end)
    elif ($e | started | not) then .
    elif .open != null then .done += [{from: .open, to: $e.t}] | .open = null
    else . end);
'

# insights_window <now> <days>: a cheap first pass over the journal (stdin to stdout) that drops lines dated before the
# window, so jq does not have to hold years of entries. A line whose date it cannot read passes; jq decides as before.
insights_window() {
  local cut
  cut="$(jq -rn --argjson now "$1" --argjson days "$2" '($now - ($days + 1) * 86400) | strftime("%Y-%m-%d")' 2>/dev/null)" || cut=""
  LC_ALL=C awk -v cut="$cut" 'match($0, /"at"[ \t]*:[ \t]*"[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) && substr($0, RSTART + RLENGTH - 10, 10) < cut { next } { print }'
}

# The timeline of the lines $l; $keep keeps each entry's build length (--cost).
TIMELINE_JQ='
  def timeline($l; $days; $project; $limit; $want; $text; $keep):   # a parameter named kind would hide def kind
    [ $l[] | select($project == "" or ((.name // "") | tostring) == $project)
        | {at:.at, t:.t, platform:(.platform // "" | clean), name:(.name // "" | clean), kind:kind, detail:((.detail // "") | clean), by:(if (.by | type) == "string" then (.by | clean) else null end), full:((.detail // "" | tostring | gsub("[\\x00-\\x1f\\x7f]"; " "))), seconds:(.seconds | numbers? // null)}
        | select($want == "" or .kind == $want)
        | select($platform == "" or (.platform | ascii_downcase) == ($platform | ascii_downcase))
        | select($text == "" or ((.name + " " + .full) | test(($text | gsub("(?<c>[!-/:-@\\[-`{-~])"; "\\" + .c)); "i")))
        | del(.full) ]
      | sort_by(-.t) as $all
    | {days:$days, project:(if $project == "" then null else $project end), total:($all | length),
       shown:($all[0:$limit] | length), entries:($all[0:$limit] | map(if $keep then del(.t) else del(.t, .seconds) end))};
'

# timeline_from <now> <days> <project> <limit> [kind] [text]: stdin is the journal; one JSON object, newest first.
# kind keeps one kind (deploy, failed, rollback ...); text keeps entries whose name or detail contains it (not case-sensitive).
timeline_from() {
  insights_window "$1" "$2" | jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" --argjson limit "$4" --arg kind "${5:-}" --arg text "${6:-}" --arg platform "${TIMELINE_PLATFORM:-}" "$INSIGHTS_JQ$TIMELINE_JQ"'
    timeline(every_line($now; $days); $days; $project; $limit; $kind; $text; false)'
}

# timeline_cost_from <now> <days> <project> <limit> <kind> <text> <vercel spend this month or null> <vercel $/min or ""> <render $/min or "">:
# stdin is the journal; the timeline with an estimated cost per deploy (`--cost`). A build with its length in the journal
# costs its minutes at your price (deploys price); else a Vercel deploy of this month gets this month's Vercel spend shared by
# this month's Vercel deploys (the share of `deploys forecast`). Anything else has no price (null).
timeline_cost_from() {
  local span="$2"
  [ "$span" -ge 40 ] || span=40   # the share of this month's spend counts this month's deploys, whatever --days says
  insights_window "$1" "$span" | jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" --argjson limit "$4" --arg kind "$5" --arg text "$6" --arg platform "${TIMELINE_PLATFORM:-}" \
    --argjson spent "$7" --arg vr "${8:-}" --arg rr "${9:-}" "$INSIGHTS_JQ$TIMELINE_JQ"'
    def r2: (. * 100 | round) / 100;
    . as $in
    | ($in | timeline(every_line($now; $days); $days; $project; $limit; $kind; $text; true)) as $all
    | ($in | lines($now; 40) | map(select(started) | {platform:((.platform // "") | tostring | ascii_downcase), at:.at})) as $raw
    | ($now | strftime("%Y-%m")) as $month
    | ([$raw[] | select(.platform == "vercel" and (.at // "" | tostring | .[0:7]) == $month)] | length) as $vn
    | (if $spent == null or $vn == 0 then null else ($spent / $vn | r2) end) as $share
    | ($vr | tonumber? // null) as $vrate | ($rr | tonumber? // null) as $rrate
    | $all | .entries |= map(
        (.platform | ascii_downcase) as $p
        | (if $p == "vercel" then $vrate elif $p == "render" then $rrate else null end) as $rate
        | . + (if (.kind == "deploy" or .kind == "failed") and .seconds != null and $rate != null then {costUsd:(.seconds / 60 * $rate | r2), costFrom:"minutes"}
               elif .kind == "deploy" and $p == "vercel" and $share != null and ((.at // "") | tostring | .[0:7]) == $month then {costUsd:$share, costFrom:"share"}
               else {costUsd:null, costFrom:null} end))
    | .entries |= map(del(.seconds))
    | . + {costUsd:([.entries[].costUsd | numbers] | add // 0 | r2), costPriced:([.entries[].costUsd | numbers] | length), costShareUsd:$share}'
}

timeline_print() {  # timeline_print [zone]: stdin is timeline JSON; times in that zone, else UTC
  TZ="${1:-UTC}" jq -r --arg zone "${1:-}" '
    def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
    def there: . as $at | if $zone == "" then . else (try (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | strflocaltime("%Y-%m-%dT%H:%M:%S")) catch $at) end;
    "Timeline of the last \(plural(.days; "day"))\(if .project then " for " + .project else "" end) (\(if $zone == "" then "UTC" else $zone end))",
    (if .total == 0 then "  Nothing in the journal for this time."
     else
       (reduce (.entries[] | .at |= there) as $e ({day: "", out: []};
          ($e.at[0:10]) as $d
          | .out += (if $d != .day then ["  \($d)"] else [] end)
              + ["    \($e.at[11:16])  \(if $e.kind == "deploy" then "deploy  " elif $e.kind == "failed" then "FAILED  " else ($e.kind + "          ")[0:8] end) \($e.name) (\($e.platform))\(if $e.costUsd != null then " ~$\($e.costUsd)" else "" end)\(if $e.detail != "" then ": " + $e.detail else "" end)\(if $e.by then " – by " + $e.by else "" end)"]
              | .day = $d) | .out[]),
       (if .total > .shown then "  … \(.total - .shown) more (--limit)" else empty end),
       (if has("costUsd") then "  Cost: about $\(.costUsd) for the \(.costPriced) shown entries with a price (an estimate: build minutes at your price, deploys price; or this month'"'"'s Vercel spend shared by its deploys\(if .costShareUsd != null then ", $\(.costShareUsd) each" else "" end))" else empty end)
     end)'
}

# timeline_input <journal> <events>: both as one; a journal cut off without a newline keeps its last line to itself.
timeline_input() { cat "$1"; echo; cat "$2"; }

timeline_main() {
  local since="" until="" days=3 project="" limit=50 jf now kind="" text="" cost=0 tz="" TIMELINE_PLATFORM=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --since|--until) [ -n "${2:-}" ] || die_usage "$1 takes a date like 2026-12-01"; if [ "$1" = --since ]; then since="$2"; else until="$2"; fi; shift ;;
      --limit) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--limit takes a number, 1 or more" ;; esac; limit="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --result) case "${2:-}" in ''|*[!a-z]*) die_usage "--result takes a kind such as deploy, failed, rollback, forced or note" ;; *) kind="$2" ;; esac; shift ;;
      --grep) [ -n "${2:-}" ] || die_usage "--grep takes a text"; text="$2"; shift ;;
      --cost) cost=1 ;;
      --platform) [ -n "${2:-}" ] || die_usage "--platform takes a platform such as vercel or render"; TIMELINE_PLATFORM="$2"; is_provider "$2" && TIMELINE_PLATFORM="$(meta_str "$2" label)"; shift ;;
      --tz)
        case "${2:-}" in ''|/*|*..*|*[!A-Za-z0-9_+/-]*) die_usage "--tz takes a time zone like Europe/Berlin" ;; esac
        if [ -d /usr/share/zoneinfo ] && [ ! -f "/usr/share/zoneinfo/$2" ]; then die_usage "--tz: the time zone \"$2\" is not known on this machine"; fi
        tz="$2"; shift ;;
      *) die "Unknown option $1. Usage: deploys timeline [--days 3 | --since <date|30d> [--until <date>]] [--project <name>] [--limit 50] [--result <kind>] [--grep <text>] [--platform <p>] [--tz <zone>] [--cost] [--json]" ;;
    esac
    shift
  done
  now="$(date +%s)"; [ -z "$since$until" ] || day_range_v "$since" "$until"
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "$limit" -le 10000 ] || die_usage "--limit: 10000 at most"
  jf="$(journal_all_file)"
  local out ev=/dev/null
  [ -s "$jf" ] || jf=/dev/null
  # The guard, allowances, autofix hand-overs and settings (event_add): into the same stream.
  ! declare -F events_file >/dev/null || ! [ -s "$(events_file)" ] || ev="$(events_file)"
  if [ "$cost" = 1 ]; then
    # This month's Vercel spend (the network; unknown without it) and your prices of a build minute (lib/savings.sh).
    local spent="null" vr="" rr=""
    # A report that ends in the past has no such figure: what is spent by now is not what was spent by then.
    if { [ -z "$until" ] || [ "${now%.*}" -ge "$(date +%s)" ]; } && declare -F budget_spent >/dev/null; then spent="$(budget_spent 2>/dev/null | jq -c '.spentUsd' 2>/dev/null)" || spent=null; fi
    [ -n "$spent" ] || spent=null
    if [ -f "$LIB_DIR/savings.sh" ]; then load_savings 2>/dev/null && { vr="$(sv_rate vercel)"; rr="$(sv_rate render)"; } || true; fi
    out="$(timeline_cost_from "$now" "$days" "$project" "$limit" "$kind" "$text" "$spent" "$vr" "$rr" < <(timeline_input "$jf" "$ev"))" || die "Could not read the journal"
  else out="$(timeline_from "$now" "$days" "$project" "$limit" "$kind" "$text" < <(timeline_input "$jf" "$ev"))"; fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else timeline_print "$tz" <<<"$out"; fi
}

# recovery_from <now> <days> <project>: how long each failure lasted until the next deploy of the same project.
# Several failures in a row are one outage (it starts at the first). An outage without a later deploy is "open".
recovery_from() {
  insights_window "$1" "$2" | jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" "$INSIGHTS_JQ"'
    def median: sort | if length == 0 then null else (.[(length - 1) / 2 | floor] + .[length / 2 | floor]) / 2 | floor end;
    lines($now; $days) as $l
    | [ $l[] | select(started or .result == "failed") | select($project == "" or ((.name // "") | tostring) == $project) ]
    | group_by([(.platform // ""), (.name // "")])
    | map(sort_by(.t) as $s
        | ($s | outage_spans) as $r
        | {name:($s[0].name // "" | clean), platform:($s[0].platform // "" | clean),
           recovered:($r.done | length), open:(if $r.open == null then 0 else 1 end),
           openSince:(if $r.open == null then null else ($r.open | todate) end),
           medianSeconds:($r.done | map(.to - .from) | median), longestSeconds:($r.done | map(.to - .from) | max)})
    | map(select(.recovered + .open > 0)) | sort_by(-.open, -(.longestSeconds // 0), .name) as $p
    | ([$p[].medianSeconds | select(. != null)] | median) as $m
    | {days:$days, project:(if $project == "" then null else $project end),
       outages:([$p[] | .recovered + .open] | add // 0), recovered:([$p[].recovered] | add // 0), open:([$p[].open] | add // 0),
       medianSeconds:$m, projects:$p[0:20]}'
}

recovery_human() {  # recovery_human <seconds>: 45s, 12m, 3h 20m, 2d 4h
  local s="$1"
  if [ "$s" -lt 60 ]; then echo "${s}s"
  elif [ "$s" -lt 3600 ]; then echo "$((s / 60))m"
  elif [ "$s" -lt 86400 ]; then echo "$((s / 3600))h $((s % 3600 / 60))m"
  else echo "$((s / 86400))d $((s % 86400 / 3600))h"; fi
}

recovery_print() {  # stdin is recovery JSON
  local j line s
  j="$(cat)"
  echo "Recovery over the last $(jq -r '"\(.days) day\(if .days == 1 then "" else "s" end)"' <<<"$j")$(jq -r 'if .project then " for " + .project else "" end' <<<"$j") (time from a failure to the next deploy)"
  if [ "$(jq .outages <<<"$j")" = 0 ]; then echo "  No failures in the journal for this time."; return 0; fi
  s="$(jq -r '.medianSeconds // empty' <<<"$j")"
  echo "  $(jq -r '"\(.outages) outage\(if .outages == 1 then "" else "s" end), \(.recovered) recovered, \(.open) still open"' <<<"$j")${s:+, typical recovery $(recovery_human "$s")}"
  jq -r '.projects[] | [.name, .platform, .recovered, .open, (.medianSeconds // "-"), (.longestSeconds // "-"), (.openSince // "-")] | @tsv' <<<"$j" |
    while IFS=$'\t' read -r name plat rec open med lng since; do
      line="    $name ($plat): $rec recovered"
      [ "$med" = - ] || line="$line, typical $(recovery_human "$med"), longest $(recovery_human "$lng")"
      since="${since:0:16}"; [ "$open" = 0 ] || line="$line, OPEN since ${since/T/ }"
      echo "$line"
    done
}

recovery_main() {
  local days=30 project="" jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      *) die "Unknown option $1. Usage: deploys recovery [--days 30] [--project <name>] [--json]" ;;
    esac
    shift
  done
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"
  if [ -s "$jf" ]; then out="$(recovery_from "$now" "$days" "$project" < "$jf")"; else out="$(recovery_from "$now" "$days" "$project" < /dev/null)"; fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else recovery_print <<<"$out"; fi
}

# outages_from <now> <days> <project> <limit>: every outage (first failure until the next deploy of the same project), longest first.
# An outage without a later deploy is "open" and lasts until now.
outages_from() {
  insights_window "$1" "$2" | jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" --argjson limit "$4" "$INSIGHTS_JQ"'
    lines($now; $days) as $l
    | [ $l[] | select(started or .result == "failed") | select($project == "" or ((.name // "") | tostring) == $project) ]
    | group_by([(.platform // ""), (.name // "")])
    | map(sort_by(.t) as $s
        | ($s | outage_spans) as $r
        | ($r.done + (if $r.open == null then [] else [{from: $r.open, to: null}] end))[]
        | {name:($s[0].name // "" | clean), platform:($s[0].platform // "" | clean),
           from:(.from | todate), to:(if .to == null then null else (.to | todate) end),
           open:(.to == null), seconds:((.to // $now) - .from)})
    | sort_by(-.seconds, .name) as $o
    | {days:$days, project:(if $project == "" then null else $project end),
       total:($o | length), shown:($o[0:$limit] | length), outages:$o[0:$limit]}'
}

outages_print() {  # stdin is outages JSON
  local j
  j="$(cat)"
  echo "Outages of the last $(jq -r '"\(.days) day\(if .days == 1 then "" else "s" end)"' <<<"$j")$(jq -r 'if .project then " for " + .project else "" end' <<<"$j"), longest first (UTC)"
  if [ "$(jq .total <<<"$j")" = 0 ]; then echo "  No outages in the journal for this time."; return 0; fi
  jq -r '.outages[] | [.name, .platform, .from, (.to // "-"), .seconds, (if .claim then "claimed: " + .claim.note else "-" end)] | @tsv' <<<"$j" |
    while IFS=$'\t' read -r name plat from to secs cl; do
      from="${from/T/ }"; to="${to/T/ }"
      if [ "$to" = - ]; then echo "  $name ($plat): $(recovery_human "$secs"), OPEN since ${from:0:16}$([ "$cl" = - ] || echo " — $cl")"
      else echo "  $name ($plat): $(recovery_human "$secs"), ${from:0:16} to ${to:0:16}"; fi
    done
  jq -r 'if .total > .shown then "  (\(.shown) of \(.total) shown, raise --limit to see more)" else empty end' <<<"$j"
}

outages_csv() {  # stdin is outages JSON; fields that could hold a formula are kept literal
  jq -r '"project,platform,from,to,seconds,open", (.outages[] | [.name, .platform, .from, (.to // ""), .seconds, .open] | map(tostring | if test("^[=+@-]") then "\u0027" + . else . end | if test("[\",\n]") then "\"" + gsub("\""; "\"\"") + "\"" else . end) | join(","))'
}

outages_main() {
  local days=30 project="" limit=20 csv=0 jf now out open_=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --limit) case "${2:-}" in ''|*[!0-9]*|0|??????*) die_usage "--limit takes a number, 1 or more" ;; esac; limit="$2"; shift ;;
      --open) open_=1 ;;
      --csv) csv=1 ;;
      --json) json=1 ;;
      *) die "Unknown option $1. Usage: deploys outages [--days 30] [--project <name>] [--limit 20] [--open] [--csv] [--json]" ;;
    esac
    shift
  done
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "$limit" -le 10000 ] || die_usage "--limit: 10000 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"
  if [ -s "$jf" ]; then out="$(outages_from "$now" "$days" "$project" "$limit" < "$jf")"; else out="$(outages_from "$now" "$days" "$project" "$limit" < /dev/null)"; fi
  # --open: only what still lasts, counted before --limit cuts.
  if [ "$open_" = 1 ]; then
    if [ -s "$jf" ]; then out="$(outages_from "$now" "$days" "$project" 100000 < "$jf")"; else out="$(outages_from "$now" "$days" "$project" 100000 < /dev/null)"; fi
    out="$(jq -c --argjson l "$limit" '(.outages | map(select(.open))) as $o | .total = ($o | length) | .outages = $o[0:$l] | .shown = (.outages | length)' <<<"$out")"
  fi
  # An open outage someone works on (deploys claim, lib/x-claim.sh) carries the claim.
  if declare -F claim_annotate >/dev/null; then out="$(claim_annotate <<<"$out")"; fi
  if [ "$csv" = 1 ]; then outages_csv <<<"$out"
  elif [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else outages_print <<<"$out"; fi
}

quietdays_from() {  # quietdays_from <now> <days> <project>: stdin is the journal; days (UTC) with no deploy and no failure
  insights_window "$1" "$2" | jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" "$INSIGHTS_JQ"'
    lines($now; $days) as $l
    | [ $l[] | select(started or .result == "failed") | select($project == "" or ((.name // "") | tostring) == $project)
        | (.t | strftime("%Y-%m-%d")) ] | unique as $busy
    | [ range(0; $days) | ($now - . * 86400 | strftime("%Y-%m-%d")) ] as $all
    | [ $all[] | select(. as $d | $busy | index($d) | not) ] as $quiet
    | {days:$days, project:(if $project == "" then null else $project end),
       activeDays:($busy | length), quietDays:($quiet | length), quiet:$quiet}'
}

quietdays_print() {  # stdin is quiet-days JSON
  local j
  j="$(cat)"
  echo "Quiet days of the last $(jq -r '"\(.days) day\(if .days == 1 then "" else "s" end)"' <<<"$j")$(jq -r 'if .project then " for " + .project else "" end' <<<"$j") (no deploy, no failure; UTC)"
  jq -r '"  \(.quietDays) quiet, \(.activeDays) with a deploy or a failure"' <<<"$j"
  jq -r '.quiet[] | "  " + .' <<<"$j"
}

quietdays_main() {
  local days=30 project="" json="${json:-0}" jf now out   # deploys takes --json off the words
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --json) json=1 ;;
      *) die "Unknown option $1. Usage: deploys quiet-days [--days 30] [--project <name>] [--json]" ;;
    esac
    shift
  done
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"
  if [ -s "$jf" ]; then out="$(quietdays_from "$now" "$days" "$project" < "$jf")"; else out="$(quietdays_from "$now" "$days" "$project" < /dev/null)"; fi
  if [ "$json" = 1 ]; then jq . <<<"$out"; else quietdays_print <<<"$out"; fi
}

# when_from <now> <days> <by>: failure rate per weekday (Mon..Sun) or per hour of the day, in this machine's time (as window.json).
# A slot needs at least 5 tries before it can be called the best or worst one: fewer is noise.
when_from() {
  insights_window "$1" "$2" | jq -cRs --argjson now "$1" --argjson days "$2" --arg by "$3" "$INSIGHTS_JQ"'
    def slot: if $by == "hour" then (.t | strflocaltime("%H")) else (.t | strflocaltime("%u %a")) end;
    lines($now; $days) as $l
    | [ $l[] | select(started or .result == "failed") ] as $x
    | ($x | group_by(slot) | map({slot:(.[0] | slot | if $by == "hour" then . + ":00" else .[2:] end),
         order:(.[0] | slot), deploys:(map(select(started)) | length), failures:(map(select(.result == "failed")) | length)}
         | . + {tries:(.deploys + .failures), rate:((.failures * 1000 / (.deploys + .failures)) | round / 10)})
       | sort_by(.order) | map(del(.order))) as $s
    | ($s | map(select(.tries >= 5))) as $ok
    | {days:$days, by:$by, tries:($x | length), slots:$s,
       worst:(if ($ok | length) < 2 then null else ($ok | sort_by(-.rate, .slot) | .[0]) end),
       best:(if ($ok | length) < 2 then null else ($ok | sort_by(.rate, .slot) | .[0]) end)}'
}

when_print() {  # stdin is when JSON
  jq -r '
    "Failure rate by \(if .by == "hour" then "hour of the day" else "weekday" end), last \(.days) days (this machine'"'"'s time)",
    (if .tries == 0 then "  Nothing in the journal for this time."
     else
       (.slots[] | "  \(.slot)  \((.rate | tostring) + "%" | .[0:6] + "      " | .[0:6])  \(.failures) of \(.tries)\(if .tries < 5 then "  (too few to say)" else "" end)"),
       (if .worst and .worst.rate > 0 then "  Most failures: \(.worst.slot) (\(.worst.rate)%). Fewest: \(.best.slot) (\(.best.rate)%). A hint from your own history, not a rule." else "  No slot stands out." end)
     end)'
}

when_main() {
  local days=90 by=weekday jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --by) case "${2:-}" in weekday|hour) by="$2" ;; *) die_usage "--by takes weekday or hour" ;; esac; shift ;;
      *) die "Unknown option $1. Usage: deploys when [--days 90] [--by weekday|hour] [--json]" ;;
    esac
    shift
  done
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"
  if [ -s "$jf" ]; then out="$(when_from "$now" "$days" "$by" < "$jf")"; else out="$(when_from "$now" "$days" "$by" < /dev/null)"; fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else when_print <<<"$out"; fi
}

# deploys exit-codes [<code>]: the block of the help; with a number only that code and the commands that use it.
exitcodes_main() {
  local self="$1" code="${2:-}"
  if [ "${json:-0}" = 1 ]; then   # general codes, then one line per command group (free text, spaces squeezed)
    case "$code" in *[!0-9]*) echo "Usage: deploys exit-codes [<code>] [--json]" >&2; exit 2 ;; esac
    sed -n '/^# Per command/,/^#$/p' "$self" | sed '1d;s/^# \{0,1\}//' | grep -v '^$' | tr -s ' ' | sed 's/^ //' \
      | jq -R -s --arg code "$code" '
        . as $in | [ "0 done (also \"nothing to deploy\")", "1 an error, something failed to start, or the state of a project could not be read", "2 a wrong call (a missing argument: Usage: ...)" ]
        | map({code: (split(" ")[0] | tonumber), meaning: (sub("^[0-9]+ "; ""))}) as $g
        | ($in | split("\n") | map(select(length > 0))) as $l
        | {general: (if $code == "" then $g else $g | map(select(.code == ($code | tonumber))) end),
           commands: (if $code == "" then $l else $l | map(select(test("(^|[ ,;])" + $code + "([ ,]|$)"))) end)}'
    return 0
  fi
  if [ -z "$code" ]; then
    sed -n '/^# Exit codes: /,/^#$/p' "$self" | sed 's/^# \{0,1\}//'
    echo "Every command: the table is in docs/CLI.md (Exit codes)."
    return 0
  fi
  case "$code" in *[!0-9]*) echo "Usage: deploys exit-codes [<code>]" >&2; exit 2 ;; esac
  case "$code" in
    0) echo "0 done (also \"nothing to deploy\")" ;;
    1) echo "1 an error, something failed to start, or the state of a project could not be read" ;;
    2) echo "2 a wrong call (a missing argument: Usage: ...)" ;;
  esac
  sed -n '/^# Per command/,/^#$/p' "$self" | sed '1d;s/^# \{0,1\}//' | grep -E "(^|[ ,])$code([ ,]|\$)" || true
}

# changed_filter <min-age seconds> <age|commits|name|""> < list JSON: the list of `deploys changed`
# narrowed to what has waited that long (an unknown age is left out) and sorted; age = longest wait first.
changed_filter() {
  jq --argjson now "$(date +%s)" --argjson m "${1:-0}" --arg s "${2:-}" '
    (if $m > 0 then map(select(.oldestPendingAt != null and ($now - .oldestPendingAt) >= $m)) else . end)
    | if $s == "age" then sort_by(.oldestPendingAt // 9999999999999)
      elif $s == "commits" then sort_by(-(.pendingCommits // 0))
      elif $s == "name" then sort_by(.name | ascii_downcase) else . end'
}

# journal_archives_copy <folder> <to>: the journal-archive-*.jsonl files (older lines the app moved out of the journal;
# they only ever grow). A file there is replaced only by one that starts with it, so a cut-off one never takes the good
# copy along. --keep does not touch them.
journal_archives_copy() {
  local a t
  for a in "$1"/journal-archive-*.jsonl; do
    [ -s "$a" ] || continue; t="$2/${a##*/}"
    ! cmp -s "$a" "$t" || continue
    if [ -s "$t" ] && ! head -c "$(wc -c < "$t" | tr -d ' ')" "$a" | cmp -s - "$t"; then echo "Kept $t as it is: $a is not a longer version of it." >&2; continue; fi
    ( umask 077; cp "$a" "$t.tmp" ) && chmod 600 "$t.tmp" && mv "$t.tmp" "$t" || { rm -f "$t.tmp"; echo "Could not write $t" >&2; return 1; }
    echo "Copied ${a##*/} to $2"
  done
}

# journal_backup_main [--dir <folder>] [--keep 30]: `deploys journal backup` — a copy of the journal in a folder
# (config/backups by default; folder 0700, file 0600), checked first like `journal verify`. A broken chain is backed up
# all the same (it is evidence), with "-broken" in the name, said, and the exit is 1. Nothing is written when the journal
# is the same as the newest copy; the oldest copies over --keep go.
journal_backup_main() {
  local dir="$CONFIG_DIR/backups" keep=30 jf v broken last f n
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --dir) [ -n "${2:-}" ] || die_usage "--dir takes a folder"; dir="$2"; shift ;;
      --keep) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--keep takes a number, 1 or more" ;; esac; keep="$2"; shift ;;
      *) die_usage "Usage: deploys journal backup [--dir <folder>] [--keep 30]" ;;
    esac
    shift
  done
  jf="$(journal_file)"
  [ -s "$jf" ] || { echo "No journal yet: nothing to back up."; return 0; }
  v="$(json=1 "$SELF" journal verify --json 2>/dev/null)" || true   # exit 1 when broken: the JSON says how
  broken="$(jq -r 'if (.broken | type) == "array" then (.broken | length) else "?" end' <<<"${v:-null}" 2>/dev/null)"; [ -n "$broken" ] || broken="?"
  ( umask 077; mkdir -p "$dir" ) || die "Could not make $dir"
  journal_archives_copy "$(dirname "$jf")" "$dir" || die "Could not back up the journal's archives"
  last="$(journal_backup_files "$dir" | head -n 1)"
  if [ -n "$last" ] && cmp -s "$jf" "$dir/$last"; then echo "The journal is the same as $last: no new copy."
  else
    f="$(date '+%Y-%m-%d-%H%M%S')"; n=1
    while [ -e "$dir/journal-$f-$(printf '%02d' "$n").jsonl" ] || [ -e "$dir/journal-$f-$(printf '%02d' "$n")-broken.jsonl" ]; do n=$((n + 1)); done
    f="journal-$f-$(printf '%02d' "$n")$([ "$broken" = 0 ] || echo -broken).jsonl"
    ( umask 077; cp "$jf" "$dir/$f.tmp" ) && chmod 600 "$dir/$f.tmp" 2>/dev/null && mv "$dir/$f.tmp" "$dir/$f" || { rm -f "$dir/$f.tmp"; die "Could not write $dir/$f"; }
    echo "Backed up the journal ($(wc -l < "$jf" | tr -d ' ') lines) to $dir/$f"
  fi
  # The app's comments on entries lie beside the journal; the newest copy of them goes along.
  f="$(dirname "$jf")/journal-notes.json"
  [ ! -s "$f" ] || ( umask 077; cp "$f" "$dir/journal-notes.json" ) || die "Could not write $dir/journal-notes.json"
  journal_backup_files "$dir" | tail -n +"$((keep + 1))" | while IFS= read -r f; do rm -f "$dir/$f"; echo "Removed the old copy $f"; done
  if [ "$broken" != 0 ]; then
    echo "Warning: the chain of the journal is broken at $broken place(s) (deploys journal verify): the copy says so in its name." >&2
    return 1
  fi
}
# journal_restore_main <file|name|latest> [--dir <folder>] [--yes] [--allow-broken]: `deploys journal restore`
# (IDEEN-21-cli-b #8) — a copy made by `journal backup` back in place of the journal. Without --yes it only says what would
# change: the lines of the copy and of the journal now, and how many of today's lines the copy does not hold. The copy must
# be JSON lines, and its chain must hold (verify) unless --allow-broken. With --yes the journal now is first backed up
# itself, then replaced under the journal's lock. Refused in observer mode.
journal_restore_main() {
  local dir="$CONFIG_DIR/backups" src="" yes="" broken_ok="" jf v broken now_n src_n lost
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --dir) [ -n "${2:-}" ] || die_usage "--dir takes a folder"; dir="$2"; shift ;;
      --yes) yes=1 ;;
      --allow-broken) broken_ok=1 ;;
      -*) die_usage "Usage: deploys journal restore <file|name|latest> [--dir <folder>] [--yes] [--allow-broken]" ;;
      *) [ -z "$src" ] || die_usage "Usage: deploys journal restore <file|name|latest> [--yes]"; src="$1" ;;
    esac
    shift
  done
  [ -n "$src" ] || die_usage "Usage: deploys journal restore <file|name|latest> [--dir <folder>] [--yes] (deploys journal backup makes the copies)"
  if [ "$src" = latest ]; then src="$(journal_backup_files "$dir" | head -n 1)"; [ -n "$src" ] || die "No copy in $dir (deploys journal backup)"; fi
  case "$src" in */*) ;; *) [ -f "$src" ] || src="$dir/$src" ;; esac
  [ -s "$src" ] || die "No copy at $src"
  jq -e -R -n '[inputs | select(length > 0) | ((fromjson? // null) | type == "object")] | length > 0 and all' "$src" >/dev/null 2>&1 || die "$src is not a journal (one JSON object per line)"
  v="$(DEPLOYS_JOURNAL="$src" json=1 "$SELF" journal verify --json 2>/dev/null)" || true
  broken="$(jq -r 'if (.broken | type) == "array" then (.broken | length) else "?" end' <<<"${v:-null}" 2>/dev/null)"; [ -n "$broken" ] || broken="?"
  jf="$(journal_file)"
  src_n="$(grep -c . "$src" || true)"; now_n=0; lost=0
  if [ -s "$jf" ]; then
    now_n="$(grep -c . "$jf" || true)"
    # today's lines the copy does not hold (by their text)
    lost="$(grep -vxFf "$src" "$jf" | grep -c . || true)"
  fi
  echo "Restore $src:"
  echo "  the copy: $src_n line(s), chain $(if [ "$broken" = 0 ]; then echo "holds"; else echo "BROKEN at $broken place(s)"; fi)"
  echo "  the journal now: $now_n line(s); $lost of them are not in the copy and would be gone (a copy of them is made first)"
  if [ "$broken" != 0 ] && [ -z "$broken_ok" ]; then die "The copy's chain does not hold (deploys journal verify): add --allow-broken to restore it all the same"; fi
  echo "  archives beside the copy come back where they are missing or cut off"
  [ -n "$yes" ] || { echo "Nothing was changed. To restore it: deploys journal restore $src --yes"; return 0; }
  require_write "journal restore"
  # The copy is checked, not the exit code: a backup of a broken journal is written (as …-broken.jsonl) and then
  # exits 1, and a broken journal is the main reason to restore.
  if [ -s "$jf" ]; then
    ( journal_backup_main --dir "$dir" --keep 1000 ) >/dev/null 2>&1 || true
    cmp -s "$jf" "$dir/$(journal_backup_files "$dir" | head -n 1)" 2>/dev/null || die "The journal of now could not be backed up first; nothing was restored."
  fi
  mkdir -p "$(dirname "$jf")" 2>/dev/null || die "No folder for $jf"
  file_lock "$jf" 0 || die "The journal is in use (its lock is held); try again in a moment"
  if ( umask 077; cp "$src" "$jf.restore.$$" ) && mv -f "$jf.restore.$$" "$jf"; then rm -f "$jf.head" 2>/dev/null
  else rm -f "$jf.restore.$$"; file_unlock "$jf"; die "Could not write $jf"; fi
  journal_archives_copy "$(dirname "$src")" "$(dirname "$jf")" || { file_unlock "$jf"; die "The journal is restored, but not every archive beside the copy came back."; }
  file_unlock "$jf"
  echo "Restored the journal from $src ($src_n lines). The journal before is in $dir."
}

# journal_backup_doctor: `deploys doctor --text` (IDEEN-23-cli-b #4) — the age of the newest copy in config/backups.
# "ok" up to 14 days (DEPLOYS_BACKUP_DAYS), "FIX" when older (so --strict fails), "NOTE" when there is no copy yet;
# no line without a journal. A copy made elsewhere (--dir) is not seen.
journal_backup_doctor() {
  local jf newest m days max="${DEPLOYS_BACKUP_DAYS:-14}"
  case "$max" in ''|*[!0-9]*) max=14 ;; esac
  jf="$(journal_file)"; [ -s "$jf" ] || return 0
  newest="$(journal_backup_files "$CONFIG_DIR/backups" | head -n 1)"
  if [ -z "$newest" ]; then echo "NOTE no copy of the journal yet: deploys journal backup"; return 0; fi
  m="$(mtime "$CONFIG_DIR/backups/$newest" 2>/dev/null)" || return 0
  days=$(( ($(date +%s) - m) / 86400 ))
  if [ "$days" -le "$max" ]; then printf 'ok   journal backup (%s day(s) old)\n' "$days"
  else printf 'FIX  the newest journal backup is %s days old   -> deploys journal backup\n' "$days"; fi
}

# journal_line_hashes <file> <hasher>: the SHA-256 of every line with its newline (as journal_add hashes it), one per
# line. The lines go into files of one line each and are hashed thousands at a time: one process per line took
# minutes on a long history.
journal_line_hashes() {
  local t rc=0; t="$(mktemp -d)" || return 1
  # A last line cut off without its newline is ended first, as `read` took it.
  { cat "$1"; [ -z "$(tail -c 1 "$1" | tr -d '\n')" ] || echo; } | ( cd "$t" && split -l 1 -a 5 - l ) || rc=1
  local h; read -ra h <<< "$2"   # "shasum -a 256" is three words
  [ "$rc" != 0 ] || ( cd "$t" && set -o pipefail && printf '%s\0' l????? | xargs -0 "${h[@]}" | cut -d' ' -f1 ) || rc=1
  rm -rf "$t"; return "$rc"
}

# journal_verify_main <journal file>: `deploys journal verify [--json]` — each line carries the SHA-256 of the line before it
# (prevHash); a changed or removed line shows as a broken link. The first line is not checked (the app shortens the file from
# the front). Exit 1 when a link is broken or the end was cut off (<journal>.head, see journal_add).
# journal_head_main <journal file>: `deploys journal head [--json]` — the SHA-256 of the newest line. Kept somewhere else
# (a note, a mail, a ticket), it shows later that nothing up to that line was rewritten: `journal verify --expect <hash>`.
# Someone who rewrites the file can redo the chain and <journal>.head, but not a copy kept elsewhere.
journal_head_main() {
  local jf="$1" hasher h n at
  [ -s "$jf" ] || { if [ "$json" = 1 ]; then echo '{"head":null,"lines":0,"at":null}'; else echo "No journal yet."; fi; return 0; }
  hasher="$(journal_hasher)"; [ -n "$hasher" ] || die "No sha256sum or shasum here: the chain cannot be checked."
  h="$(tail -n 1 "$jf" | $hasher | cut -d' ' -f1)"
  n="$(wc -l < "$jf" | tr -d ' ')"; at="$(tail -n 1 "$jf" | jq -r '.at // empty' 2>/dev/null)" || at=""
  if [ "$json" = 1 ]; then jq -nc --arg h "$h" --argjson n "$n" --arg at "$at" '{head:$h, lines:$n, at:(if $at == "" then null else $at end)}'
  else printf '%s\n' "$h"; echo "Line $n${at:+, written $at}. Keep it outside this Mac; later: deploys journal verify --expect $h" >&2; fi
}
# journal_has_line <hash> <journal file>: whether the journal, or an archive beside it, holds the line with that SHA-256.
journal_has_line() {
  local want="$1" hasher f l; hasher="$(journal_hasher)"
  for f in "$2" "$(dirname "$2")"/journal-archive-*.jsonl; do
    [ -f "$f" ] || continue
    while IFS= read -r l || [ -n "$l" ]; do
      [ -z "$l" ] || [ "$(printf '%s\n' "$l" | $hasher | cut -d' ' -f1)" != "$want" ] || return 0
    done < "$f"
  done
  return 1
}
journal_verify_main() {
  local expect="${2:-}" efound=null
  local jf="$1" hasher n linked unlinked broken hashes res jhead jfound a bj cut_end
  if [ -n "$expect" ]; then [ -n "$(journal_hasher)" ] || die "No sha256sum or shasum here: the chain cannot be checked."
    efound=false; ! journal_has_line "$expect" "$jf" || efound=true; fi
  [ -s "$jf" ] || {
    if [ "$json" = 1 ]; then jq -nc --arg e "$expect" --argjson f "$efound" '{lines:0,linked:0,unlinked:0,broken:[],truncated:false} + (if $e == "" then {} else {expected:{hash:$e, found:$f}} end)'
    else echo "No journal yet."; [ "$efound" != false ] || echo "Journal: the expected line is not there."; fi
    [ "$efound" != false ]; return; }
  hasher=""; command -v sha256sum >/dev/null 2>&1 && hasher="sha256sum"; [ -n "$hasher" ] || { command -v shasum >/dev/null 2>&1 && hasher="shasum -a 256"; }
  [ -n "$hasher" ] || die "No sha256sum or shasum here: the chain cannot be checked."
  # <journal>.head holds the hash of the line journal_add wrote last: when no line of the file has that hash, the end was cut
  # off (the lines before a cut still link, so the chain cannot show it). The app adds lines without it: that is no cut.
  jhead=""; [ ! -s "$jf.head" ] || jhead="$(head -n 1 "$jf.head" 2>/dev/null | tr -cd '0-9a-f')"
  hashes="$(mktemp)"
  journal_line_hashes "$jf" "$hasher" > "$hashes" || { rm -f "$hashes"; die "The lines of $jf could not be hashed (disk full?)."; }
  # One jq for every prevHash (a line that is no JSON object has none), one awk to compare them with the hashes.
  res="$(jq -rR 'try (fromjson | (.prevHash // "") | tostring | gsub("\n"; " ")) catch ""' "$jf" \
    | awk -v head="$jhead" 'NR == FNR { h[FNR] = $0; if (head != "" && $0 == head) found = 1; next }
        FNR > 1 { if ($0 == "") u++; else if ($0 == h[FNR - 1]) l++; else b = b (b == "" ? "" : " ") FNR }
        { n = FNR }
        END { printf "%d|%d|%d|%d|%s\n", n, l, u, found, b }' "$hashes" -)"
  rm -f "$hashes"
  IFS='|' read -r n linked unlinked jfound broken <<< "$res"
  # The app moves old lines (byte for byte) into journal-archive-*.jsonl beside the journal: the line this tool wrote last
  # may have gone there since. Only when no archive holds it either, the end was cut off.
  if [ -n "$jhead" ] && [ "$jfound" != 1 ]; then
    for a in "$(dirname "$jf")"/journal-archive-*.jsonl; do
      [ -s "$a" ] || continue
      if journal_line_hashes "$a" "$hasher" | grep -x "$jhead" >/dev/null; then jfound=1; break; fi
    done
  fi
  cut_end=false; [ -z "$jhead" ] || [ "$jfound" = 1 ] || cut_end=true
  bj="$(printf '%s\n' $broken | jq -R 'select(. != "") | tonumber' | jq -sc .)"
  if [ "$json" = 1 ]; then jq -nc --argjson n "$n" --argjson l "$linked" --argjson u "$unlinked" --argjson b "$bj" --argjson t "$cut_end" --arg e "$expect" --argjson f "$efound" '{lines:$n, linked:$l, unlinked:$u, broken:$b, truncated:$t} + (if $e == "" then {} else {expected:{hash:$e, found:$f}} end)'
  else
    if [ -z "$broken" ]; then echo "Journal: $n line$([ "$n" = 1 ] || echo s), $linked linked to the line before, $unlinked without a link. No broken link."
    else echo "Journal: the link before line $(echo "$broken" | sed 's/ /, line /g') does not match: a line there was changed or removed."; fi
    [ "$cut_end" = false ] || echo "Journal: the end looks cut off: the last line this tool wrote ($jf.head) is not in the file any more."
    [ "$efound" != true ] || echo "Journal: the expected line is there."
    [ "$efound" != false ] || echo "Journal: the expected line is not there: the history up to it was rewritten or removed (or the hash is from another Mac)."
  fi
  { [ -z "$broken" ] && [ "$cut_end" = false ] && [ "$efound" != false ]; } || return 1
  return 0
}

# journal_prune_main <journal file> --before YYYY-MM-DD [--dry-run]: `deploys journal prune` — the oldest lines, up to
# the first one of that day or later, move byte for byte into journal-archive-YYYY-MM.jsonl beside the journal (named for
# the month of the move, as the app does). Nothing is deleted: export, report and audit read the archives too. The first
# line kept holds the hash of the last one moved (the anchor), so the chain stays; at least one line always stays.
journal_prune_main() {
  local jf="$1" before="" dry="" usage="Usage: deploys journal prune --before YYYY-MM-DD [--dry-run]" cut total a rest
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --before) before="${2:-}"; [ $# -ge 2 ] || die_usage "$usage"; shift ;;
      --dry-run|-n) dry=1 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  [[ "$before" =~ ^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] || die_usage "$usage"
  [ -s "$jf" ] || { echo "No journal yet."; return 0; }
  [ -n "$dry" ] || file_lock "$jf" 30 || die "The journal is locked by another run: nothing was moved. Try again."
  total="$(grep -c '' "$jf")"
  # The number of lines to move: those before the first line of that day or later (a line without a time goes along).
  cut="$(jq -rR 'try (fromjson | (.at // "") | tostring | .[0:10]) catch ""' "$jf" \
    | awk -v d="$before" '$0 != "" && $0 >= d { print NR - 1; found = 1; exit } END { if (!found) print NR }')"
  [ "$cut" -lt "$total" ] || cut=$((total - 1))
  if [ "$cut" -le 0 ]; then [ -n "$dry" ] || file_unlock "$jf"; echo "Nothing before $before to move."; return 0; fi
  a="$(dirname "$jf")/journal-archive-$(date +%Y-%m).jsonl"
  if [ -n "$dry" ]; then echo "Would move $cut of $total lines to $a. Nothing was changed."; return 0; fi
  # Into the archive first, then out of the journal: a stop in between leaves a line twice, never none.
  rest="$(mktemp "$jf.XXXXXX")" || { file_unlock "$jf"; die "No room beside the journal: nothing was moved."; }
  if ( umask 077
       tail -n +"$((cut + 1))" "$jf" > "$rest" || exit 1
       # An archive cut off without its newline is ended first.
       [ ! -s "$a" ] || [ -z "$(tail -c 1 "$a" | tr -d '\n')" ] || echo >> "$a"
       head -n "$cut" "$jf" >> "$a" ) && mv -f "$rest" "$jf"; then
    file_unlock "$jf"; echo "Moved $cut of $total lines to $a; $((total - cut)) stay. The chain goes on from the archive (deploys journal verify)."
  else
    rm -f "$rest"; file_unlock "$jf"; die "The lines could not be moved (disk full?): the journal is as it was."
  fi
}

# journal_chain_doctor: `deploys doctor --text` — the chain of the journal and its end (the same check as `journal verify`).
# "ok" when it holds, "FIX" when a link is broken or the end was cut off; no line without a journal or without a hash tool.
journal_chain_doctor() {
  local jf v b t; jf="$(journal_file)"; [ -s "$jf" ] || return 0
  command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || return 0
  v="$(json=1 "$SELF" journal verify --json 2>/dev/null)" || true
  b="$(jq -r '(.broken // []) | length' <<<"${v:-null}" 2>/dev/null)" || b=""; t="$(jq -r '.truncated // false' <<<"${v:-null}" 2>/dev/null)" || t=""
  [ -n "$b" ] || return 0
  if [ "$b" != 0 ]; then printf 'FIX  the chain of the journal is broken at %s place(s)   -> deploys journal verify\n' "$b"
  elif [ "$t" = true ]; then printf 'FIX  the end of the journal looks cut off   -> deploys journal verify\n'
  else printf 'ok   journal chain\n'; fi
}

# plainkeys_doctor: `deploys doctor --text` — a key written in plain text into a shell profile or a .env file
# (NAME=value with a literal value, for the key names of the providers and the usual API key names). Only the file and the
# name are said, never the value. A value read from a command or another variable is fine. Files: the profiles of zsh,
# bash, fish and sh in the home folder, and .env in the home folder and the current folder.
plainkeys_doctor() {
  local f n hits="" names p v
  names="ANTHROPIC_API_KEY"
  for p in "${PROVIDERS[@]}"; do for v in $("${p}_meta" 2>/dev/null | grep -Eo '"keyEnv"[[:space:]]*:[[:space:]]*\[[^]]*\]' | grep -o '[A-Za-z_][A-Za-z0-9_]*' | grep -v '^keyEnv$'); do names="$names $v"; done; done
  names="$(printf '%s\n' $names | sort -u | paste -sd'|' -)"
  for f in "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.zshenv" "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.profile" "$HOME/.config/fish/config.fish" "$HOME/.env" "$PWD/.env"; do
    [ -f "$f" ] || continue
    n="$(grep -Eo "^[[:space:]]*(export[[:space:]]+|set[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*)?($names)[=[:space:]]+[\"']?[A-Za-z0-9][^\$\`(]*" "$f" 2>/dev/null | sed -E 's/^[[:space:]]*(export[[:space:]]+|set[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*)?//; s/[=[:space:]].*//' | sort -u | paste -sd, -)" || n=""
    [ -z "$n" ] && continue
    shown="$f"; case "$f" in "$HOME"/*) shown="~${f#"$HOME"}" ;; esac  # not inside $( ): bash 3.2 misparses the case ")"
    hits="$hits${hits:+$'\n'}WARN a key in plain text in $shown: $n   -> move it to the keychain (deploys <host> set-key) and delete the line"
  done
  if [ -n "$hits" ]; then printf '%s\n' "$hits"; else printf 'ok   no key in plain text in the shell profiles or .env\n'; fi
}

# keyage_doctor: `deploys doctor --text` — how long ago each key in the keychain was saved (its "modified" date). A key
# older than DEPLOYS_KEY_MAX_AGE_DAYS (default 180; 0 turns it off) is a reminder to rotate it. Only providers whose
# key is in the keychain are looked at; a key from the environment or a command has no date. Never prints a key.
keyage_doctor() {
  local max="${DEPLOYS_KEY_MAX_AGE_DAYS:-180}" p out m ts days old="" n=0 now
  case "$max" in ''|*[!0-9]*) max=180 ;; esac
  [ "$max" -gt 0 ] || return 0
  command -v security >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 0
  now="$(date +%s)"
  for p in $(enabled_providers); do
    out="$(security find-generic-password -a "${USER:-$(id -un)}" -s "deploy-center-$p${KC_SUFFIX:-}" 2>/dev/null)" || continue
    m="$(printf '%s\n' "$out" | sed -n 's/.*"mdat"<timedate>=[^"]*"\([0-9]\{14\}\)Z.*/\1/p' | head -n 1)"
    [ -n "$m" ] || continue
    ts="$(jq -nr --arg m "$m" '$m | strptime("%Y%m%d%H%M%S") | mktime' 2>/dev/null)" || continue
    case "$ts" in ''|*[!0-9]*) continue ;; esac
    days=$(( (now - ts) / 86400 )); [ "$days" -ge 0 ] || days=0
    n=$((n + 1))
    if [ "$days" -gt "$max" ]; then old="$old${old:+$'\n'}WARN the $p key was saved $days days ago (more than $max)   -> create a new one in the host's console, then: deploys $p set-key"; fi
  done
  if [ -n "$old" ]; then printf '%s\n' "$old"
  elif [ "$n" -gt 0 ]; then printf 'ok   keys in the keychain are younger than %s days\n' "$max"; fi
}

journal_hasher() { if command -v sha256sum >/dev/null 2>&1; then echo sha256sum; elif command -v shasum >/dev/null 2>&1; then echo 'shasum -a 256'; fi; }

# journal_backup_files <dir>: the copies, newest first (the names sort by time).
journal_backup_files() {
  local f
  for f in "$1"/journal-*.jsonl; do
    [ -f "$f" ] || continue; f="${f##*/}"
    if [[ "$f" =~ ^journal-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}-[0-9]{2,}(-broken)?\.jsonl$ ]]; then echo "$f"; fi
  done | sort -r
}

# history_show <failed 0/1>: stdin is the JSON of `deploys history`; with a "1" only the deploys that failed.
# JSON goes out with --json, else a table of when, state, commit and source.
history_show() {
  local h
  h="$(cat)"
  [ -z "${1:-}" ] || h="$(jq -c 'map(select((.state // .status // "") | test("error|fail|crash|timed_out"; "i")))' <<<"$h")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$h"; return 0; fi
  [ "$(jq length <<<"$h")" != 0 ] || { echo "No failed deploy among these."; return 0; }
  jq -r '(.[0] | keys_unsorted - ["platform", "at"]) as $k | ($k | map(ascii_upcase)), (.[] | [.[$k[]] // "-"]) | @tsv' <<<"$h" | table
}

# --fields a,b of list and changed: each project with only these, in this order (implies --json), like `gh --json a,b`.
# A field no project has is null, and said on stderr: a typo shows, and a script does not fail on a quiet day.
fields_check() { [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*(,[A-Za-z_][A-Za-z0-9_]*)*$ ]] || die_usage "--fields takes names with commas, like name,platform"; }
fields_pick() {  # fields_pick <a,b>, the array on stdin
  local all none; all="$(cat)"
  none="$(jq -r --arg f "$1" 'if length == 0 then empty else (map(keys_unsorted[]) | unique) as $have | [($f | split(","))[] | select(IN($have[]) | not)] | join(", ") end' <<<"$all")"
  [ -z "$none" ] || echo "Warning: no project has the field $none. The fields: $(jq -r 'map(keys_unsorted[]) | unique | join(",")' <<<"$all")" >&2
  jq -c --arg f "$1" 'map(. as $o | reduce ($f | split(","))[] as $k ({}; .[$k] = $o[$k]))' <<<"$all"
}
