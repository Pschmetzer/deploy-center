# shellcheck shell=bash
# lib/x-build-machines.sh — `deploys build-machines`: which machine builds each Vercel project, and what is billed
# on top. Reads only.
#
#   deploys build-machines [--json]
#   deploys build-machines --compare [--days 30] [--json]
#
# `resourceConfig` of each project (GET /v10/projects,
# https://vercel.com/docs/rest-api/projects/retrieve-a-list-of-projects): buildMachineType (basic, standard, enhanced,
# turbo, elastic), buildMachineSelection (fixed, elastic) and elasticConcurrencyEnabled (on-demand concurrent builds).
# Marked as costly: enhanced, turbo, elastic and on-demand concurrent builds; all are changed in the project's
# "Build and Deployment" settings at Vercel, which each marked line links to. The app shows the mark in the Costs sheet.
#
# --compare prices each project's finished builds of the last days on the other machine sizes. The durations are
# measured (buildingAt to ready of GET /v6/deployments), the machine is that of the newest build
# (resourceConfig.buildMachine of GET /v13/deployments/{id}), the price is Vercel's list price of $0.0035 per CPU
# minute, billed in whole minutes. How much faster another size would be is not known, so it says how short a build
# would have to be there, in percent of today's time, to cost less.
# Sourced by deploys; uses die, die_usage, json, table, vercel_call, vercel_projects, vercel_slug, vdl_fetch
# (lib/x-ignored-builds.sh).
# x-command: build-machines | the build machine of each Vercel project and on-demand builds, the costly settings marked with their settings page; --compare prices the measured builds on the other sizes (reads only) | deploys build-machines [--compare [--days 30]] [--json]

# bm_from <projects> <team slug or "">: [{project, machine, selection, onDemand, costly:[why], url}], the marked ones
# first. A field Vercel does not send is null. Pure.
bm_from() {
  jq -c --arg s "$2" 'map((.resourceConfig // {}) as $r | ($r.buildMachineType // null) as $m
    | ($r.buildMachineSelection // null) as $sel | ($r.elasticConcurrencyEnabled // false) as $od
    | {project:.name, machine:$m, selection:$sel, onDemand:($od == true),
       costly:[ (if $sel == "elastic" or $m == "elastic" then "elastic machine"
                 elif $m == "enhanced" or $m == "turbo" then "\($m) machine" else empty end),
                (if $od == true then "on-demand concurrent builds" else empty end) ],
       url:(if $s == "" then null else "https://vercel.com/\($s)/\(.name | @uri)/settings/build-and-deployment" end)})
    | sort_by([(.costly | length == 0), .project])' <<<"$1"
}

