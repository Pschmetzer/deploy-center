# shellcheck shell=bash
# lib/x-runtime-jump.sh — `deploys runtime-jump`: did a production deploy make the running app much more expensive?
# Reads only.
#
#   deploys runtime-jump [--days 14] [--factor 1.5] [--json]
#
# Vercel bills usage per project and day (GET /v1/billing/charges, FOCUS rows). For each production deploy, the last
# whole billing day before it is compared with the first whole billing day after it (the day of the deploy mixes both
# and is left out): function invocations, Fast Data Transfer and the runtime dollars (the Compute and Networking
# rows without Blob). A jump is `factor` times as much or more, and at least 1000 invocations, 1 GB or $0.50 more.
# It is a hint, not a proof: traffic moves for other reasons too.
# Sourced by deploys; uses die, die_usage, json, table, days_ago, utc_today, vercel_team, cost_charges (lib/costdays.sh),
# vdl_fetch (lib/x-ignored-builds.sh).
# x-command: runtime-jump | production deploys after which a project's billed invocations, bandwidth or runtime dollars jumped, one day before against one day after (reads only) | deploys runtime-jump [--days 14] [--factor 1.5] [--json]

# rj_from <days> <factor> <full|cut> <deployments file>: stdin is the billing rows, one per line. Pure.
rj_from() {
  jq -sc --argjson days "$1" --argjson factor "$2" --arg full "$3" --slurpfile dl "$4" '
    def t: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
    def runtime: (.ServiceCategory == "Compute" or .ServiceCategory == "Networking") and ((.ServiceName // "") | startswith("Blob") | not);
    def sum(f): map(f // 0) | add // 0;
    ([ .[] | select(.ChargePeriodStart and .ChargePeriodEnd) | {s: (.ChargePeriodStart | t), e: (.ChargePeriodEnd | t)} ] | unique) as $periods
    | (reduce ([ .[] | select((.Tags.ProjectId // null) != null and .ChargePeriodStart) ]
        | group_by([.Tags.ProjectId, .ChargePeriodStart])[]) as $g ({};
          .["\($g[0].Tags.ProjectId)/\($g[0].ChargePeriodStart | t)"] =
            {invocations: ($g | map(select(.ServiceName == "Function Invocations")) | sum(.ConsumedQuantity)),
             transferGb: ($g | map(select(.ServiceName == "Fast Data Transfer")) | sum(.ConsumedQuantity)),
             usd: ($g | map(select(runtime)) | sum(.BilledCost))})) as $use
    | [ $dl[] | select((.state // .readyState) == "READY" and .target == "production" and .projectId)
        | {id: .projectId, name: (.name // "?"), at: ((.ready // .created) / 1000),
           sha: ((.meta | (.githubCommitSha // .gitlabCommitSha // .bitbucketCommitSha)) // "" | .[0:7])} ] as $deps
    | [ $deps[] | . as $d
        | ([ $periods[] | select(.e <= $d.at) ] | last) as $b
        | ([ $periods[] | select(.s >= $d.at) ] | first) as $a
        | select($b != null) | . + {b: $b, a: $a} ] as $placed
    | [ $placed | map(select(.a != null)) | group_by([.id, .b.s, .a.s])[]
        | (max_by(.at)) as $d | length as $n | $use["\($d.id)/\($d.b.s)"] as $before
        | select($before != null)
        | ($use["\($d.id)/\($d.a.s)"] // {invocations: 0, transferGb: 0, usd: 0}) as $after
        | {project: $d.name, deployedAt: ($d.at | floor | todate), sha: $d.sha, deploys: $n,
           otherDeploys: ([ $deps[] | select(.id == $d.id and .at >= $d.b.s and .at < $d.a.e) ] | length - $n),
           dayBefore: ($d.b.s | strftime("%Y-%m-%d")), dayAfter: ($d.a.s | strftime("%Y-%m-%d")), before: $before, after: $after,
           jumps: [ (["invocations", 1000], ["transferGb", 1], ["usd", 0.5]) as [$k, $min]
                    | select($after[$k] - $before[$k] >= $min and $after[$k] >= $before[$k] * $factor) | $k ]} ] as $checked
    | {days: $days, factor: $factor, complete: ($full == "full"), checked: ($checked | length),
       waiting: ($placed | map(select(.a == null)) | group_by([.id, .b.s]) | length),
       jumps: ($checked | map(select(.jumps != [])) | sort_by(.deployedAt) | reverse)}'
}

rj_print() {
  jq -r '
    def n: if . >= 100 then round else (. * 100 | round) / 100 end;
    def part($k; $b; $a): {invocations: "invocations", transferGb: "GB transfer", usd: "USD runtime"}[$k] as $l | "\($l) \($b | n) → \($a | n)";
    "Runtime usage jumps after a production deploy, last \(.days) days (\(.factor)× or more)",
    (.jumps[] | . as $j | "  \(.project)  \(.deployedAt[0:16] | sub("T"; " ")) UTC  \(.sha)  \([ .jumps[] as $k | part($k; $j.before[$k]; $j.after[$k]) ] | join(", "))\(if .deploys > 1 then "  (\(.deploys) deploys that day)" else "" end)\(if .otherDeploys > 0 then "  (other deploys on the compared days)" else "" end)"),
    "  \(.jumps | length) of \(.checked) compared deploy days jumped\(if .waiting > 0 then "; \(.waiting) too new for the billing data" else "" end).",
    (if .complete then empty else "  Only the newest 3000 deployments were read." end)'
}

x_runtime_jump_main() {
  local days=14 factor=1.5 usage="Usage: deploys runtime-jump [--days 14] [--factor 1.5] [--json]" team full out t raw
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0*) die_usage "--days takes a number from 3 to 60" ;; esac
        [ "${#2}" -le 2 ] && [ "$2" -ge 3 ] && [ "$2" -le 60 ] || die_usage "--days takes a number from 3 to 60"
        days="$2"; shift ;;
      --factor) [[ "${2:-}" =~ ^[0-9]{1,3}(\.[0-9]{1,2})?$ ]] && jq -en --arg f "$2" '($f | tonumber) > 1' >/dev/null \
          || die_usage "--factor takes a number above 1, such as 1.5 or 2"
        factor="$(jq -n --arg f "$2" '$f | tonumber')"; shift ;;
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  team="$(vercel_team)" || return 1
  t="$(mktemp -d)"
  full="$(vdl_fetch "$(($(date +%s) - days * 86400))" "$t/deployments")" || { rm -rf "$t"; return 1; }
  # Two days more: the first deploys need a whole billing day before them.
  if ! raw="$(cost_charges "$(days_ago "$((days + 2))")" "$(utc_today)" "$team")" || [ -z "$raw" ]; then
    rm -rf "$t"; die "Could not read the Vercel billing data (the plan or the token may not allow it)"
  fi
  out="$(rj_from "$days" "$factor" "$full" "$t/deployments" <<<"$raw")"; rm -rf "$t"
  [ -n "$out" ] || die "Could not read the Vercel billing data"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else rj_print <<<"$out"; fi
}
