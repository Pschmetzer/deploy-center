# shellcheck shell=bash
# lib/x-command-failures.sh — `deploys command-failures`: the same command failing in several sessions.
#
#   deploys command-failures [--days 14] [--sessions 2] [--new] [--json]
#
# Bash calls of the transcripts whose result is an error (not one you denied), grouped by the command with numbers
# aside. --new: only those not shown by --new before (remembered in command-failures.seen), so a hint comes once.
# Reads only, output masked. Sourced by deploys; uses tx_files, tx_mask (lib/x-recall.sh), CONFIG_DIR, die, die_usage, json.
# x-command: command-failures | the same command failing in several Claude Code sessions | deploys command-failures [--days 14] [--sessions 2] [--new] [--json]

command_failures_file() {
  jq -Rnc --arg s "$(basename "$1" .jsonl)" '
    [inputs | fromjson? | objects | select(.isSidechain | not) | .message.content? | arrays | .[]] as $c
    | (reduce ($c[] | select(.type == "tool_use" and .name == "Bash")) as $u ({}; .[$u.id] = ($u.input.command // ""))) as $cmd
    | $c[] | select(.type == "tool_result" and .is_error == true) | select($cmd[.tool_use_id] != null)
    | (.content | if type == "string" then . else ([.[]? | .text? // empty] | join("\n")) end) as $err
    | select($err | test("doesn.t want to proceed|Permission to use|was denied|rejected"; "i") | not)
    | ($cmd[.tool_use_id] | gsub("\\s+"; " ") | .[0:200]) as $k
    | {key: ($k | gsub("[0-9]+"; "N")), command: $k, session: $s,
       error: ([$err | split("\n")[] | select(test("\\S") and (test("^Exit code") | not))] | first // "" | .[0:200])}' "$1"
}

x_command_failures_main() {
  local usage="Usage: deploys command-failures [--days 14] [--sessions 2] [--new] [--json]" days=14 min=2 new=0 f list="" out seen
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;; --new) new=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      --sessions) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; min="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    list+="$(command_failures_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  seen='[]'
  [ "$new" = 0 ] || [ ! -f "$CONFIG_DIR/command-failures.seen" ] || seen="$(jq -Rsc 'split("\n")' "$CONFIG_DIR/command-failures.seen")"
  out="$(printf '%s' "$list" | jq -sc --argjson min "$min" '
    {commands: ([group_by(.key)[] | {key: .[0].key, command: (last.command), error: (last.error), failures: length, sessions: (map(.session) | unique | length)}
      | select(.sessions >= $min)] | sort_by(-.sessions, -.failures))}' | tx_mask)" || die "Could not build the list"
  # filtered after masking, so a remembered key (masked, never the raw text) matches the next time
  out="$(jq -c --argjson seen "$seen" '.commands |= map(select(.key as $k | $seen | index([$k]) | not))' <<<"$out")"
  if [ "$new" = 1 ]; then
    mkdir -p "$CONFIG_DIR"
    jq -r '.commands[].key' <<<"$out" >> "$CONFIG_DIR/command-failures.seen"
  fi
  out="$(jq -c '.commands |= map(del(.key))' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.commands | length) == 0 then "No command fails in several sessions."
      else (.commands[] | "\(.sessions) sessions, \(.failures)x  \(.command)\n    \(.error)"),
        "Put the way that works into CLAUDE.md, so the next session does not try again." end' <<<"$out"
  fi
}
