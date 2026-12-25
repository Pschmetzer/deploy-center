# shellcheck shell=bash
# lib/x-invoice-check.sh — `deploys invoice-check`: Vercel's invoice or usage as CSV against the charges read from its billing API.
#
#   deploys invoice-check <file.csv> [--month YYYY-MM] [--tolerance 5] [--exit-zero] [--json]
#
# The columns are found by their name in the first line: the amount (BilledCost, Amount, Total, Cost, Price), the project
# (ProjectName, Project, or ProjectName in a Tags column) and the day (ChargePeriodStart, Date). Without a project column only the
# totals are compared. The month is the one of the file's days, or --month. A difference above --tolerance percent and one dollar
# is marked, as is a project on one side only; exit 1 then. A PDF is not read: export the usage as CSV. The file stays on this Mac.
# Sourced by deploys; uses costc_month_costs (lib/x-cost-centers.sh), table, die, die_usage, json.
# x-command: invoice-check | Vercel's invoice (CSV) against the measured charges of that month, per project; exit 1: they differ | deploys invoice-check <file.csv> [--month YYYY-MM] [--tolerance 5] [--exit-zero] [--json]

# invoice_read <month or "">: stdin is the CSV; {month, months, projects:{name: usd}, unassigned, total, byProject} or an error. Pure.
invoice_read() {
  jq -Rsc --arg month "$1" 'def cells: ("," + .) | [scan(",(?:\"((?:[^\"]|\"\")*)\"|([^,\"]*))") | if .[0] != null then .[0] | gsub("\"\""; "\"") else .[1] // "" end];
    def num: gsub("[$€ ]|USD"; "") | (if test("^-?[0-9]+,[0-9]{1,2}$") then sub(","; ".") else gsub(","; "") end) | tonumber? // null;
    def col($h; $names): first($names[] as $n | $h | index($n) | select(. != null)) // null;
    (ltrimstr("\ufeff") | split("\n") | map(rtrimstr("\r")) | map(select(length > 0))) as $l
    | if ($l | length) < 2 then error("no rows") else . end
    | ($l[0] | cells | map(ascii_downcase | gsub("[ _]"; ""))) as $h
    | col($h; ["billedcost", "amount", "amount(usd)", "total", "cost", "price", "effectivecost"]) as $c
    | if $c == null then error("no amount column") else . end
    | col($h; ["projectname", "project"]) as $p | col($h; ["tags"]) as $tg | col($h; ["chargeperiodstart", "date", "periodstart", "day"]) as $d
    | [$l[1:][] | cells | . as $r | ($r[$c] // "" | num) as $usd | select($usd != null)
        | {usd:$usd, project:((if $p != null then $r[$p] elif $tg != null then (($r[$tg] // "" | fromjson?) // {} | if type == "object" then .ProjectName // "" else "" end) else "" end) | tostring),
           month:(if $d != null then (($r[$d] // "")[0:7] | select(test("^[0-9]{4}-[0-9]{2}$")) // null) else null end)}] as $rows
    | ([$rows[].month | strings] | unique) as $ms
    | (if $month != "" then $month elif ($ms | length) == 1 then $ms[0] else null end) as $m
    | [$rows[] | select($d == null or .month == $m or ($ms | length) == 0)] as $rows
    | {month:$m, months:$ms, byProject:($p != null or $tg != null), rows:($rows | length), total:([$rows[].usd] | add // 0),
       projects:([$rows[] | select(.project != "")] | group_by(.project) | map({key:.[0].project, value:(map(.usd) | add)}) | from_entries),
       unassigned:([$rows[] | select(.project == "") | .usd] | add // 0)}' 2>/dev/null
}

# invoice_compare <invoice JSON> <costs JSON of costc_month_costs> <tolerance percent>: pure.
invoice_compare() {
  jq -nc --argjson i "$1" --argjson c "$2" --argjson tol "$3" 'def r2: (. * 100 | round) / 100;
    def off($a; $b): (($a - $b) | fabs) as $x | $x >= 1 and $x > ([($a | fabs), ($b | fabs)] | max) * $tol / 100;
    ($c.projects | map({key:.name, value:.total}) | from_entries) as $m
    | (if $i.byProject and ($i.projects | length) > 0 then [($i.projects + $m | keys[]) as $n | {project:$n, invoice:($i.projects[$n] // 0 | r2), measured:($m[$n] // 0 | r2)}
        | . + {difference:(.invoice - .measured | r2), marked:off(.invoice; .measured)} | select(.invoice != 0 or .measured != 0)] | sort_by(-(.difference | fabs), .project) else [] end) as $rows
    | (([$m[]] | add // 0) + ($c.unassigned // 0)) as $mt
    | {month:$i.month, currency:($c.currency // "USD"), tolerancePercent:$tol, projects:$rows,
       total:{invoice:($i.total | r2), measured:($mt | r2), difference:($i.total - $mt | r2), marked:off($i.total; $mt)}}
    | .differs = (.total.marked or any(.projects[]; .marked))'
}

x_invoice_check_main() {
  local f="" month="" tol=5 zero=0 inv costs out usage="Usage: deploys invoice-check <file.csv> [--month YYYY-MM] [--tolerance 5] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --month) month="${2:-}"; [[ "$month" =~ ^20[0-9]{2}-(0[1-9]|1[0-2])$ ]] || die_usage "$usage"; shift ;;
      --tolerance) tol="${2:-}"; [[ "$tol" =~ ^[0-9]{1,2}$ ]] || die_usage "$usage"; tol=$((10#$tol)); shift ;;
      --exit-zero) zero=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$f" ] || die_usage "$usage"; f="$1" ;;
    esac
    shift
  done
  [ -n "$f" ] || die_usage "$usage"
  [ -r "$f" ] && [ -f "$f" ] || die "$f could not be read."
  case "$(head -c 5 "$f" | tr -d '\0')" in %PDF*) die "$f is a PDF: export the usage as CSV and use that." ;; esac
  inv="$(invoice_read "$month" < "$f")" && [ -n "$inv" ] || die "$f is not a CSV with an amount column (BilledCost, Amount, Total, Cost)."
  month="$(jq -r '.month // empty' <<<"$inv")"
  [ -n "$month" ] || die "Which month is this? The file has $(jq -r 'if (.months | length) == 0 then "no days" else "days in \(.months | join(", "))" end' <<<"$inv"): add --month YYYY-MM"
  [ "$(jq .rows <<<"$inv")" != 0 ] || die "$f has no amount in $month."
  is_enabled vercel || die "invoice-check reads Vercel's charges, and Vercel is off here (deploys providers enable vercel)."
  costs="$(costc_month_costs "$month")" && [ -n "$costs" ] || die "Could not read every day of $month from Vercel's charges."
  out="$(invoice_compare "$inv" "$costs" "$tol")" || die "The invoice could not be compared."
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"
  else
    jq -r '(["", "Project", "Invoice", "Measured", "Difference"] | @tsv), (.projects[] | [(if .marked then "!" else " " end), .project, .invoice, .measured, .difference] | @tsv),
      (.total | [(if .marked then "!" else " " end), "Total", .invoice, .measured, .difference] | @tsv)' <<<"$out" | table
    jq -r 'if .differs then "\(.month): marked lines differ by more than \(.tolerancePercent)% and $1 (USD). Credits, taxes and base fees are on the invoice only." else "\(.month): invoice and measured charges agree (USD, within \(.tolerancePercent)% or $1)." end' <<<"$out"
  fi
  [ "$zero" = 1 ] || jq -e '.differs | not' <<<"$out" >/dev/null
}
