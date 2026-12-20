# shellcheck shell=bash
# lib/x-recall.sh — `deploys recall`: "how did we solve that?", searched in the Claude Code transcripts of this Mac.
#
#   deploys recall <word>... [--days 90] [--top 5] [--json]
#
# A hit is one message (yours or Claude's) that has all the words, upper or lower case. Reads only, output masked.
# Also the shared reading of transcripts (tx_files, tx_mask, TX_DEFS) used by other lib/x-*.sh. Sourced by deploys;
# uses dsess_projects, af_mask, die, die_usage, json.
# x-command: recall | search your Claude Code sessions for how something was solved | deploys recall <word>... [--days 90] [--top 5] [--json]

# shellcheck disable=SC2034  # read by other modules too
TX_DEFS='
  def project: (. // "") | sub("/\\.claude/worktrees/.*$"; "") | split("/") | last // "";
  def said: select(.type == "user" and (.isMeta | not) and (.isSidechain | not)) | .message.content
    | (if type == "string" then . else ([.[]? | select(.type == "text") | .text] | join("\n")) end)
    | select(length > 0 and (test("^\\s*(<|\\[Request interrupted|Caveat:)") | not));
  def wrote: select(.type == "assistant" and (.isSidechain | not) and (.isApiErrorMessage | not))
    | .message.content[]? | select(.type == "text") | .text;
  def epoch: (.timestamp // "") | sub("\\.[0-9]+Z$"; "Z") | (try fromdateiso8601 catch null);
'

# tx_files <days>: the transcripts changed in the last <days> days, without subagent ones.
tx_files() {
  local root; root="$(dsess_projects)"
  [ -d "$root" ] || die "No Claude Code transcripts in $root"
  find "$root" -name '*.jsonl' -not -path '*/subagents/*' -mtime -"$1" 2>/dev/null
}

# tx_mask: JSON on stdin; every string value goes through af_mask on a line of its own.
tx_mask() {
  local j m
  j="$(cat)"
  m="$(jq -r '[.. | strings] | .[] | gsub("-----BEGIN [A-Z ]*PRIVATE KEY[\\s\\S]*"; "[masked private key]") | gsub("[\r\n]"; "\u0001")' <<<"$j" | af_mask)" || return 1
  jq -c --rawfile m <(printf '%s\n' "$m") '($m | split("\n")) as $l
    | reduce paths(strings) as $p ({j: ., i: 0}; .i as $i | .j |= setpath($p; ($l[$i] // "") | gsub("\u0001"; "\n")) | .i += 1) | .j' <<<"$j"
}

recall_file() {  # recall_file <transcript> <words as JSON>
  jq -Rnc --argjson w "$2" --arg s "$(basename "$1" .jsonl)" "$TX_DEFS"'
    [inputs | fromjson? | objects] as $l
    | ([$l[] | said] | first // "") as $title
    | [$l[] | . as $e | (said, wrote) | . as $t | ascii_downcase as $d | select(all($w[]; . as $x | $d | contains($x))) | {t: $t, at: ($e | epoch)}] as $h
    | select($h != [])
    | ($h | last) as $b | ($b.t | ascii_downcase | index($w[0]) // 0) as $i
    | {session: $s, project: ([$l[] | .cwd // empty] | last | project), title: ($title | gsub("\\s+"; " ") | .[0:80]),
       hits: ($h | length), at: ($b.at // 0), snippet: ($b.t[([$i - 150, 0] | max):($i + 250)] | gsub("\\s+"; " "))}' "$1"
}

x_recall_main() {
  local usage="Usage: deploys recall <word>... [--days 90] [--top 5] [--json]" days=90 top=5 words=() w f list="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      --top) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; top="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) words+=("$1") ;;
    esac
    shift
  done
  [ "${#words[@]}" -gt 0 ] || die_usage "$usage"
  w="$(printf '%s\n' "${words[@]}" | jq -Rsc 'split("\n") | map(select(. != "") | ascii_downcase)')"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -q -i -F -- "${words[0]}" "$f" || continue
    list+="$(recall_file "$f" "$w" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  out="$(printf '%s' "$list" | jq -sc --argjson top "$top" '{sessions: (sort_by(-.hits, -.at)[:$top] | map(.at |= (if . > 0 then strftime("%Y-%m-%d") else null end)))}' | tx_mask)" || die "Could not search"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.sessions | length) == 0 then "No session says that."
      else .sessions[] | "\(.at // "?")  \(.project)  \(.title)  (\(.hits) hit(s), \(.session))\n    \(.snippet)" end' <<<"$out"
  fi
}
