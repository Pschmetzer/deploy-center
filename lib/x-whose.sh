# shellcheck shell=bash
# lib/x-whose.sh — `deploys whose <url>`: which project is behind an address, what is live and where to look next.
#
#   deploys whose <url or host> [--json]
#
# Matches the domains of the platforms and of your cards (`deploys card`). Reads only.
# Sourced by deploys; uses all_json, CONFIG_DIR, die, die_usage, json.
# x-command: whose | which project, live commit and repo are behind a URL | deploys whose <url> [--json]

x_whose_main() {
  local usage='Usage: deploys whose <url> [--json]' u="" host all cards="{}" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$u" ] || die_usage "$usage"; u="$1" ;;
    esac
    shift
  done
  [ -n "$u" ] || die_usage "$usage"
  host="$(printf '%s' "$u" | sed -e 's|^[A-Za-z]*://||' -e 's|[/?#].*$||' -e 's|^.*@||' -e 's|:[0-9]*$||' | tr '[:upper:]' '[:lower:]')"
  all="$(all_json)" || true
  [ ! -s "$CONFIG_DIR/cards.json" ] || cards="$(jq -c . "$CONFIG_DIR/cards.json" 2>/dev/null)" || cards="{}"
  out="$(jq -c --arg h "$host" --argjson c "$cards" '
    def host: ascii_downcase | sub("^[a-z]+://"; "") | sub("[/:?#].*$"; "") | sub("^www\\."; "");
    ($h | host) as $w
    | {host: $h, matches: [.[] | . as $r | select([.domain, .url, $c[.name].domain] | map(select(. != null and . != "") | host) | index($w))
        | {platform, project: .name, repo: (.repo // null), live: (.lastSha // null)}]}' <<<"$all")" || die "The projects could not be read."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if .matches == [] then "No project found for \(.host)." else .matches[]
      | "\(.project) on \(.platform)", "  repo: \(.repo // "unknown")", "  live: \(.live // "unknown")",
        "  next: deploys logs \(.project)  |  deploys open \(.project) --dashboard" end' <<<"$out"
  fi
  [ "$(jq '.matches | length' <<<"$out")" != 0 ] || return 1
  return 0
}
