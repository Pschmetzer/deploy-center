# shellcheck shell=bash
# lib/x-heatmap.sh — `deploys heatmap [--weeks 12] [--project <name>] [--json]`: the journal as a calendar for the
# terminal, one block per day, weeks side by side, Monday on top (darker = more deploys, ! = a failure that day).
#
# Counted as `deploys digest` counts (a "deploy" is a line with the result live or a journaled start; "failed" is a
# failure) in local days (the Mac's time zone). Read-only: the journal is only read. Sourced by deploys; uses
# journal_file, INSIGHTS_JQ (lib/insights.sh) and die.
# x-command: heatmap | the last weeks as a calendar of blocks, one per day (darker = more deploys, ! = a failure that day) | deploys heatmap [--weeks 12] [--project <name>] [--json]

# heatmap_from <now> <weeks> <project>: stdin is the journal. {weeks, project, from, to, total, failures, max, grid:[[cell|null ×weeks] ×7]}
# where a cell is {day, deploys, failures}; days after today are null.
heatmap_from() {
  jq -cRs --argjson now "$1" --argjson weeks "$2" --arg project "$3" "$INSIGHTS_JQ"'
    ($now | localday) as $today
    | (($today + 3) % 7) as $wd
    | ($today - $wd - ($weeks - 1) * 7) as $start
    | lines($now; $weeks * 7 + 7) as $l
    | [ $l[] | select($project == "" or ((.name // "") | tostring) == $project)
        | {d: (.t | localday), s: started, f: (.result == "failed")} | select(.d >= $start) ] as $ev
    | ($ev | group_by(.d) | map({key: (.[0].d | tostring), value: {deploys: (map(select(.s)) | length), failures: (map(select(.f)) | length)}}) | from_entries) as $by
    | [ range(0; 7) as $r | [ range(0; $weeks) as $w | ($start + $w * 7 + $r) as $d
          | if $d > $today then null
            else {day: ($d * 86400 | strftime("%Y-%m-%d"))} + ($by[$d | tostring] // {deploys: 0, failures: 0}) end ] ] as $grid
    | {weeks: $weeks, zone: ($now | zone), project: (if $project == "" then null else $project end),
       from: ($start * 86400 | strftime("%Y-%m-%d")), to: ($today * 86400 | strftime("%Y-%m-%d")),
       total: ([$grid[][] | select(. != null) | .deploys] | add // 0),
       failures: ([$grid[][] | select(. != null) | .failures] | add // 0),
       max: ([$grid[][] | select(. != null) | .deploys] | max // 0), grid: $grid}'
}

# heatmap_print: stdin is heatmap_from JSON.
heatmap_print() {
  jq -r '
    def glyph($c; $max): if $c.deploys == 0 then "·" else
      (if $max <= 4 then ($c.deploys | if . >= 3 then "▓" elif . == 2 then "▒" else "░" end)
       else (($c.deploys * 4 / $max) | ceil | if . >= 4 then "█" elif . == 3 then "▓" elif . == 2 then "▒" else "░" end) end) end;
    . as $h | ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"] as $names
    | "Deploys per day, \($h.from) to \($h.to) (\($h.zone))\(if $h.project then ", project \($h.project)" else "" end)",
      ( range(0; 7) as $r | "  \($names[$r]) " + ([$h.grid[$r][] | if . == null then " " elif .failures > 0 then "!" else glyph(.; $h.max) end] | join(" ")) ),
      "  · none  ░ few  ▒ some  ▓ many  █ most  ! a failure that day",
      "  \($h.total) deploy\(if $h.total == 1 then "" else "s" end), \($h.failures) failure\(if $h.failures == 1 then "" else "s" end) in \($h.weeks) week\(if $h.weeks == 1 then "" else "s" end)"'
}

x_heatmap_main() {
  local weeks=12 project="" jf now
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --weeks) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--weeks takes a number of weeks, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--weeks takes a number of weeks, 1 or more"; weeks="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys heatmap [--weeks 12] [--project <name>] [--json]" ;;
    esac
    shift
  done
  [ "$weeks" -le 104 ] || die_usage "--weeks: 104 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  if [ "${json:-0}" = 1 ]; then heatmap_from "$now" "$weeks" "$project" < "$jf" | jq .
  else heatmap_from "$now" "$weeks" "$project" < "$jf" | heatmap_print; fi
}
