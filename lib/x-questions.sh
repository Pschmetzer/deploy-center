# shellcheck shell=bash
# lib/x-questions.sh — `deploys questions`: every open question of every session, as one stack.
#
#   deploys questions [--json]                        the questions that wait for you, the longest wait first
#   deploys questions --answer <id> "text" --yes      send the answer to that session (`deploys control send`)
#
# From the end of each resting Claude desktop session's transcript: an AskUserQuestion with its choices, or a last
# paragraph that asks. Secrets are masked. Without --yes nothing is sent. Sourced by deploys; uses dsess_snapshot,
# dsess_projects (lib/desktopsessions.sh), CONTROL_ASKS_RE, control_send (lib/x-control.sh), wsess_beats
# (lib/x-waiting-sessions.sh), sleep_session_map (lib/x-sleep-session.sh), af_mask, die, die_usage, json.
# x-command: questions | all open questions of your sessions as one stack, longest wait first; answer with --answer <id> "text" --yes | deploys questions [--json] [--answer <id> "text" --yes]

# questions_of <cli session id>: {kind: "choice"|"text", text, options: []}, or nothing when the session asks nothing.
questions_of() {
  local f
  case "$1" in ""|*[!0-9A-Za-z-]*) return 0 ;; esac
  for f in "$(dsess_projects)"/*/"$1.jsonl"; do [ -f "$f" ] && break; done
  [ -f "$f" ] || return 0
  tail -n 200 "$f" 2>/dev/null | jq -Rsc --arg re "$CONTROL_ASKS_RE" '
    [split("\n")[] | fromjson? | select(type == "object" and (.type == "assistant" or .type == "user") and (.isSidechain != true))] as $l
    | ([$l | to_entries[] | select(.value.type == "assistant") | .key] | last) as $i
    | select($i != null)
    # An answer after the last words (not only the tool result of the question itself) closes it.
    | select([$l[$i+1:][] | .message.content | select(type == "string" or (type == "array" and any(.[]; .type == "text")))] == [])
    | [$l[] | select(.type == "assistant" and .message.id == $l[$i].message.id) | .message.content[]?] as $c
    | ([$c[] | select(.type == "tool_use" and .name == "AskUserQuestion") | .input.questions[]?] | last) as $q
    | if $q then {kind: "choice", text: $q.question, options: [$q.options[]?.label]}
      else ([$c[] | select(.type == "text") | .text] | join("\n") | split("\n\n") | map(select(test("\\S"))) | last // "") as $p
        | select($p | ascii_downcase | test($re)) | {kind: "text", text: $p[-600:], options: []} end' 2>/dev/null
}

x_questions_main() {
  local answer="" text="" yes=0 snap row q rows="" beats sid out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;; --yes) yes=1 ;;
      --answer) [ -n "${2:-}" ] && [ -n "${3:-}" ] || die_usage 'Usage: deploys questions --answer <id> "text" --yes'; answer="$2"; text="$3"; shift 2 ;;
      *) die_usage 'Usage: deploys questions [--json] [--answer <id> "text" --yes]' ;;
    esac
    shift
  done
  declare -F dsess_snapshot >/dev/null || die "questions needs lib/desktopsessions.sh"
  snap="$(dsess_snapshot)" || return 1
  if [ -n "$answer" ]; then
    [ "$yes" = 1 ] || { echo "Nothing is sent without --yes."; return 0; }
    beats="$(wsess_beats)"
    sid="$(jq -r --arg id "$answer" --argjson b "$beats" '[.accounts[].sessions[] | select(.id == $id) | .pids[]] as $p
      | [$b[] | select(.pid as $x | ($p | index($x)) != null and .state != "ended")] | max_by(.lastAt // 0) | .session // empty' <<<"$snap")"
    [[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] || die "No running session $answer the control channel reaches: answer it in the app."
    control_send "$sid" note "$text"
    if control_rests "$sid"; then echo "Queued for $answer: it waits for you and reads the answer only once you type there."
    else echo "Sent to $answer; it gets the answer at its next step."; fi
    return 0
  fi
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    q="$(questions_of "$(jq -r .cli <<<"$row")")"; [ -n "$q" ] || continue
    rows="$rows$(jq -c --argjson q "$q" 'del(.cli) + $q' <<<"$row")
"
  done < <(jq -c --argjson z "$(sleep_session_map)" '.accounts[].sessions[] | select(.state != "running" and .state != "done" and $z[.id] == null)
      | {id, title: (.title // "" | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:80]), folder, waitingMin: .idleMin, cli: (.cli | last // "")}' <<<"$snap")
  out="$(printf '%s' "$rows" | jq -sc 'sort_by(-(.waitingMin // 0)) | {questions: ., waitingHours: (([.[].waitingMin // 0] | add // 0) / 6 | floor / 10)}' | af_mask)" || die "Could not build the list"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.questions | length) == 0 then "No session asks you anything."
      else "\(.questions | length) open question(s), \(.waitingHours) h of waiting in all:",
        (.questions[] | "", "\(.title) — \(.folder) (\(.waitingMin // "?") min)  \(.id)", "  \(.text | gsub("[\\x00-\\x08\\x0b-\\x1f\\x7f]"; " ") | gsub("\n"; "\n  "))",
          (.options | to_entries[] | "    \(.key + 1). \(.value)")), "", "Answer: deploys questions --answer <id> \"text\" --yes" end' <<<"$out"
  fi
}
