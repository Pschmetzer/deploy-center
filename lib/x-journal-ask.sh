# shellcheck shell=bash
# lib/x-journal-ask.sh — `deploys journal-ask`: a question in your own words (English or German) answered from the journal, by fixed
# rules and without a model or the network.
#
#   deploys journal-ask "What went live last week for acme?" [--json]
#   deploys journal-ask "Wann ist shop-api zuletzt gescheitert?"
#
# It finds a project (a name the journal knows) or a client (cost center) in the question, a time (today, yesterday, this or last
# week or month, the last N days, a date) and a kind (live, failed, rolled back, forced), and whether you want the last one, a
# number or a list. The first line says how the question was understood. Without a time: everything for "last", else 7 days.
# `deploys ai ask` asks a model about one project. Reads only. Sourced by deploys; uses INSIGHTS_JQ (lib/insights.sh), costc_map,
# COSTC_CENTER_JQ (lib/x-cost-centers.sh), journal_all_file, die, die_usage, json.
# x-command: journal-ask | a question in your own words (English or German) answered from the journal: what went live, when it last failed, how often; no model | deploys journal-ask "<question>" [--json]

# journal_ask_from <question> <now> <cost center map>: stdin is the journal. Pure (local days).
journal_ask_from() {
  jq -cRs --arg q "$1" --argjson now "$2" --argjson m "$3" "$INSIGHTS_JQ$COSTC_CENTER_JQ"'
    ($q | ascii_downcase | gsub("[?!,;\"]"; " ")) as $s
    | def has($re): $s | test($re);
      def word($w): ($w | ascii_downcase | gsub("(?<c>[.*+?^$(){}\\[\\]|\\\\])"; "\\\(.c)")) as $e | $s | test("(^|[^a-z0-9_-])" + $e + "($|[^a-z0-9_-])");
      [ lines($now; 36500)[] | select((.name | type) == "string" and (.platform | tostring | ascii_downcase | IN("cli", "claude", "disk", "github") | not)) ] as $all
    | ([$all[].name] | unique | map(select(word(.))) | sort_by(-length) | .[0] // null) as $project
    | (if $project then null else [$m[]] | unique | map(select(word(.))) | sort_by(-length) | .[0] // null end) as $client
    # The wall clock in seconds: days, weeks and months are the local ones.
    | (($now | localtime | mktime) - $now | round) as $off | (($now + $off) / 86400 | floor) as $d0
    | def at($day): $day * 86400 - $off;
      def ym($k): (($now + $off) | gmtime | .[0] * 12 + .[1] + $k) as $x | [($x / 12 | floor), ($x % 12), 1, 0, 0, 0, 0, 0] | mktime - $off;
      (($d0 + 3) % 7) as $wd
    | (if has("gestern|yesterday") then ["yesterday", at($d0 - 1), at($d0)]
       elif has("heute|today") then ["today", at($d0), null]
       elif has("(letzten?|vergangenen?|vorigen?|last|past) +[0-9]{1,3} +(tage|days)") then ($s | capture("(letzten?|vergangenen?|vorigen?|last|past) +(?<n>[0-9]{1,3}) +(tage|days)").n | tonumber) as $n | ["the last \($n) days", $now - $n * 86400, null]
       elif has("(letzten?|vergangenen?|vorigen?) woche|last week") then ["last week", at($d0 - $wd - 7), at($d0 - $wd)]
       elif has("(dieser?|diese) woche|this week") then ["this week", at($d0 - $wd), null]
       elif has("(letzten?|vergangenen?|vorigen?) monat|last month") then ["last month", ym(-1), ym(0)]
       elif has("(diesen|diesem|dieser) monat|this month") then ["this month", ym(0), null]
       elif has("20[0-9]{2}-[01][0-9]-[0-3][0-9]") then ($s | capture("(?<d>20[0-9]{2}-[01][0-9]-[0-3][0-9])").d) as $d
         | ((try ("\($d)T00:00:00Z" | fromdateiso8601) catch null) as $t | if $t then ["on \($d)", $t - $off, $t - $off + 86400] else null end)
       else null end) as $w
    | (if has("gescheitert|fehlgeschlagen|schief|kaputt|fehler|(^| )rot( |$)|fail|broke|error|(^| )red( |$)") then "failed"
       elif has("zurückgerollt|zurückgesetzt|rollback|rolled back|roll back") then "rollback"
       elif has("erzwungen|forced|--force") then "forced" else "live" end) as $kind
    | (if has("wie viele|wie oft|how many|how often|anzahl|number of") then "count"
       elif has("(wann|when).*(zuletzt|das letzte mal|last)|zuletzt|last time|letzte[rns]? (deploy|fehler|rollback)|last (deploy|failure|rollback)|latest") then "last" else "list" end) as $mode
    | (if $w then $w elif $mode == "last" then ["any time", 0, null] else ["the last 7 days", $now - 7 * 86400, null] end) as $w
    | [ $all[] | select(.t >= $w[1] and ($w[2] == null or .t < $w[2]))
        | select($project == null or .name == $project) | select($client == null or center(.name) == $client)
        | select(if $kind == "live" then .result == "live" else .result == $kind end)
        | {at, project:(.name | clean), platform:(.platform // "" | tostring), result:$kind,
           what:(if ((.prs // []) | length) > 0 then [.prs[] | select(type == "object") | "#\(.n) \(.title // "" | clean)"] | .[0:5] | join("; ") else (.detail // "" | clean) end), t} ]
    | sort_by(-.t) as $rows
    | {question:$q, understood:{project:$project, client:$client, kind:$kind, mode:$mode, when:$w[0], from:($w[1] | if . > 0 then floor | todate else null end), to:($w[2] | if . then floor | todate else null end)},
       count:($rows | length), rows:($rows | if $mode == "last" then .[0:1] else .[0:50] end | map(del(.t)))}'
}

x_journal_ask_main() {
  local q="" jf out now usage="Usage: deploys journal-ask \"<question>\" [--json]"
  while [ "$#" -gt 0 ]; do case "$1" in -*) die_usage "$usage" ;; *) q="$q${q:+ }$1" ;; esac; shift; done
  [ -n "$q" ] || die_usage "$usage"
  [ "${#q}" -le 400 ] || die_usage "The question is 400 characters at most"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  out="$(journal_ask_from "$q" "$now" "$(costc_map)" < "$jf")" || die "The journal could not be read."
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; return 0; fi
  jq -r 'def k: {live:"went live", failed:"failed", rollback:"rolled back", forced:"started with --force"}[.];
    "Understood: \({list:"what", last:"the last time something", count:"how often something"}[.understood.mode]) \(.understood.kind | k), \(.understood.project // (if .understood.client then "client \(.understood.client)" else "every project" end)), \(.understood.when)",
    (if .count == 0 then "Nothing in the journal for that."
     elif .understood.mode == "count" then "\(.count) time\(if .count == 1 then "" else "s" end)"
     else (.rows[] | "  \(.at[0:16] | sub("T"; " ")) UTC  \(.project)\(if .what != "" then "  \(.what)" else "" end)"), (if .understood.mode == "list" and .count > (.rows | length) then "  and \(.count - (.rows | length)) more" else empty end) end)' <<<"$out"
}
