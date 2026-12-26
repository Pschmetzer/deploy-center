# shellcheck shell=bash
# lib/x-revive.sh — `deploys revive`: a session that died or hit its limit, as a note for a new one.
#
#   deploys revive [--days 7] [--json]      the sessions that stopped in the middle: usage limit, an unanswered
#                                           task, or a tool call without result (quiet for 10 minutes)
#   deploys revive <session> [--json]       the note to paste into a new session, also under another account:
#                                           task, later messages, folder, branch, edited files, open todos, last words
#
# Reads only, output masked. Sourced by deploys; uses tx_files, tx_mask, TX_DEFS (lib/x-recall.sh), die, die_usage, json.
# x-command: revive | a dead or limit-hit session as a handover note for a new one | deploys revive [<session>] [--days 7] [--json]

revive_file() {
  jq -Rnc --arg s "$(basename "$1" .jsonl)" "$TX_DEFS"'
    [inputs | fromjson? | objects | select((.isSidechain | not) and (.type == "user" or .type == "assistant"))] as $l
    | ([$l[] | said]) as $said | select($said != [])
    | ($l | last) as $e
    | (if $e.isApiErrorMessage == true then (if ($e | tostring | test("limit"; "i")) then "usage limit" else "API error" end)
       elif $e.type == "assistant" and ($e.message.content | any(.[]?; .type == "tool_use")) then "tool call without result"
       elif $e.type == "user" then "not answered" else null end) as $why
    | [$l[] | .message.content? | arrays | .[] | select(.type == "tool_use")] as $u
    # TaskCreate / TaskUpdate (the newer tools): the number of a task is in the result of its TaskCreate.
    | (reduce ($l[] | .message.content? | arrays | .[] | select(.type == "tool_result")) as $r ({}; .[$r.tool_use_id] = $r)) as $res
    | (reduce $u[] as $c ({};
        if $c.name == "TaskCreate" and $res[$c.id].is_error != true then
          .[(($res[$c.id].content // "" | tostring | capture("Task #(?<n>[0-9]+)") | .n) // $c.id)] = {content: $c.input.subject, status: "pending"}
        elif $c.name == "TaskUpdate" and $res[$c.id].is_error != true and has($c.input.taskId | tostring) then
          .[$c.input.taskId | tostring] |= {content: ($c.input.subject // .content), status: ($c.input.status // .status)}
        else . end) | [.[]]) as $tasks
    | {session: $s, project: ([$l[] | .cwd // empty] | last | project), folder: ([$l[] | .cwd // empty] | last),
       branch: ([$l[] | .gitBranch // empty] | last), at: ([$l[] | epoch // empty] | max // 0), stopped: $why,
       task: ($said[0] | .[0:1500]), later: ($said[1:] | map(.[0:300]) | .[-3:]),
       files: ([$u[] | select(.name | IN("Edit", "Write")) | .input.file_path // empty] | unique | .[-20:]),
       todos: (([$u[] | select(.name == "TodoWrite") | .input.todos] | last // []) + $tasks
         | map(select(.status != "completed" and .status != "deleted") | .content)),
       lastWords: ([$l[] | wrote] | last // "" | .[-1200:])}' "$1"
}

revive_note() {
  jq -r '"Continue a task another session did not finish (stopped: \(.stopped // "no sign of a stop")).",
    "Folder: \(.folder // "?")   Branch: \(.branch // "?")",
    "", "Task:", .task,
    (if .later != [] then "", "Later messages:", (.later[] | "- \(.)") else empty end),
    (if .todos != [] then "", "Still open:", (.todos[] | "- \(.)") else empty end),
    (if .files != [] then "", "Files edited so far:", (.files[] | "- \(.)") else empty end),
    (if .lastWords != "" then "", "Its last words:", .lastWords else empty end),
    "", "First check git status and what is already pushed; do not build it twice."'
}

x_revive_main() {
  local usage="Usage: deploys revive [<session>] [--days 7] [--json]" days=7 session="" f list="" out now
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$session" ] && [[ "$1" =~ ^[0-9A-Za-z-]+$ ]] || die_usage "$usage"; session="$1" ;;
    esac
    shift
  done
  [ -z "$session" ] || days=3650
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -z "$session" ] || case "$(basename "$f")" in "$session"*) ;; *) continue ;; esac
    list+="$(revive_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  now="$(date +%s)"
  if [ -n "$session" ]; then
    out="$(printf '%s' "$list" | jq -sc 'sort_by(-.at) | .[0] // empty | .at |= todateiso8601')"
    [ -n "$out" ] || die "No session $session with a task in it"
    out="$(tx_mask <<<"$out")" || die "Could not build the note"
    if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else revive_note <<<"$out"; fi
    return 0
  fi
  out="$(printf '%s' "$list" | jq -sc --argjson now "$now" '{sessions: ([.[] | select(.stopped != null and (.stopped == "usage limit" or $now - .at >= 600))
    | {session, project, branch, stopped, at, task: (.task | gsub("\\s+"; " ") | .[0:100])}] | sort_by(-.at) | map(.at |= todateiso8601))}' | tx_mask)" || die "Could not build the list"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.sessions | length) == 0 then "No session stopped in the middle."
      else (.sessions[] | "\(.at)  \(.stopped)  \(.project)  \(.session)\n    \(.task)"), "The note for a new session: deploys revive <session>" end' <<<"$out"
  fi
}
