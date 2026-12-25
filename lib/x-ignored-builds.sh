# shellcheck shell=bash
# lib/x-ignored-builds.sh — `deploys ignored-builds`: how often the "Ignored Build Step" of a Vercel project saved a
# build, and about how many build minutes. Reads only.
#
#   deploys ignored-builds [--days 30] [--json]
#
# The list of deployments (GET /v6/deployments, https://vercel.com/docs/rest-api/deployments/list-deployments) has a
# skipped one as CANCELED with an errorMessage that names the "Ignored Build Step"; other cancels do not count.
# The minutes are an estimate: each skipped build at the median of the project's finished builds in the same time,
# whole minutes as Vercel bills them. Without a finished build the minutes are unknown, not 0.
# Sourced by deploys; uses die, die_usage, json, table, vercel_call.
# x-command: ignored-builds | how often Vercel's Ignored Build Step skipped a build, per project, and about how many build minutes that saved (reads only) | deploys ignored-builds [--days 30] [--json]

# vdl_fetch <since, epoch seconds> <outfile>: every Vercel deployment since then, one JSON object per line. Prints
# "full" or, after 30 pages (3000 deployments), "cut".
vdl_fetch() {
  local out="$2" since="${1}000" until="" prev="" page pages=0
  : > "$out"
  while :; do
    page="$(vercel_call "/v6/deployments?limit=100&since=$since${until:+&until=$until}")" || die "Could not list the Vercel deployments"
    jq -e '.deployments | type == "array"' >/dev/null 2>&1 <<<"$page" \
      || die "Could not list the Vercel deployments: the answer has no list"
    jq -c '.deployments[]' <<<"$page" >> "$out"
    prev="$until"; until="$(jq -r '.pagination.next // empty' <<<"$page")"
    pages=$((pages + 1))
    case "$until" in ''|*[!0-9]*) echo full; return 0 ;; esac
    [ "$until" != "$prev" ] && [ "$pages" -lt 30 ] || { echo cut; return 0; }
  done
}

# ib_from <days> <full|cut>: stdin is one deployment per line. Pure.
ib_from() {
  jq -sc --argjson days "$1" --arg full "$2" '
    def median: sort | if length == 0 then null else .[((length - 1) / 2 | floor)] end;
    def skipped: (.state // .readyState) == "CANCELED" and ((.errorMessage // "") | test("Ignored Build Step"));
    def built: (.state // .readyState) as $s | $s == "READY" or $s == "ERROR";
    [ group_by(.name // "?")[]
      | {project: (.[0].name // "?"), ignored: (map(select(skipped)) | length), built: (map(select(built)) | length),
         per: ([ .[] | select((.state // .readyState) == "READY" and .buildingAt and .ready and .ready >= .buildingAt)
                 | ((.ready - .buildingAt) / 60000 | ceil) | if . < 1 then 1 else . end ] | median)}
      | select(.ignored > 0)
      | {project, ignored, built, minutesPerBuild: .per, savedMinutes: (if .per == null then null else .ignored * .per end)} ]
    | sort_by([-.ignored, .project]) as $rows
    | {days: $days, complete: ($full == "full"), projects: $rows,
       total: {ignored: ($rows | map(.ignored) | add // 0), savedMinutes: ($rows | map(.savedMinutes // 0) | add // 0),
               minutesComplete: ($rows | all(.savedMinutes != null))}}'
}

ib_print() {
  jq -r '"Builds skipped by the Ignored Build Step, last \(.days) days",
    (if (.projects | length) == 0 then "  None in this time."
     else (["  project", "skipped", "built", "minutes saved (about)"] | @tsv),
       (.projects[] | ["  " + .project, .ignored, .built, (.savedMinutes // "?")] | @tsv),
       "  \(.total.ignored) skipped, about \(.total.savedMinutes) build minutes saved\(if .total.minutesComplete then "" else " (more where no finished build gave a length)" end)."
     end),
    (if .complete then empty else "  Only the newest 3000 deployments were read; the real numbers may be higher." end)' | table
}

x_ignored_builds_main() {
  local days=30 usage="Usage: deploys ignored-builds [--days 30] [--json]" full out t
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0*) die_usage "--days takes a number from 1 to 90" ;; esac
        [ "${#2}" -le 2 ] && [ "$2" -le 90 ] || die_usage "--days takes a number from 1 to 90"
        days="$2"; shift ;;
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  t="$(mktemp)"
  full="$(vdl_fetch "$(($(date +%s) - days * 86400))" "$t")" || { rm -f "$t"; return 1; }
  out="$(ib_from "$days" "$full" < "$t")"; rm -f "$t"
  [ -n "$out" ] || die "Could not read the list of deployments"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else ib_print <<<"$out"; fi
}
