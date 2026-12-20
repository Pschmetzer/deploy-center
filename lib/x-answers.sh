# shellcheck shell=bash
# lib/x-answers.sh — `deploys answers`: the questions sessions ask again and again, and what you answered.
#
#   deploys answers [--days 30] [--min 2] [--json]     questions asked at least --min times, with your answers
#   deploys answers add "<words>" "<answer>"           an answer of your own for questions with all these words
#   deploys answers remove "<words>"
#   deploys answers suggest [--days 30] [--json]       for each open question (deploys questions): the answer to give
#
# Learned from the transcripts: a question and your next message. Questions count as the same when half of their words
# are. Nothing is sent: answer with `deploys questions --answer`. Output masked. Sourced by deploys; uses tx_files,
# tx_mask, TX_DEFS (lib/x-recall.sh), questions_of (lib/x-questions.sh), dsess_snapshot, CONFIG_DIR, die, die_usage, json.
# x-command: answers | questions your sessions ask again, your usual answer, a suggestion for open ones | deploys answers [suggest] [add "<words>" "<answer>"] [--days 30] [--min 2] [--json]

ANSWERS_SAME='def words: ascii_downcase | [scan("[a-zäöüß]{3,}")] | unique;
  def alike($a; $b): ($a - ($a - $b) | length) as $n | $n > 0 and $n / (($a + $b) | unique | length) >= 0.5;'

answers_file() {  # {question, answer, at} per question and the message after it
  jq -Rnc "$TX_DEFS"'
    [inputs | fromjson? | objects | select((.isSidechain | not) and (.type == "user" or .type == "assistant"))] as $l
    | range(0; $l | length) as $i | $l[$i]
    | if .type == "assistant" then
        (.message.content[]? | select(.type == "tool_use" and .name == "AskUserQuestion")) as $u
        | ([$l[$i+1:][] | select(.toolUseResult.answers? != null and (.message.content | arrays | any(.[]; .tool_use_id? == $u.id)))] | first) as $r
        | select($r != null) | $r.toolUseResult.answers | to_entries[] | {question: .key[0:300], answer: (.value | tostring | .[0:300]), at: ($r | epoch // 0)}
      else . as $e | said as $a
        | ([range($i - 1; -1; -1) | $l[.] | select(.type == "assistant") | .message.content[]? | select(.type == "text") | .text] | first // "") as $t
        | ([$t | split("\n\n")[] | select(test("\\S"))] | last // "") as $q
        | select($q | test("\\?")) | select($a | length <= 300) | {question: $q[-300:], answer: $a, at: ($e | epoch // 0)}
      end' "$1"
}

answers_learned() {  # answers_learned <days> <min>: [{question, count, answers: [{answer, count}], suggested}]
  local f list=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    list+="$(answers_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$1")"
  printf '%s' "$list" | jq -sc --argjson min "$2" "$ANSWERS_SAME"'
    reduce (sort_by(-.at)[:600][] | . + {w: (.question | words)}) as $x ([];
      ([to_entries[] | select(alike(.value.w; $x.w)) | .key] | first) as $i
      | if $i == null then . + [{w: $x.w, all: [$x]}] else .[$i].all += [$x] end)
    | map(select(.all | length >= $min)
        | {question: .all[0].question, count: (.all | length),
           answers: ([.all | group_by(.answer | ascii_downcase)[] | {answer: (max_by(.at).answer), count: length, at: (map(.at) | max)}] | sort_by(-.count, -.at) | map(del(.at)) | .[:3])}
        | .suggested = .answers[0].answer)
    | sort_by(-.count)'
}

x_answers_main() {
  local usage='Usage: deploys answers [suggest] [--days 30] [--min 2] [--json] | add "<words>" "<answer>" | remove "<words>"'
  local days=30 min=2 mode=list file="$CONFIG_DIR/answers.json" saved='[]' out snap row q rows="" learned
  [ ! -f "$file" ] || saved="$(cat "$file")"
  case "${1:-}" in
    add|remove)
      { [ "$1" = add ] && [ "$#" = 3 ] && [ -n "$2" ] && [ -n "$3" ]; } || { [ "$1" = remove ] && [ "$#" = 2 ]; } || die_usage "$usage"
      mkdir -p "$CONFIG_DIR"
      jq -c --arg m "$1" --arg w "$2" --arg a "${3:-}" 'map(select(.words != $w)) + (if $m == "add" then [{words: $w, answer: $a}] else [] end)' <<<"$saved" > "$file.tmp"
      mv "$file.tmp" "$file"
      echo "$([ "$1" = add ] && echo Saved || echo Removed): $2"
      return 0 ;;
    suggest) mode=suggest; min=1; shift ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      --min) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; min="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  learned="$(answers_learned "$days" "$min")" || die "Could not read the sessions"
  if [ "$mode" = list ]; then
    out="$(jq -c --argjson s "$saved" '{questions: ., saved: $s}' <<<"$learned" | tx_mask)" || die "Could not build the list"
    if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
    else
      jq -r '(if (.questions | length) == 0 then "No question came back often enough yet." else
          (.questions[] | "\(.count)x  \(.question | gsub("\\s+"; " "))", (.answers[] | "    \(.count)x \(.answer | gsub("\\s+"; " "))")) end),
        (.saved[] | "saved: [\(.words)] \(.answer)")' <<<"$out"
    fi
    return 0
  fi
  snap="$(dsess_snapshot)" || return 1
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    q="$(questions_of "$(jq -r .cli <<<"$row")")"; [ -n "$q" ] || continue
    rows="$rows$(jq -c --argjson q "$q" --argjson s "$saved" --argjson l "$learned" "$ANSWERS_SAME"'
      ($q.text | ascii_downcase) as $t | ($q.text | words) as $w
      | ([$s[] | select(all(.words | ascii_downcase | scan("\\S+"); . as $x | $t | contains($x))) | {answer, from: "saved"}] | first) as $own
      | ([$l[] | select(.question | words | alike(.; $w)) | {answer: .suggested, from: "\(.count)x before"}] | first) as $old
      | ($own // $old) as $a | select($a != null) | {id, title, question: $q.text} + $a' <<<"$row")
"
  done < <(jq -c '.accounts[].sessions[] | select(.state != "running" and .state != "done")
      | {id, title: (.title // "" | .[0:80]), cli: (.cli | last // "")}' <<<"$snap")
  out="$(printf '%s' "$rows" | jq -sc '{suggestions: .}' | tx_mask)" || die "Could not build the list"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.suggestions | length) == 0 then "No suggestion for an open question."
      else .suggestions[] | "\(.title)  \(.id)\n  \(.question | gsub("\\s+"; " ") | .[0:200])\n  answer (\(.from)): \(.answer)\n  send: deploys questions --answer \(.id) \(.answer | @sh) --yes" end' <<<"$out"
  fi
}
