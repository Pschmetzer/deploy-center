# shellcheck shell=bash
# lib/x-dora.sh — `deploys dora`: the four DORA metrics from the journal (and GitHub for the lead time).
#
#   deploys dora [--days 30] [--project <p>] [--offline] [--markdown] [--json]
#
#   deployment frequency   deploys that went live (live, forced) per day in the period
#   lead time for changes  from a pull request's merge to the deploy that took it live: the median. The pull requests
#                          come from the journal line of each start (`deploys shipped`), their merge time from gh
#                          (`repos/<repo>/pulls/<n>`, kept in dora-cache.json: a merge time never changes);
#                          --offline leaves GitHub out and the lead time unknown
#   change failure rate    deploys that went live and were rolled back before the next one, of all that went live
#   time to restore        from a failed deploy to the next one of that project that went live: the median
#
# Each comes with its band from the DORA report (elite, high, medium, low). Reads only. Sourced by deploys; uses
# journal_file, CONFIG_DIR, atomic_write, die_usage, json, DEPLOYS_NOW (tests).
# x-command: dora | the four DORA metrics from the journal: deploy frequency, lead time, change failure rate, time to restore | deploys dora [--days 30] [--project <p>] [--offline] [--markdown] [--json]

# DORA_BANDS: the band of each metric of {deploys, days, leadTime, changeFailureRate, timeToRestore}, as the DORA report
# sets them; the iPhone app (WeeklyReport.bands) uses the same, both checked against ios/Tests/fixtures/dora-bands/cases.json.
DORA_BANDS='def dora_bands: {
  frequency: ((.deploys / .days) as $f | if .deploys == 0 then null elif $f >= 1 then "elite" elif $f >= (1 / 7) then "high" elif $f >= (1 / 30) then "medium" else "low" end),
  leadTime: (if .leadTime == null then null elif .leadTime < 86400 then "elite" elif .leadTime < 7 * 86400 then "high" elif .leadTime < 30 * 86400 then "medium" else "low" end),
  changeFailureRate: (if .changeFailureRate == null then null elif .changeFailureRate <= 5 then "elite" elif .changeFailureRate <= 10 then "high" elif .changeFailureRate <= 15 then "medium" else "low" end),
  timeToRestore: (if .timeToRestore == null then null elif .timeToRestore < 3600 then "elite" elif .timeToRestore < 86400 then "high" elif .timeToRestore < 7 * 86400 then "medium" else "low" end)};'

