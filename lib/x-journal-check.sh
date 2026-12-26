# shellcheck shell=bash
# lib/x-journal-check.sh — `deploys journal-check [--limit 50] [--json]`: the journal checked on itself, line by line.
#
# Problems: a line that is no JSON object, an empty line, a line without "at", "name" or "result", a time that is no ISO
# time, a time in the future (more than 5 minutes ahead of this clock), a result no writer uses, a line more than 5 minutes
# older than the one before it (out of order; a line in the future is not compared: the app and the CLI write at the same time, so seconds do not count), and a
# line written twice. Each with its line number. Exit 1 when there is one. `deploys journal verify` checks the hash chain;
# this checks what the other commands read. Read-only: the journal is not changed. Sourced by deploys; uses journal_file,
# die and die_usage.
# x-command: journal-check | the journal checked line by line: broken lines, future times, unknown results, out of order, doubles | deploys journal-check [--limit 50] [--json]

# The results the app (Journal.swift, Kind) and the CLI write.
JOURNAL_RESULTS='["live","preview","rollback","forced","failed","skipped","cancelled","other","note","ack","locked","unlocked","shed",
"ok","ended","check-removed","migration-resolved","migration","merged","resolved","updated","fixed","passed","handed","done","red","started","stalled"]'

# journal_check_from <now> <limit>: stdin is the journal.
journal_check_from() {
  jq -cRs --argjson now "$1" --argjson limit "$2" --argjson known "$JOURNAL_RESULTS" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    (split("\n") | if length > 0 and .[-1] == "" then .[:-1] else . end) as $raw
    | [ $raw | to_entries[] | {n: (.key + 1), s: .value, j: (.value | try fromjson catch null)} ] as $l
    | [ $l[] | if (.s | test("^\\s*$")) then {line: .n, kind: "empty", text: "an empty line"}
        elif (.j | type) != "object" then {line: .n, kind: "broken", text: "no JSON object: \(.s[0:60])"}
        else (.j as $o | .n as $n
          | ([ "at", "name", "result" ][] | select(($o[.] // "") == "") | {line: $n, kind: "missing", text: "no \"\(.)\""}),
            (if ($o.at // "") != "" and ($o | ts) == null then {line: $n, kind: "time", text: "\"\($o.at | tostring | .[0:40])\" is no ISO time"} else empty end),
            (($o | ts) as $t | if $t != null and $t > $now + 300 then {line: $n, kind: "future", text: "\($o.at) is in the future"} else empty end),
            (if ($o.result // "") != "" and ($known | index($o.result | tostring)) == null then {line: $n, kind: "result", text: "unknown result \"\($o.result | tostring | .[0:30])\""} else empty end))
        end ] as $own
    | [ $l | map(select((.j | type) == "object") | {n, t: (.j | ts)} | select(.t != null and .t <= $now + 300))
        | range(1; length) as $i | .[$i - 1] as $a | .[$i] as $b
        | select($b.t < $a.t - 300) | {line: $b.n, kind: "order", text: "older than line \($a.n) by \((($a.t - $b.t) / 60) | floor) minutes"} ] as $order
    | [ $l | map(select((.j | type) == "object")) | group_by(.s)[] | select(length > 1) | .[0].n as $first
        | .[1:][] | {line: .n, kind: "double", text: "the same as line \($first)"} ] as $doubles
    | ($own + $order + $doubles | sort_by(.line)) as $all
    | {lines: ($l | length), readable: ($l | map(select((.j | type) == "object")) | length),
       oldest: ([$l[] | select((.j | type) == "object") | .j | ts | select(. != null)] | min | if . == null then null else todate end),
       newest: ([$l[] | select((.j | type) == "object") | .j | ts | select(. != null)] | max | if . == null then null else todate end),
       problems: ($all | length), byKind: ($all | group_by(.kind) | map({key: .[0].kind, value: length}) | from_entries),
       shown: ($all[0:$limit] | length), list: $all[0:$limit]}'
}

journal_check_print() {  # <file> ; stdin is the JSON
  jq -r --arg f "$1" '
    "Journal \($f): \(.lines) lines, \(.readable) readable\(if .oldest then ", \(.oldest) to \(.newest)" else "" end)",
    (if .problems == 0 then "  No problem found."
     else (.list[] | "  line \(.line): \(.kind): \(.text)"),
          (if .shown < .problems then "  … and \(.problems - .shown) more (--limit)" else empty end),
          "\(.problems) problem(s): \(.byKind | to_entries | map("\(.value) \(.key)") | join(", "))" end)'
}

x_journal_check_main() {
  local limit=50 jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --limit) case "${2:-}" in ''|*[!0-9]*|0|??????*) die_usage "--limit takes a number, 1 or more" ;; esac; limit="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys journal-check [--limit 50] [--json]" ;;
    esac
    shift
  done
  jf="$(journal_file)"; now="$(date +%s)"
  if [ ! -s "$jf" ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg f "$jf" '{file:$f, lines:0, problems:0, list:[]}'; else echo "Journal $jf: empty or not there yet."; fi
    return 0
  fi
  out="$(journal_check_from "$now" "$limit" < "$jf")" || die "Could not read $jf"
  if [ "${json:-0}" = 1 ]; then jq --arg f "$jf" '{file: $f} + .' <<<"$out"; else journal_check_print "$jf" <<<"$out"; fi
  [ "$(jq -r .problems <<<"$out")" = 0 ]
}
