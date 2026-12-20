# shellcheck shell=bash
# lib/x-prompt-stats.sh — `deploys prompt-stats`: your task prompts and which way of writing them worked.
#
#   deploys prompt-stats [--days 30] [--top 5] [--save] [--json]
#
# The first task of each session; it "worked" when the session ended with a commit or pull request and you wrote at
# most one more message. Rates for prompts with and without: a file or command named, a "done when" line, a list, 300
# characters. --save keeps them (masked) in prompt-archive.jsonl, so they outlive the transcripts; saved ones are
# counted too. Sourced by deploys; uses tx_files, tx_mask, TX_DEFS (lib/x-recall.sh), CONFIG_DIR, die, die_usage, json.
# x-command: prompt-stats | your task prompts: which way of writing them ends in a commit | deploys prompt-stats [--days 30] [--top 5] [--save] [--json]

prompt_stats_file() {
  jq -Rnc --arg s "$(basename "$1" .jsonl)" "$TX_DEFS"'
    [inputs | fromjson? | objects] as $l
    | [$l[] | said] as $said | select($said != [])
    | {session: $s, prompt: ($said[0] | .[0:1000]), length: ($said[0] | length), followUps: (($said | length) - 1),
       delivered: (([$l[] | select(.type == "pr-link")] != []) or ([$l[] | .message.content? | arrays | .[]
         | select(.type == "tool_use" and .name == "Bash" and (.input.command // "" | test("git\\s+([^;&|]*\\s)?commit\\b")))] != []))}' "$1"
}

x_prompt_stats_main() {
  local usage="Usage: deploys prompt-stats [--days 30] [--top 5] [--save] [--json]" days=30 top=5 save=0 f list="" new old='' out archive="$CONFIG_DIR/prompt-archive.jsonl"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;; --save) save=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      --top) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; top="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    list+="$(prompt_stats_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  new="$(printf '%s' "$list" | jq -sc '{p: .}' | tx_mask)" || die "Could not read the prompts"
  [ ! -f "$archive" ] || old="$(cat "$archive")"
  # one line per session, the newest reading wins
  new="$( { printf '%s\n' "$old"; jq -c '.p[]' <<<"$new"; } | jq -sc 'group_by(.session) | map(last)')"
  if [ "$save" = 1 ]; then
    mkdir -p "$CONFIG_DIR"
    ( umask 077; jq -c '.[]' <<<"$new" > "$archive.tmp" ) && mv "$archive.tmp" "$archive"
  fi
  out="$(jq -c --argjson top "$top" '
    def worked: .delivered and .followUps <= 1;
    def rate: {prompts: length, worked: (if length == 0 then null else (map(select(worked)) | length) * 100 / length | floor end)};
    . as $a
    | {total: ($a | rate),
       traits: [["names a file or command", "`|\\b[\\w-]+\\.[a-z]{1,5}\\b|/[\\w-]+/"],
                ["says when it is done", "done when|fertig wenn|definition of done|acceptance|test"],
                ["is a list", "(^|\\n)\\s*([-*]|[0-9]+\\.)\\s"]]
         | map(. as $t | {trait: $t[0], with: ([$a[] | select(.prompt | test($t[1]; "i"))] | rate), without: ([$a[] | select(.prompt | test($t[1]; "i") | not)] | rate)}),
       best: ([$a[] | select(worked) | select(.length > 40)] | sort_by(.followUps, .length)[:$top] | map(.prompt | gsub("\\s+"; " ") | .[0:160])),
       worst: ([$a[] | select(worked | not)] | sort_by(-.followUps)[:$top] | map({followUps, prompt: (.prompt | gsub("\\s+"; " ") | .[0:160])}))}
    | .traits += [{trait: "is over 300 characters", with: ([$a[] | select(.length > 300)] | rate), without: ([$a[] | select(.length <= 300)] | rate)}]' <<<"$new")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if .total.prompts == 0 then "No prompts yet." else
      "\(.total.prompts) task(s), \(.total.worked)% worked (a commit or pull request, at most one more message).",
      (.traits[] | "  \(.trait): \(.with.worked // "-")% of \(.with.prompts), without: \(.without.worked // "-")% of \(.without.prompts)"),
      (if .best != [] then "Worked at once:", (.best[] | "  \(.)") else empty end),
      (if .worst != [] then "Did not:", (.worst[] | "  (+\(.followUps)) \(.prompt)") else empty end) end' <<<"$out"
  fi
}
