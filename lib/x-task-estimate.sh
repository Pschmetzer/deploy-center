# shellcheck shell=bash
# lib/x-task-estimate.sh — `deploys task-estimate`: how long and how many tokens, from similar tasks before.
#
#   deploys task-estimate "<task>" [--days 30] [--json]
#
# Compares the words of the task with the first task of each session; the median of the 5 nearest. Minutes are active
# ones (a pause counts 5 at most). A rough guess, not a promise. Reads only, output masked. Sourced by deploys; uses
# tx_files, tx_mask, TX_DEFS (lib/x-recall.sh), die, die_usage, json.
# x-command: task-estimate | guess minutes and tokens of a task from similar sessions before | deploys task-estimate "<task>" [--days 30] [--json]

task_estimate_file() {  # task_estimate_file <transcript> <task>
  jq -Rnc --arg s "$(basename "$1" .jsonl)" --arg task "$2" "$TX_DEFS"'
    def words: ascii_downcase | [scan("[a-zäöüß]{4,}")] | unique;
    [inputs | fromjson? | objects] as $l
    | ([$l[] | said] | first) as $first | select($first != null)
    | ($task | words) as $a | ($first | words) as $b
    | ($a - ($a - $b) | length) as $both
    | (if $both == 0 then 0 else $both / (($a + $b) | unique | length) end) as $score | select($score >= 0.1)
    | [$l[] | epoch // empty] as $t
    | {session: $s, score: $score, task: ($first | gsub("\\s+"; " ") | .[0:100]),
       minutes: (([range(1; $t | length) | [$t[.] - $t[. - 1], 300] | min] | add // 0) / 60 | ceil),
       tokens: ([$l[] | select(.type == "assistant" and .message.usage != null)] | unique_by(.message.id // .uuid)
         | map(.message.usage | (.input_tokens // 0) + (.output_tokens // 0) + (.cache_creation_input_tokens // 0)) | add // 0)}' "$1"
}

x_task_estimate_main() {
  local usage='Usage: deploys task-estimate "<task>" [--days 30] [--json]' days=30 task="" f list="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$task" ] || die_usage "$usage"; task="$1" ;;
    esac
    shift
  done
  [ -n "$task" ] || die_usage "$usage"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    list+="$(task_estimate_file "$f" "$task" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  out="$(printf '%s' "$list" | jq -sc 'def median: sort | if length == 0 then null else .[(length - 1) / 2 | floor] end;
    sort_by(-.score)[:5] | {minutes: (map(.minutes) | median), tokens: (map(.tokens) | median), similar: map(.score |= (. * 100 | floor))}' | tx_mask)" || die "Could not estimate"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.similar | length) == 0 then "No similar task before: nothing to guess from."
      else "About \(.minutes) min and \(.tokens) tokens (median of \(.similar | length) similar task(s)):",
        (.similar[] | "  \(.score)% alike  \(.minutes) min  \(.tokens)  \(.task)") end' <<<"$out"
  fi
}
