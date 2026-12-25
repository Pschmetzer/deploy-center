# shellcheck shell=bash
# lib/x-rate-check.sh — `deploys rate-check`: how much of the GitHub call budget is left, and what is safe to pause?
#
#   deploys rate-check [--all] [--min-percent 10] [--json]
#
# Reads GitHub's rate_limit answer (it costs no call) and lists each budget with what is left and when it resets. When
# one is below the limit it names the jobs on this Mac that call GitHub and are safe to wait (the schedule, the PR
# merger, the digest): GitHub does not say who used the calls, so this is a list of suspects, not a measurement. It
# pauses nothing. Exit 1 when a budget is below the limit, 2 when GitHub could not be asked. Sourced by deploys; uses
# die, die_usage, json. --all also asks each host that is on (the key check of `doctor`, one read) what it says about its own
# limit: Netlify, Cloudflare, DigitalOcean and Coolify name one, the others do not.
# x-command: rate-check | how many GitHub calls are left and which jobs can wait (exit 1: low) | deploys rate-check [--all] [--min-percent 10] [--json]

# rate_from <rate_limit JSON> <min percent> <now epoch>
rate_from() {
  jq -c --argjson min "$2" --argjson now "$3" '
    [(.resources // {}) | to_entries[] | select((.value.limit // 0) > 0)
      | {name: .key, limit: .value.limit, remaining: .value.remaining, percent: ((.value.remaining * 100 / .value.limit) | floor),
         resetsInMin: ([((.value.reset // $now) - $now) / 60 | ceil, 0] | max)}
      | . + {low: (.percent < $min)}] as $b
    | {budgets: $b, low: [$b[] | select(.low) | .name],
       pauseCandidates: (if ($b | any(.low)) then ["prs (the PR merger)", "schedule (the daily deploy check)", "digest", "status --watch"] else [] end)}' <<<"$1"
}

# rate_hosts: [{name, remaining, resetsInMin}] of the hosts that are on; remaining is null where the host names no limit.
rate_hosts() {
  local p now; now="$(date +%s)"
  for p in $(enabled_providers); do
    ( "${p}_doctor" ) </dev/null 2>/dev/null | jq -c --arg p "$p" --argjson now "$now" '(.rateLimit // {}) as $r
      | {name:$p, remaining:($r.remaining // null), resetsInMin:(if ($r.resetAt // null) == null then null else ([($r.resetAt - $now) / 60 | ceil, 0] | max) end)}' 2>/dev/null \
      || jq -nc --arg p "$p" '{name:$p, remaining:null, resetsInMin:null}'
  done | jq -sc .
}

x_rate_check_main() {
  local usage="Usage: deploys rate-check [--all] [--min-percent 10] [--json]" min=10 raw out all=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --all) all=1 ;;
      --min-percent) [[ "${2:-}" =~ ^[0-9]{1,2}$ ]] || die_usage "$usage"; min="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  raw="$(gh api rate_limit 2>/dev/null)" || { echo "Error: GitHub could not be asked (is gh logged in?)" >&2; return 2; }
  out="$(rate_from "$raw" "$min" "$(date +%s)")" || die "The answer of GitHub could not be read."
  [ -z "$all" ] || out="$(jq -c --argjson h "$(rate_hosts)" '. + {hosts:$h}' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '.hosts // [] | .[] | "\(.name): \(if .remaining == null then "names no limit" else "\(.remaining) left\(if .resetsInMin == null then "" else ", resets in \(.resetsInMin) min" end)" end)"' <<<"$out"
    jq -r '(.budgets[] | "\(.name): \(.remaining) of \(.limit) left (\(.percent) %), resets in \(.resetsInMin) min\(if .low then "  LOW" else "" end)"),
      (if .low == [] then "Enough left everywhere." else "Below the limit: \(.low | join(", ")). GitHub does not say who used the calls. Jobs that can wait:", (.pauseCandidates[] | "  \(.)") end)' <<<"$out"
  fi
  [ "$(jq '.low | length' <<<"$out")" = 0 ] || return 1
}