# dora_from <now> <days> <project> <merge times JSON {"repo#n": epoch}>: stdin is the journal; one JSON object. Pure.
dora_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg p "$3" --argjson merged "$4" "$DORA_BANDS""$PRMERGE_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def median: sort as $s | ($s | length) as $n | if $n == 0 then null elif $n % 2 == 1 then $s[($n - 1) / 2] else (($s[$n / 2 - 1] + $s[$n / 2]) / 2) end;
    def islive: (.platform | IN("cli", "claude", "disk") | not) and (.result == "live" or .result == "forced");
    ($now - $days * 86400) as $since
    | [split("\n")[] | fromjson? | select(type == "object") | select(prmerge_failed | not) | . + {t: ts} | select(.t != null and .t <= $now)
        | select($p == "" or ((.name // "") | tostring) == $p)] | sort_by(.t) as $all
    | [$all[] | select(.t >= $since)] as $in
    | [$in[] | select(islive)] as $live
    # change failure: a live deploy whose project saw a rollback before its next live deploy
    | ([$live[] | . as $d | ($all | map(select(.name == $d.name and (.platform // "") == ($d.platform // "") and .t > $d.t and (islive or .result == "rollback"))) | .[0]) as $next
        | select($next != null and $next.result == "rollback")] | length) as $rolled
    # time to restore: failed → next live of that project
    | [$in[] | select(.result == "failed") | . as $f | ($all | map(select(.name == $f.name and (.platform // "") == ($f.platform // "") and .t > $f.t and islive)) | .[0]) as $ok
        | select($ok != null) | [$f.name, $f.t, ($ok.t - $f.t)]] | unique | map(.[2]) as $restores
    # lead time: each start with pull requests → the next result of that project; when it went live, merge → live
    | [$in[] | select((.prs | type) == "array" and (.prs | length) > 0 and (.repo // "") != "") | . as $s
        | ($all | map(select(.name == $s.name and (.platform // "") == ($s.platform // "") and .t >= $s.t and (islive or .result == "failed" or .result == "cancelled"))) | .[0]) as $end
        | select($end != null and ($end | islive))
        | $s.prs[] | ($merged["\($s.repo)#\(.n)"] // null) as $m | select($m != null and $m <= $end.t) | ($end.t - $m)] as $leads
    | ($live | length) as $nl
    | {days: $days, project: (if $p == "" then null else $p end),
       deploys: $nl, perDay: (($nl / $days) * 100 | round / 100),
       leadTime: ($leads | median | if . == null then null else round end), leadSamples: ($leads | length),
       changeFailureRate: (if $nl == 0 then null else (($rolled / $nl) * 1000 | round / 10) end), rolledBack: $rolled,
       timeToRestore: ($restores | median | if . == null then null else round end), restores: ($restores | length)}
    | . + {bands: dora_bands}'
}

# dora_dur <seconds>: "42m", "5.5h", "3.2d". Pure.
dora_dur() {
  if [ "$1" -lt 3570 ]; then echo "$(( ($1 + 30) / 60 ))m"
  elif [ "$1" -lt 172800 ]; then awk -v s="$1" 'BEGIN { printf "%.1fh\n", s / 3600 }'
  else awk -v s="$1" 'BEGIN { printf "%.1fd\n", s / 86400 }'; fi
}

# dora_merged <journal> <now> <days> <project> <offline 0|1>: {"repo#n": merge epoch} for the pull requests of the
# period, from dora-cache.json and gh for the rest.
dora_merged() {
  local cf="$CONFIG_DIR/dora-cache.json" cache keys k repo n m changed=0
  cache="$(jq -c 'if type == "object" then . else {} end' "$cf" 2>/dev/null)" || cache=""
  [ -n "$cache" ] || cache="{}"
  if [ "$5" = 1 ] || ! command -v gh >/dev/null 2>&1; then echo "$cache"; return 0; fi
  keys="$(jq -rRs --argjson now "$2" --argjson days "$3" --arg p "$4" --argjson c "$cache" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    [split("\n")[] | fromjson? | select(type == "object" and (.prs | type) == "array" and (.repo // "") != "")
      | select($p == "" or .name == $p) | select((ts // 0) >= ($now - $days * 86400)) | .repo as $r | .prs[] | "\($r)#\(.n)"]
    | unique | map(select($c[.] == null)) | .[]' "$1" 2>/dev/null)" || keys=""
  for k in $keys; do
    repo="${k%#*}"; n="${k##*#}"
    [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && [[ "$n" =~ ^[0-9]+$ ]] || continue
    m="$(gh api --cache 24h "repos/$repo/pulls/$n" --jq '.merged_at // empty' 2>/dev/null | head -n 1)" || m=""
    [ -n "$m" ] || continue
    cache="$(jq -c --arg k "$k" --arg m "$m" '. + {($k): ($m | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601)}' <<<"$cache" 2>/dev/null)" && changed=1
  done
  [ "$changed" = 0 ] || { mkdir -p "$CONFIG_DIR" && printf '%s\n' "$cache" | atomic_write "$cf"; } 2>/dev/null || true
  echo "$cache"
}

dora_print() {
  local w="$1" md="$2" b="  " lt tr
  [ "$md" = 1 ] && b="- "
  lt="$(jq -r '.leadTime // ""' <<<"$w")"; tr="$(jq -r '.timeToRestore // ""' <<<"$w")"
  [ -z "$lt" ] || lt="$(dora_dur "$lt")"; [ -z "$tr" ] || tr="$(dora_dur "$tr")"
  if [ "$md" = 1 ]; then echo "## DORA metrics, last $(jq -r .days <<<"$w") days$(jq -r 'if .project then " (\(.project))" else "" end' <<<"$w")"; echo
  else echo "DORA metrics, last $(jq -r .days <<<"$w") days$(jq -r 'if .project then " (\(.project))" else "" end' <<<"$w"):"; fi
  jq -r --arg b "$b" --arg lt "$lt" --arg tr "$tr" '
    def band($x): if $x == null then "" else "  [\($x)]" end;
    def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
    "\($b)deployment frequency: \(.deploys) live, \(.perDay) a day\(band(.bands.frequency))",
    "\($b)lead time for changes: \(if $lt == "" then "unknown (no pull request with a merge time in the journal)" else "\($lt) median, \(plural(.leadSamples; "pull request"))" end)\(band(.bands.leadTime))",
    "\($b)change failure rate: \(if .changeFailureRate == null then "unknown (nothing went live)" else "\(.changeFailureRate)% (\(.rolledBack) rolled back)" end)\(band(.bands.changeFailureRate))",
    "\($b)time to restore: \(if $tr == "" then "no failure was restored" else "\($tr) median, \(plural(.restores; "failure"))" end)\(band(.bands.timeToRestore))"' <<<"$w"
}

x_dora_main() {
  local days=30 p="" offline=0 md=0 jf now merged w usage="Usage: deploys dora [--days 30] [--project <p>] [--offline] [--markdown] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "--days takes a number of days (1 or more)"; shift ;;
      --project|-p) p="${2:-}"; [ -n "$p" ] || die_usage "--project takes a project name"; shift ;;
      --offline) offline=1 ;;
      --markdown|--md) md=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  jf="$(journal_all_file)"
  if [ -s "$jf" ]; then merged="$(dora_merged "$jf" "$now" "$days" "$p" "$offline")"; else merged="{}"; fi
  w="$( { [ ! -s "$jf" ] || cat "$jf"; } | dora_from "$now" "$days" "$p" "$merged")" || w=""
  [ -n "$w" ] || die "Could not read the journal $jf."
  if [ "${json:-0}" = 1 ]; then echo "$w"; return 0; fi
  dora_print "$w" "$md"
}
