# shellcheck shell=bash
# lib/x-session-proof.sh — `deploys session-proof`: what a session was asked, what it delivered, what it only claims.
#
#   deploys session-proof [<session>] [--hours 24] [--json]
#
# From the transcript: your first task, the files edited, commits, pull requests, and the test, type-check and build
# commands with their result (unknown: run in the background, or piped without pipefail). Unproven: the last answer says tests or the build are green, but no such command
# succeeded after the last edit; or it says done and nothing was changed. Exit 1 then. Reads only, output masked.
# Sourced by deploys; uses tx_files, tx_mask, TX_DEFS (lib/x-recall.sh), die, die_usage, json.
# x-command: session-proof | per session: asked, delivered, and what is only claimed (tests never run) | deploys session-proof [<session>] [--hours 24] [--json]

session_proof_file() {
  jq -Rnc --arg s "$(basename "$1" .jsonl)" "$TX_DEFS"'
    def checkre: "(^|[;&|(\\n]\\s*)([A-Z_]+=\\S+\\s+)*((npm|pnpm|yarn|bun)\\s+(run\\s+)?(test|build|typecheck|lint|verify)|(npx\\s+)?(vitest|jest|tsc|playwright|eslint)\\b|pytest\\b|go\\s+(test|build)\\b|cargo\\s+(test|build)\\b|swift\\s+(test|build)\\b|xcodebuild\\b|bash\\s+\\S*(test|precheck|ci-local)\\S*\\.sh|\\./build\\.sh|make\\s+(test|build|check))";
    def checkcmd: test(checkre);
    # The result says nothing about a check that runs in the background, or whose output goes into a pipe without
    # pipefail (the exit is then the one of tail or grep). Quoted text, || and 2>&1 are no pipe.
    def unsure: .run_in_background == true or (.command // "" | (contains("pipefail") | not)
      and (gsub("\"[^\"]*\"|\u0027[^\u0027]*\u0027|\\|\\||[0-9]*>&[0-9-]?|&>"; " ") | test(checkre + "[^;&\\n]*\\|")));
    [inputs | fromjson? | objects | select(.isSidechain | not)] as $l
    | ([$l[] | said] | first) as $task | select($task != null)
    | [$l[] | .message.content? | arrays | .[]] as $c
    | (reduce ($c[] | select(.type == "tool_result")) as $r ({}; .[$r.tool_use_id] = ($r.is_error != true))) as $ok
    | [$c[] | select(.type == "tool_use")] as $u
    | ([$u | to_entries[] | select(.value.name | IN("Edit", "Write", "NotebookEdit")) | .key] | last // -1) as $lastEdit
    | [$u | to_entries[] | select(.value.name == "Bash" and (.value.input.command // "" | checkcmd))
        | ($ok[.value.id] // false) as $passed
        | {command: (.value.input.command | gsub("\\s+"; " ") | .[0:120]), ok: (if $passed and (.value.input | unsure) then null else $passed end), after: (.key > $lastEdit)}] as $checks
    | ([$l[] | wrote] | last // "") as $last
    | {session: $s, project: ([$l[] | .cwd // empty] | last | project), at: ([$l[] | epoch // empty] | max // 0),
       asked: ($task | gsub("\\s+"; " ") | .[0:160]),
       files: ([$u[] | select(.name | IN("Edit", "Write", "NotebookEdit")) | .input.file_path // .input.notebook_path // empty] | unique | length),
       commits: ([$u[] | select(.name == "Bash" and (.input.command // "" | test("git\\s+([^;&|]*\\s)?commit\\b")) and ($ok[.id] == true))] | length),
       pullRequests: ([$l[] | select(.type == "pr-link") | .prUrl] | unique),
       checks: ($checks | map(del(.after)) | .[-5:]),
       claims: {tests: ($last | test("((tests?|build|typecheck|type check|tsc)[^.\\n]{0,30}(pass|green|grün|succe|ok\\b))|(all green|alles grün)"; "i")),
                done: ($last | test("(^|[^a-z])(done|finished|completed|merged|fertig|erledigt)([^a-z]|$)"; "i"))}}
    | .unproven = ([(if .claims.tests and ($checks | any(.ok and .after) | not) then "says tests or build pass, but none succeeded after the last edit" else empty end),
                    (if .claims.done and .files == 0 and .commits == 0 and .pullRequests == [] then "says done, but changed nothing" else empty end)])' "$1"
}

x_session_proof_main() {
  local usage="Usage: deploys session-proof [<session>] [--hours 24] [--json]" hours=24 session="" f list="" out days
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --hours) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; hours="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$session" ] && [[ "$1" =~ ^[0-9A-Za-z-]+$ ]] || die_usage "$usage"; session="$1" ;;
    esac
    shift
  done
  days=$(( hours / 24 + 2 )); [ -z "$session" ] || days=3650
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -z "$session" ] || case "$(basename "$f")" in "$session"*) ;; *) continue ;; esac
    list+="$(session_proof_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  out="$(printf '%s' "$list" | jq -sc --arg s "$session" --argjson since "$(( $(date +%s) - hours * 3600 ))" '
    {sessions: ([.[] | select($s != "" or .at >= $since)] | sort_by((.unproven == []), -.at) | map(.at |= (if . > 0 then todateiso8601 else null end)))}' | tx_mask)" || die "Could not build the list"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.sessions | length) == 0 then "No session in this time."
      else .sessions[] | "\(.project)  \(.session[0:8])  \(.asked)",
        "  delivered: \(.files) file(s), \(.commits) commit(s), \(.pullRequests | length) pull request(s)",
        (.checks[] | "  check \(if .ok then "ok    " elif .ok == null then "unknown" else "FAILED" end) \(.command)"),
        (.unproven[] | "  ONLY CLAIMED: \(.)") end' <<<"$out"
  fi
  [ "$(jq '[.sessions[] | select(.unproven != [])] | length' <<<"$out")" = 0 ]
}
