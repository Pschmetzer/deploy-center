# shellcheck shell=bash
# lib/x-report.sh — `deploys report`: the week or the month in one report, from the journal.
#
#   deploys report [--week | --month | --quarter] [--json | --csv | --md | --html] [--no-savings]
#
# --week is the last 7 days (the default), --month the last 30, --quarter the last 90 (against the 90 before; IDEEN-NEU #189). The report holds the deploys, the failures and their
# rate, the build minutes (the `seconds` the app writes on "live" lines), the slowest builds, the projects, the same
# numbers for the period before (to compare), and the money saved by auto-deploy off (the estimate of `deploys ledger`,
# which needs the network: --no-savings leaves it out). --csv prints one line per project (for a spreadsheet);
# --md the same report as Markdown, a table per project (for an issue, a wiki or a monthly mail; IDEEN-12 E #60).
# Reads only; starts nothing. Sourced by deploys; uses journal_file, SELF, die_usage, json and digest_savings.
# x-command: report | the week or the month: deploys, failures, build minutes, savings, slowest builds | deploys report [--week|--month|--quarter] [--json|--csv|--md|--html] [--no-savings]

# report_from <now epoch> <days>: stdin is the journal (JSON lines); prints the report as one JSON object.
report_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" "$PRMERGE_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
    def started: .followUp != true and ((.result == "live" and (.platform | IN("cli", "claude", "disk") | not)) or (.result == "other" and ((.detail // "") | tostring | test("^Started"))));
    def secs: if (.seconds | type) == "number" and .seconds > 0 then .seconds else 0 end;
    def rate($d; $f): if $d + $f == 0 then null else ($f * 1000 / ($d + $f) | round / 10) end;
    def mins: map(secs) | add // 0 | . / 6 | round / 10;
    [split("\n")[] | fromjson? | select(type == "object") | select(prmerge_failed | not) | . + {t: ts} | select(.t != null and .t <= $now)] as $all
    | ($now - $days * 86400) as $since
    | ($all | map(select(.t >= $since))) as $l
    | ($all | map(select(.t >= $since - $days * 86400 and .t < $since))) as $p
    | def sums($x): ($x | map(select(started)) | length) as $d | ($x | map(select(.result == "failed")) | length) as $f
        | {deploys:$d, failures:$f, failureRate:rate($d; $f), buildMinutes:($x | map(select(.result == "live" or .result == "failed")) | mins)};
      {period:(if $days == 7 then "week" elif $days == 30 then "month" elif $days == 90 then "quarter" else "days" end), days:$days,
       since:($since | todate), until:($now | todate)}
      + sums($l)
      + {rollbacks:($l | map(select(.result == "rollback")) | length),
         previous:sums($p),
         slowestBuilds:($l | map(select(.result == "live" and secs > 0)) | sort_by(-.seconds, .name)
           | .[0:5] | map({at:.at, name:(.name // "" | clean), platform:(.platform // "" | clean), seconds:.seconds})),
         projects:($l | map(select(started or .result == "failed")) | group_by([(.platform // ""), (.name // "")])
           | map({name:(.[0].name // "" | clean), platform:(.[0].platform // "" | clean),
                  deploys:(map(select(started)) | length), failures:(map(select(.result == "failed")) | length),
                  buildMinutes:(map(select(.result == "live" or .result == "failed")) | mins)})
           | sort_by(-.deploys, -.failures, .name))}'
}

# report_print: stdin is the report JSON; a few lines for a person.
report_print() {
  jq -r '
    def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
    def delta($a; $b): if $b == 0 then "" else " (\(if $a >= $b then "+" else "" end)\($a - $b) against the \(.days) days before)" end;
    def dur: if . >= 60 then "\(. / 60 | floor)m \(. % 60 | floor)s" else "\(. | floor)s" end;
    "Report of the last \(if .period == "week" or .period == "month" or .period == "quarter" then .period else plural(.days; "day") end) (\(.since[0:10]) to \(.until[0:10]))",
    "  Deploys: \(.deploys)\(delta(.deploys; .previous.deploys))",
    "  Failures: \(.failures)\(if .failureRate != null then " (\(.failureRate)%)" else "" end)\(delta(.failures; .previous.failures))",
    "  Build minutes: \(.buildMinutes)\(if .previous.buildMinutes > 0 then " (\(.previous.buildMinutes) before)" else "" end)",
    "  Rolled back: \(.rollbacks)",
    (if .savings != null then
       "  Saved by auto-deploy off (estimate since \(.savings.since // "it went off")): \(.savings.skippedBuilds) builds\(if .savings.usd != null then ", about $\(.savings.usd)" else "" end)"
     elif .savingsAsked then "  Saved: not available (no ledger yet: deploys ledger)" else empty end),
    (if (.slowestBuilds | length) > 0 then "  Slowest builds:", (.slowestBuilds[] | "    \(.seconds | dur)  \(.name) (\(.platform)) \(.at[0:16] | sub("T"; " "))") else empty end),
    (if (.projects | length) > 0 then "  Projects:", (.projects[] | "    \(.name) (\(.platform)): \(plural(.deploys; "deploy")), \(.failures) failed, \(plural(.buildMinutes; "build minute"))")
     else "  Nothing in the journal for this time." end)'
}

# report_csv: stdin is the report JSON; one line per project, a header first. Cells are quoted; a leading = + - @ is
# defused so a spreadsheet does not read a project name as a formula.
report_csv() {
  jq -r '
    def cell: tostring | (if test("^[=+@-]") then "'"'"'" + . else . end) | "\"" + gsub("\""; "\"\"") + "\"";
    "project,platform,deploys,failures,build_minutes",
    (.projects[] | [(.name | cell), (.platform | cell), .deploys, .failures, .buildMinutes] | join(","))'
}

# report_md: stdin is the report JSON; the report as Markdown. A | or a line break in a name cannot break the table.
report_md() {
  jq -r '
    def cell: tostring | gsub("[|]"; "\\|") | gsub("[\r\n]"; " ");
    def dur: if . >= 60 then "\(. / 60 | floor)m \(. % 60 | floor)s" else "\(. | floor)s" end;
    "## Deploy report: \(.since[0:10]) to \(.until[0:10])", "",
    "| | This \(if .period == "days" then "time" else .period end) | Before |", "|---|---:|---:|",
    "| Deploys | \(.deploys) | \(.previous.deploys) |",
    "| Failures | \(.failures)\(if .failureRate != null then " (\(.failureRate)%)" else "" end) | \(.previous.failures) |",
    "| Build minutes | \(.buildMinutes) | \(.previous.buildMinutes) |",
    "| Rolled back | \(.rollbacks) | |",
    (if .savings != null then "", "Saved by auto-deploy off (estimate): \(.savings.skippedBuilds) builds\(if .savings.usd != null then ", about $\(.savings.usd)" else "" end)." else empty end),
    (if (.projects | length) > 0 then "", "| Project | Platform | Deploys | Failed | Build minutes |", "|---|---|---:|---:|---:|",
       (.projects[] | "| \(.name | cell) | \(.platform | cell) | \(.deploys) | \(.failures) | \(.buildMinutes) |")
     else "", "Nothing in the journal for this time." end),
    (if (.slowestBuilds | length) > 0 then "", "Slowest builds:", "", (.slowestBuilds[] | "- \(.seconds | dur): \(.name | cell) (\(.platform | cell)), \(.at[0:16] | sub("T"; " "))") else empty end)'
}

# report_html: stdin is the report JSON; one page without scripts or anything loaded from outside, with a bar per project.
# Print it from the browser for a PDF. Every text goes through @html.
report_html() {
  jq -r '
    def h: tostring | @html;
    def dur: if . >= 60 then "\(. / 60 | floor)m \(. % 60 | floor)s" else "\(. | floor)s" end;
    ([.projects[].deploys] | max // 1 | if . < 1 then 1 else . end) as $top
    | "<!doctype html>", "<html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\">",
    "<title>Deploy report \(.since[0:10] | h) to \(.until[0:10] | h)</title>",
    "<style>:root{color-scheme:light dark}body{font:16px/1.5 system-ui,sans-serif;max-width:52rem;margin:2rem auto;padding:0 1rem}table{border-collapse:collapse;width:100%;margin:1rem 0}th,td{text-align:left;padding:.35rem .6rem;border-bottom:1px solid #8884}.n{text-align:right;font-variant-numeric:tabular-nums}.bar{display:block;height:.7rem;min-width:2px;background:#2a6fdb;border-radius:2px;print-color-adjust:exact;-webkit-print-color-adjust:exact}</style></head><body>",
    "<h1>Deploy report</h1><p>\(.since[0:10] | h) to \(.until[0:10] | h)</p>",
    "<table><thead><tr><th scope=\"col\"></th><th scope=\"col\" class=\"n\">This \(if .period == "days" then "time" else .period end | h)</th><th scope=\"col\" class=\"n\">Before</th></tr></thead><tbody>",
    (["Deploys", .deploys, .previous.deploys], ["Failures", "\(.failures)\(if .failureRate != null then " (\(.failureRate)%)" else "" end)", .previous.failures],
     ["Build minutes", .buildMinutes, .previous.buildMinutes], ["Rolled back", .rollbacks, ""]
     | "<tr><th scope=\"row\">\(.[0] | h)</th><td class=\"n\">\(.[1] | h)</td><td class=\"n\">\(.[2] | h)</td></tr>"), "</tbody></table>",
    (if .savings != null then "<p>Saved by auto-deploy off (estimate): \(.savings.skippedBuilds | h) builds\(if .savings.usd != null then ", about $\(.savings.usd | h)" else "" end).</p>" else empty end),
    (if (.projects | length) > 0 then "<h2>Projects</h2><table><thead><tr><th scope=\"col\">Project</th><th scope=\"col\">Platform</th><th scope=\"col\" class=\"n\">Deploys</th><th scope=\"col\" style=\"width:30%\"><span aria-hidden=\"true\"></span></th><th scope=\"col\" class=\"n\">Failed</th><th scope=\"col\" class=\"n\">Build minutes</th></tr></thead><tbody>",
       (.projects[] | "<tr><td>\(.name | h)</td><td>\(.platform | h)</td><td class=\"n\">\(.deploys | h)</td><td aria-hidden=\"true\"><span class=\"bar\" style=\"width:\(.deploys * 100 / $top | floor)%\"></span></td><td class=\"n\">\(.failures | h)</td><td class=\"n\">\(.buildMinutes | h)</td></tr>"), "</tbody></table>"
     else "<p>Nothing in the journal for this time.</p>" end),
    (if (.slowestBuilds | length) > 0 then "<h2>Slowest builds</h2><ul>", (.slowestBuilds[] | "<li>\(.seconds | dur): \(.name | h) (\(.platform | h)), \(.at[0:16] | sub("T"; " ") | h)</li>"), "</ul>" else empty end),
    "</body></html>"'
}

x_report_main() {
  local days=7 savings=1 fmt=text jf now out sv=null
  [ "${json:-0}" != 1 ] || fmt=json   # deploys takes --json off the line itself
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --week) days=7 ;;
      --month) days=30 ;;
      --quarter) days=90 ;;
      --json) fmt=json ;;
      --csv) fmt=csv ;;
      --md|--markdown) fmt=md ;;
      --html) fmt=html ;;
      --no-savings) savings=0 ;;
      *) die_usage "Unknown option $1. Usage: deploys report [--week|--month|--quarter] [--json|--csv|--md|--html] [--no-savings]" ;;
    esac
    shift
  done
  jf="$(journal_all_file)"; now="$(date +%s)"
  if [ -s "$jf" ]; then out="$(report_from "$now" "$days" < "$jf")"; else out="$(report_from "$now" "$days" < /dev/null)"; fi
  # The CSV is per project; it needs no savings, so it never asks the network.
  if [ "$savings" = 1 ] && [ "$fmt" != csv ] && declare -F digest_savings >/dev/null; then
    local led; led="$("$SELF" ledger --json 2>/dev/null)" || { led="${led:-null}"; echo "deploys report: deploys ledger failed, so the savings may be missing." >&2; }
    sv="$(digest_savings "$led")"
  fi
  out="$(jq -c --argjson s "${sv:-null}" --argjson a "$([ "$savings" = 1 ] && echo true || echo false)" '. + {savings:$s, savingsAsked:$a}' <<<"$out")"
  # The load of this Mac over the last week (lib/x-perf-out.sh).
  if declare -F perfout_week_json >/dev/null; then out="$(jq -c --argjson m "$(perfout_week_json || echo null)" '. + {mac: $m}' <<<"$out")"; fi
  case "$fmt" in
    json) json=1; jq . <<<"$out" ;;
    csv) report_csv <<<"$out" ;;
    html) report_html <<<"$out" ;;
    md) report_md <<<"$out"; ! declare -F perfout_week >/dev/null || perfout_week md <<<"$out" ;;
    *) report_print <<<"$out"; ! declare -F perfout_week >/dev/null || perfout_week text <<<"$out" ;;
  esac
}
