# shellcheck shell=bash
# lib/x-route-check.sh — `deploys route-check <domain|project>`: the status codes of the main routes, before and after a deploy.
#
#   deploys route-check <domain|project> --save [--path /p]...     before the deploy
#   deploys route-check <domain|project> [--json]                  after it: only what differs
#
# GET requests only, redirects are not followed. Without --path: the paths saved before, else /, /robots.txt and
# /sitemap.xml. Kept in route-check.json. Exit 1 on a difference. Sourced by deploys; uses die, die_usage,
# atomic_write, json, CONFIG_DIR.
# x-command: route-check | the status codes of the main routes before and after a deploy, only what changed (exit 1) | deploys route-check <domain|project> [--save] [--path /p]... [--json]

x_route_check_main() {
  local usage="Usage: deploys route-check <domain|project> [--save] [--path /p]... [--json]" d="" save=0 paths=() p code rows="" f all now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --save) save=1 ;;
      --path) [[ "${2:-}" =~ ^/[A-Za-z0-9._~%/?=\&-]*$ ]] || die_usage "--path takes a path like /pricing. $usage"; paths+=("$2"); shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$d" ] || die_usage "$usage"; d="$1" ;;
    esac
    shift
  done
  [ -z "$d" ] || d="$(probe_domain "$d")" || return 1
  d="${d#https://}"; d="${d%/}"
  [[ "$d" =~ ^[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || die_usage "$usage"
  f="$CONFIG_DIR/route-check.json"
  # A missing or empty file is no baselines yet; one that cannot be read or is no JSON object stays untouched.
  if [ -s "$f" ]; then
    all="$(jq -ce 'select(type == "object")' "$f" 2>/dev/null)" && [ -n "$all" ] || die "Cannot read $f (unreadable or not valid JSON): fix or remove it first; nothing was changed."
  else all="{}"; fi
  [ "$save" = 1 ] || jq -e --arg d "$d" 'has($d)' <<<"$all" >/dev/null || die "Nothing saved for $d. Before the deploy: deploys route-check $d --save"
  if [ "${#paths[@]}" = 0 ]; then
    while IFS= read -r p; do paths+=("$p"); done < <(jq -r --arg d "$d" '.[$d].routes // {"/":0,"/robots.txt":0,"/sitemap.xml":0} | keys_unsorted[]' <<<"$all")
  fi
  for p in "${paths[@]}"; do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 --proto '=https' "https://$d$p" 2>/dev/null)" || true
    [[ "$code" =~ ^[0-9]{3}$ ]] || code=000
    rows+="$p"$'\t'"$((10#$code))"$'\n'
  done
  [ -n "$(cut -f2 <<<"$rows" | grep -v -e '^0$' -e '^$' || true)" ] || { echo "Error: $d did not answer" >&2; return 2; }
  now="$(printf '%s' "$rows" | jq -Rnc '[inputs | split("\t") | {(.[0]): (.[1] | tonumber)}] | add')"
  out="$(jq -nc --arg d "$d" --argjson n "$now" --argjson a "$all" --argjson s "$save" '
    {domain: $d, saved: ($s == 1), checked: ($n | length), since: (if $s == 1 then null else $a[$d].at end),
     changes: (if $s == 1 then [] else [$n | to_entries[] | ($a[$d].routes[.key]) as $b | select($b != .value) | {path: .key, before: $b, after: .value}] end)}')"
  if [ "$save" = 1 ]; then
    mkdir -p "$CONFIG_DIR"
    jq -nc --arg d "$d" --argjson n "$now" --argjson a "$all" '$a + {($d): {at: (now | todate), routes: $n}}' | atomic_write "$f"
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if .saved then "Saved \(.checked) route(s) of \(.domain). After the deploy: deploys route-check \(.domain)"
      elif .changes == [] then "All \(.checked) route(s) of \(.domain) answer as on \(.since)."
      else (.changes[] | "\(.path): \(.before // "not saved") -> \(.after)") end' <<<"$out"
  fi
  [ "$(jq '.changes | length' <<<"$out")" = 0 ] || return 1
}