# bm_compare_from <project> <cores> <seconds, a JSON list>: what these builds cost now and on each other size.
# cheaperUpToPercent: the longest a build may take there, in percent of today's time, to cost less in total; null
# when not even one minute per build would, 400 when four times as long still costs less. Pure.
bm_compare_from() {
  jq -nc --arg p "$1" --argjson cores "$2" --argjson secs "$3" '
    {"2": "basic", "4": "standard", "8": "enhanced", "30": "turbo"} as $names
    | def mins($pct): $secs | map((. * $pct / 6000) | ceil | if . < 1 then 1 else . end) | add;
      def usd($c; $pct): mins($pct) * $c * 35 / 10000;
      usd($cores; 100) as $now
      | def most($c): if usd($c; 1) >= $now then null else
          {lo: 1, hi: 400} | until(.lo >= .hi; (((.lo + .hi + 1) / 2) | floor) as $m
            | if usd($c; $m) < $now then .lo = $m else .hi = $m - 1 end) | .lo end;
      {project: $p, machine: ($names[$cores | tostring] // "\($cores) vCPU"), cores: $cores, builds: ($secs | length),
       billedMinutes: mins(100), usd: $now,
       others: [ (2, 4, 8, 30) | select(. != $cores) | . as $c
                 | {machine: $names[$c | tostring], cores: $c, usdSameDuration: usd($c; 100), cheaperUpToPercent: most($c)} ]}'
}

bm_compare_print() {
  jq -r '
    def d: (. * 100 | round) / 100 | "$\(.)";
    "Build machines on the builds of the last \(.days) days, at list price (CPU minutes, whole minutes)",
    (if (.projects | length) == 0 then "  No finished builds in this time."
     else (.projects[] | "  \(.project)  \(.machine)  \(.builds) build\(if .builds == 1 then "" else "s" end), \(.billedMinutes) billed min, about \(.usd | d)",
       (.others[] | "    \(.machine): \(.usdSameDuration | d) at the same duration; " +
         (if .cheaperUpToPercent == null then "never cheaper"
          elif .cheaperUpToPercent >= 400 then "cheaper even if builds take 4 times as long"
          else "cheaper if builds take at most \(.cheaperUpToPercent) % of the time" end)))
     end),
    (.unknown[] | "  \(.): the machine of its newest build could not be read"),
    (if .complete then empty else "  Only the newest 3000 deployments were read." end)' <<<"$1"
}

# bm_compare <days>: the builds of each project, the machine of the newest one, one request per project.
bm_compare() {
  local days="$1" t full ids project id secs detail cores rows="" unknown="" out
  t="$(mktemp)"
  full="$(vdl_fetch "$(($(date +%s) - days * 86400))" "$t")" || { rm -f "$t"; return 1; }
  ids="$(jq -rs 'map(select((.state // .readyState) == "READY" and .buildingAt and .ready and .ready >= .buildingAt and .name))
    | group_by(.name)[] | [(.[0].name), (max_by(.buildingAt) | .uid // .id // ""),
       (map((.ready - .buildingAt) / 1000) | tojson)] | @tsv' "$t")"
  rm -f "$t"
  while IFS=$'\t' read -r project id secs; do
    [ -n "$project" ] || continue
    case "$id" in ''|*[!A-Za-z0-9_]*) cores="" ;; *)
      detail="$(vercel_call "/v13/deployments/$id" 2>/dev/null)" || detail=""
      cores="$(jq -r '.resourceConfig.buildMachine.cores | select(type == "number" and . > 0)' <<<"$detail" 2>/dev/null)" || cores="" ;;
    esac
    if [ -n "$cores" ]; then rows="$rows$(bm_compare_from "$project" "$cores" "$secs")"$'\n'
    else unknown="$unknown$project"$'\n'; fi
  done <<<"$ids"
  out="$(printf '%s' "$rows" | jq -sc --argjson days "$days" --arg full "$full" --arg u "$unknown" \
    '{days: $days, complete: ($full == "full"), projects: (sort_by([-.usd, .project])), unknown: ($u | split("\n") | map(select(. != "")))}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else bm_compare_print "$out"; fi
}

x_build_machines_main() {
  local all out compare=0 days="" usage="Usage: deploys build-machines [--compare [--days 30]] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --compare) compare=1 ;;
      --days) case "${2:-}" in ''|*[!0-9]*|0*) die_usage "--days takes a number from 1 to 90" ;; esac
        [ "${#2}" -le 2 ] && [ "$2" -le 90 ] || die_usage "--days takes a number from 1 to 90"
        days="$2"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  if [ "$compare" = 1 ]; then bm_compare "${days:-30}"; return; fi
  [ -z "$days" ] || die_usage "--days goes with --compare. $usage"
  all="$(vercel_projects)" || return 1
  out="$(bm_from "$all" "$(vercel_slug)")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if length == 0 then "No Vercel projects."
    else (.[] | "\(.project)  \(.machine // "default")\(if .costly == [] then "" else "  COSTLY: \(.costly | join(", "))" + (if .url then "  \(.url)" else "" end) end)"),
      "\([.[] | select(.costly != [])] | length) of \(length) with a costly setting." end' <<<"$out"
}
