# shellcheck shell=bash
# lib/x-eta.sh — `deploys eta [<project>...] [--days 90] [--json]`: how long the waiting deploys will take.
#
# Each project's typical build is the median (p50) of its timed builds in the journal (as `buildtimes` counts them). Without
# names it takes what `changed` lists (asks the platforms and GitHub); with names only those (offline). It says two times:
# one after the other (the sum), and all at once (the slowest, as deploy-changed starts them together; a host may queue
# builds past its limit of parallel builds). A project without a timed build counts with the median of all others and is
# marked. Reads only. Sourced by deploys; uses journal_file, insights_window and INSIGHTS_JQ (lib/insights.sh),
# buildtimes_from (lib/x-buildtimes.sh), SELF, die, die_usage, json.
# x-command: eta | how long the waiting deploys take: one after the other and all at once, from the median build times | deploys eta [<project>...] [--days 90] [--json]

# eta_from <names JSON: [{platform, name}]> <buildtimes JSON>: the estimate. Pure.
eta_from() {
  jq -nc --argjson want "$1" --argjson bt "$2" '
    def bare: split("/") | .[1:] | join("/");
    def plat: split("/")[0] | ascii_downcase;
    ($bt.projects | map(.p50) | sort | if length == 0 then null elif length % 2 == 1 then .[(length / 2 | floor)] else ((.[length / 2 - 1] + .[length / 2]) / 2 | round) end) as $all
    | [$want[] | . as $w
        | ([$bt.projects[] | select((.project | bare) == $w.name and ($w.platform == null or (.project | plat) == ($w.platform | ascii_downcase)))]
           | max_by(.builds)) as $m
        | {platform:$w.platform, name:$w.name, seconds:(if $m then $m.p50 else $all end), builds:(if $m then $m.builds else 0 end), known:($m != null)}]
    | . as $rows
    | {projects:$rows, count:($rows | length), unknown:([$rows[] | select(.known | not)] | length),
       sequential:(if any($rows[]; .seconds == null) then null else ([$rows[].seconds] | add // 0) end),
       parallel:(if any($rows[]; .seconds == null) then null else ([$rows[].seconds] | max // 0) end)}'
}

eta_print() {
  jq -r '
    def t: if . == null then "unknown" elif . < 120 then "\(.) s" else "\((. / 6 | round) / 10) min" end;
    if .count == 0 then "Nothing waits: no deploy to time."
    else
      "Deploying \(.count) project(s):",
      (.projects[] | "  \(if .platform then .platform + "/" else "" end)\(.name)  ≈ \(.seconds | t)\(if .known then "  (median of \(.builds) build\(if .builds == 1 then "" else "s" end))" else "  (no timed build: the median of the others)" end)"),
      "One after the other ≈ \(.sequential | t); all at once ≈ \(.parallel | t) (a host may queue builds past its parallel limit).",
      (if .unknown > 0 and .sequential == null then "The journal has no timed builds yet: the app writes them as deploys end." else empty end)
    end'
}

x_eta_main() {
  local days=90 names=() want jf now bt out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      -*) die_usage "Unknown option $1. Usage: deploys eta [<project>...] [--days 90] [--json]" ;;
      *) case "$1" in *[!A-Za-z0-9._:/@-]*) die "A project name has letters, digits and . _ : / @ - only" ;; esac; names+=("$1") ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  if [ "${#names[@]}" -gt 0 ]; then
    want="$(printf '%s\n' "${names[@]}" | jq -Rnc '[inputs | select(length > 0) | if test("^[a-z0-9-]+:") then {platform:(split(":")[0]), name:(split(":")[1:] | join(":"))} else {platform:null, name:.} end]')"
  else
    want="$("$SELF" changed --json 2>/dev/null | jq -c 'if type == "array" then map({platform, name}) else empty end')" || want=""
    [ -n "$want" ] || die "Could not tell what waits (deploys changed). Name the projects: deploys eta <project>..."
  fi
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  bt="$(set -o pipefail; insights_window "$now" "$days" < "$jf" | buildtimes_from "$now" "$days")" || die "Could not read the journal"
  out="$(eta_from "$want" "$bt")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else eta_print <<<"$out"; fi
}
