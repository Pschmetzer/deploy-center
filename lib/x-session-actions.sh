# shellcheck shell=bash
# lib/x-session-actions.sh — `deploys session-actions`: what the sessions really did that can hurt.
#
#   deploys session-actions [--days 7] [--kind delete|push|force|merge|deploy|publish|reset] [--session <id>] [--top 50] [--json]
#
# The Bash calls of the transcripts that delete, push, merge, deploy, publish or throw work away, with their result:
# ran, failed or denied. Matched by the command text, so it can miss a script that does it inside. Reads only, output
# masked. Sourced by deploys; uses tx_files, tx_mask, TX_DEFS (lib/x-recall.sh), die, die_usage, json.
# x-command: session-actions | what Claude Code sessions deleted, pushed, merged or deployed | deploys session-actions [--days 7] [--kind push] [--session <id>] [--top 50] [--json]

session_actions_file() {
  jq -Rnc --arg s "$(basename "$1" .jsonl)" "$TX_DEFS"'
    def at_start: "(^|[;&|(\\n]\\s*)";
    # The git subcommand itself: options such as -C <dir> or -c k=v may come first. "git stash push" is subcommand stash,
    # so it saves work aside and pushes nothing.
    def gitsub: "git\\s+((-C|-c)\\s+\\S+\\s+|--?[A-Za-z][^\\s]*\\s+)*";
    def kind: if test(at_start + gitsub + "push\\b[^;&|]*\\s(--force|--force-with-lease|-f)\\b") then "force"
      elif test(at_start + gitsub + "push\\b") then "push"
      elif test(at_start + "gh\\s+pr\\s+merge\\b") then "merge"
      elif test(at_start + "(deploys\\s+((vercel|render)\\s+)?(deploy|rollback)(\\s|$|[;&|)])|deploys\\s+deploy-changed\\s[^;&|]*--yes\\b|vercel\\s+(deploy|--prod)|netlify\\s+deploy|wrangler\\s+deploy|fly\\s+deploy|kubectl\\s+apply)") then "deploy"
      elif test(at_start + "(npm|pnpm|yarn)\\s+publish\\b|" + at_start + "gh\\s+release\\s+create") then "publish"
      elif test(at_start + "git\\s+([^;&|]*\\s)?(reset\\s+--hard|clean\\s+-[a-z]*f|branch\\s+-D|checkout\\s+--\\s)") then "reset"
      elif test(at_start + "(rm|trash)\\s|drop\\s+(table|database)\\b"; "i") then "delete"
      else null end;
    [inputs | fromjson? | objects | select(.isSidechain | not)] as $l
    | (reduce ($l[] | .message.content? | arrays | .[] | select(.type == "tool_result")) as $r ({};
        .[$r.tool_use_id] = (if $r.is_error != true then "ran"
          elif ($r.content | tostring | test("doesn.t want to proceed|denied|rejected"; "i")) then "denied" else "failed" end))) as $res
    | ([$l[] | .cwd // empty] | last | project) as $p
    | $l[] | . as $e | .message.content? | arrays | .[] | select(.type == "tool_use" and .name == "Bash")
    | (.input.command // "") as $c | ($c | kind) as $k | select($k != null)
    | {at: ($e | epoch // 0), session: $s, project: $p, kind: $k, result: ($res[.id] // "no result"), command: ($c | gsub("\\s+"; " ") | .[0:200])}' "$1"
}

x_session_actions_main() {
  local usage="Usage: deploys session-actions [--days 7] [--kind delete|push|force|merge|deploy|publish|reset] [--session <id>] [--top 50] [--json]"
  local days=7 top=50 kind="" session="" f list="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --kind) case "${2:-}" in delete|push|force|merge|deploy|publish|reset) kind="$2" ;; *) die_usage "$usage" ;; esac; shift ;;
      --session) [[ "${2:-}" =~ ^[0-9A-Za-z-]+$ ]] || die_usage "$usage"; session="$2"; shift ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      --top) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; top="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -z "$session" ] || case "$(basename "$f")" in "$session"*) ;; *) continue ;; esac
    list+="$(session_actions_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  out="$(printf '%s' "$list" | jq -sc --arg k "$kind" --argjson top "$top" '[.[] | select($k == "" or .kind == $k)]
    | {counts: (reduce .[] as $a ({}; .[$a.kind] += 1)), actions: (sort_by(-.at)[:$top] | map(.at |= (if . > 0 then strftime("%m-%d %H:%M") else null end)))}' | tx_mask)" || die "Could not build the list"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.actions | length) == 0 then "Nothing deleted, pushed, merged or deployed."
      else ([.counts | to_entries[] | "\(.value) \(.key)"] | join(", ")),
        (.actions[] | "\(.at // "?") UTC  \(.kind)  \(.result)  \(.project) \(.session[0:8])  \(.command)") end' <<<"$out"
  fi
}
