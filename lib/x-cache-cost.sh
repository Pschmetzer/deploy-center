# shellcheck shell=bash
# lib/x-cache-cost.sh — `deploys cache-cost`: what did coming back to long sessions cost, after the prompt cache had gone cold?
#
#   deploys cache-cost [--days 7] [--minutes 60] [--top 10] [--json]
#
# Reads the Claude Code transcripts on this Mac: an answer that comes --minutes or more after the one before it and
# writes more to the cache than it reads from it is a cold start; its cache-write tokens are counted. Numbers only,
# no message text. Tokens, not money. Exit 0. Sourced by deploys; uses dsess_projects, die, die_usage, json.
# x-command: cache-cost | tokens spent re-reading long sessions after the prompt cache went cold | deploys cache-cost [--days 7] [--minutes 60] [--top 10] [--json]

# cache_cost_file <transcript> <min gap seconds> <since epoch>
cache_cost_file() {
  jq -Rnc --argjson gap "$2" --argjson since "$3" --arg f "$(basename "$1" .jsonl)" '
    [inputs | fromjson? | select(.type == "assistant" and (.isSidechain | not) and .message.usage != null and .timestamp != null)
      | {at: (.timestamp | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601), id: (.message.id // .uuid), u: .message.usage, dir: .cwd}]
    # one answer is written as several lines with the same usage
    | reduce .[] as $m ([]; if length > 0 and .[-1].id == $m.id then . else . + [$m] end)
    | . as $a
    | [range(1; length) | $a[.] as $m | select($m.at >= $since and $m.at - $a[. - 1].at >= $gap)
        | ($m.u.cache_creation_input_tokens // 0) as $w | select($w > ($m.u.cache_read_input_tokens // 0)) | $w] as $cold
    | select($cold != []) | {session: $f, folder: (($a[-1].dir // "") | split("/") | last // ""), coldStarts: ($cold | length), tokens: ($cold | add)}' "$1"
}

x_cache_cost_main() {
  local usage="Usage: deploys cache-cost [--days 7] [--minutes 60] [--top 10] [--json]" days=7 min=60 top=10 root since f list="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      --minutes) [[ "${2:-}" =~ ^[1-9][0-9]{0,4}$ ]] || die_usage "$usage"; min="$2"; shift ;;
      --top) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; top="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  root="$(dsess_projects)"
  [ -d "$root" ] || die "No Claude Code transcripts in $root"
  since=$(( $(date +%s) - days * 86400 ))
  while IFS= read -r f; do
    list+="$(cache_cost_file "$f" $((min * 60)) "$since" 2>/dev/null)"$'\n' || true
  done < <(find "$root" -name '*.jsonl' -not -path '*/subagents/*' -mtime -"$((days + 1))" 2>/dev/null)
  out="$(printf '%s' "$list" | jq -sc --argjson d "$days" --argjson top "$top" \
    '{days: $d, coldStarts: ([.[].coldStarts] | add // 0), tokens: ([.[].tokens] | add // 0), sessions: (sort_by(-.tokens)[:$top])}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '"Last \(.days) days: \(.coldStarts) cold start(s), \(.tokens) tokens written to the cache again.",
      (.sessions[] | "  \(.tokens)  \(.coldStarts)x  \(.folder)  \(.session[0:8])"),
      (if .coldStarts > 0 then "Cheaper: finish a task in one go, or start a fresh session instead of reviving a long one." else empty end)' <<<"$out"
  fi
}
