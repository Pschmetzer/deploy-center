# shellcheck shell=bash
# lib/x-branch-cost.sh — `deploys branch-cost`: Vercel build minutes per branch, production and previews apart. Reads only.
#
#   deploys branch-cost [--days 30] [--project <p>] [--top 20] [--json]
#
# Vercel's bill does not split a project's build cost by branch or preview, so this is an estimate from the deployment
# list (GET /v6/deployments, https://vercel.com/docs/rest-api/deployments/list-deployments): each deployment's time from
# buildingAt to ready, grouped by project, branch (meta.githubCommitRef and its GitLab and Bitbucket names) and target.
# Priced only with a price of a build minute (`deploys price set vercel`). At most 50 pages of 100 are read; with more,
# or a page that cannot be read, the answer says so and exits 2. Sourced by deploys; uses die_usage, json, safe_arg,
# vercel_project_ok, vercel_call, sv_rates_by_host and load_savings (lib/savings.sh), DEPLOYS_NOW (tests).
# x-command: branch-cost | Vercel build minutes and estimated cost per branch, production and previews apart (reads only) | deploys branch-cost [--days 30] [--project <p>] [--top 20] [--json]

# bc_from <rate or null> <days> <top> <complete: true|false>: stdin is a JSON array of deployments. Pure.
bc_from() {
  jq -c --argjson rate "$1" --argjson days "$2" --argjson top "$3" --argjson complete "$4" '
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
    def r2: . * 100 | round / 100;
    def usd: if $rate == null then null else . * $rate | r2 end;
    [ unique_by(.uid // .id // .)[]
      | (.meta // {}) as $m
      | {project: (.name // "?" | clean), target: (if .target == "production" then "production" else "preview" end),
         branch: (($m.githubCommitRef // $m.gitlabCommitRef // $m.bitbucketCommitRef // null) | if . == null or . == "" then null else clean end),
         min: (if (.ready | type) == "number" and (.buildingAt | type) == "number" and .ready >= .buildingAt
               then (.ready - .buildingAt) / 60000 else null end)} ] as $all
    | def sum: map(.min // 0) | add // 0;
      [ $all | group_by([.project, .branch, .target])[]
        | {project: .[0].project, branch: .[0].branch, target: .[0].target, builds: length,
           untimed: (map(select(.min == null)) | length), min: sum} ]
      | sort_by([-.min, .project, (.branch // ""), .target]) as $rows
    | {days: $days, estimate: true, complete: $complete, usdPerMinute: $rate, builds: ($all | length),
       untimed: ($all | map(select(.min == null)) | length),
       production: ($all | map(select(.target == "production")) | sum | {minutes: r2, usd: usd}),
       preview: ($all | map(select(.target == "preview")) | sum | {minutes: r2, usd: usd}),
       rows: ($rows | length),
       list: [ (if $top > 0 then $rows[0:$top] else $rows end)[] | .min as $n | del(.min) + {minutes: ($n | r2), usd: ($n | usd)} ]}'
}

x_branch_cost_main() {
  local usage="Usage: deploys branch-cost [--days 30] [--project <p>] [--top 20] [--json]" days=30 p="" top=20 rate=null now since next="" prev="" pages=0 page all complete=true out q
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--days takes a number of days (1 to 999)"; shift ;;
      --project|-p) p="${2:-}"; [ -n "$p" ] || die_usage "--project takes a project name"; shift ;;
      --top) top="${2:-}"; [[ "$top" =~ ^(0|[1-9][0-9]{0,4})$ ]] || die_usage "--top takes a number (0: all)"; shift ;;
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  q=""; if [ -n "$p" ]; then p="${p#vercel:}"; safe_arg "$p"; vercel_project_ok "$p"; q="&projectId=$p"; fi
  declare -F sv_rates_by_host >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null
  ! declare -F sv_rates_by_host >/dev/null || rate="$(sv_rates_by_host | jq '.vercel // null')"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  since=$(( (now - days * 86400) * 1000 ))
  all="$(mktemp)"; trap_fn exit_rm "$all"
  while :; do
    if ! page="$(vercel_call "/v6/deployments?limit=100&since=$since${next:+&until=$next}$q")" \
       || ! jq -e '.deployments | type == "array"' >/dev/null 2>&1 <<<"$page"; then
      [ "$pages" -gt 0 ] || die "Could not read the Vercel deployments"
      complete=false; break
    fi
    jq -c '.deployments[]' <<<"$page" >> "$all"
    pages=$((pages + 1)); prev="$next"
    next="$(jq -r '.pagination.next // empty | numbers' <<<"$page")"
    [ -n "$next" ] || break
    # A cursor that does not move, or too many pages: what was read is not all of it.
    if [ "$next" = "$prev" ] || [ "$pages" -ge 50 ]; then complete=false; break; fi
  done
  out="$(jq -cs . "$all" | bc_from "$rate" "$days" "$top" "$complete")" || die "The deployment list could not be read"
  rm -f "$all"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '
      def money: if . == null then "" else " · $\(.)" end;
      if .builds == 0 then "No Vercel deployment in the last \(.days) day(s)."
      else "Build minutes per branch, last \(.days) day(s) (an estimate from the deployment list, not the bill):",
        (.list[] | "  \(.project)  \(.branch // "(no branch)")  \(.target)  \(.minutes) min\(.usd | money)  \(.builds) build(s)"),
        (if .rows > (.list | length) then "  … and \(.rows - (.list | length)) more (--top 0: all)" else empty end),
        "  production \(.production.minutes) min\(.production.usd | money) · previews \(.preview.minutes) min\(.preview.usd | money)",
        (if .untimed > 0 then "\(.untimed) deployment(s) have no build time and add no minutes." else empty end),
        (if .usdPerMinute == null then "No price of a build minute is set: deploys price set vercel <usd>." else empty end)
      end,
      (if .complete then empty else "Not all deployments could be read: the figures are too low." end)' <<<"$out"
  fi
  [ "$complete" = true ] || return 2
}
