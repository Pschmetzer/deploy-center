# shellcheck shell=bash
# lib/x-limits.sh — `deploys limits [--json]`: the API rate limits of GitHub and every platform that is on, in one table.
#
# GitHub answers its rate_limit without a call from the budget; a platform is asked what its doctor asks (the headers of
# one small read). A platform that sends no rate limit headers (the vercel CLI shows none) says so. Reads only.
# Sourced by deploys; uses die_usage, json, table, enabled_providers, meta_str.
# x-command: limits | the API rate limits of GitHub and every platform, in one table | deploys limits [--json]

# limits_github: one row per GitHub budget, as compact JSON lines.
limits_github() {
  local raw out
  raw="$(gh api rate_limit 2>/dev/null)" &&
    out="$(printf '%s' "$raw" | jq -ce '.resources | [to_entries[] | select(.key == "core" or .key == "search" or .key == "graphql")
      | {service: ("github " + .key), remaining: .value.remaining, limit: .value.limit, resetAt: .value.reset, note: null}]' 2>/dev/null)" ||
    out='[{"service":"github","remaining":null,"limit":null,"resetAt":null,"note":"could not be asked (gh auth login?)"}]'
  printf '%s\n' "$out"
}

# limits_platform <provider>: its row, from the rateLimit of its doctor.
limits_platform() {
  local p="$1" o label
  label="$(meta_str "$p" label)"; [ -n "$label" ] || label="$p"
  o="$("${p}_doctor" 2>/dev/null | tr -d '\n')" || o=""
  printf '%s' "$o" | jq -e 'type == "object"' >/dev/null 2>&1 || o='{"error":"could not be asked"}'
  printf '%s' "$o" | jq -c --arg s "$label" '(.rateLimit // .renderRateLimit) as $r
    | [{service: $s, remaining: ($r.remaining // null), limit: ($r.limit // null), resetAt: ($r.resetAt // null),
        note: (if $r then null else (.error // .renderKeyError // .vercelError // "not reported") end)}]'
}

x_limits_main() {
  local usage="Usage: deploys limits [--json]" d p pids=() rows
  while [ "$#" -gt 0 ]; do
    case "$1" in --json) json=1 ;; *) die_usage "$usage" ;; esac
    shift
  done
  d="$(mktemp -d)"
  limits_github > "$d/0" & pids+=("$!")
  # All at once: the wait is the slowest host, not their sum.
  local n=0
  for p in $(enabled_providers); do n=$((n + 1)); limits_platform "$p" > "$d/$n" & pids+=("$!"); done
  wait ${pids[@]+"${pids[@]}"} || true
  rows="$(for p in $(seq 0 "$n"); do cat "$d/$p" 2>/dev/null || true; done | jq -sc 'add // []')"
  rm -rf "$d"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$rows"; return 0; fi
  printf '%s' "$rows" | jq -r --argjson now "${DEPLOYS_NOW:-$(date +%s)}" '.[]
      | [.service, (.remaining // "-" | tostring), (.limit // "-" | tostring),
         (if .resetAt then "in \([(.resetAt - $now) / 60 | ceil, 0] | max) min" else "-" end), (.note // "-" | gsub("[\t\n]"; " ") | .[0:100])] | @tsv' |
    (printf 'SERVICE\tLEFT\tLIMIT\tRESETS\tNOTE\n'; cat) | table
}
