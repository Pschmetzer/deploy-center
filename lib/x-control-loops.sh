# shellcheck shell=bash
# lib/x-control-loops.sh — the loop detection of `deploys control` (lib/x-control.sh): a Claude Code session that hits
# the same error or makes the same tool call again and again within a few minutes. Shown and told, never stopped.
#   control_loop_facts <transcript> [n] [min]   one session: {session, folder, kind, count, what, since} or null
#   control_loops [n] [min]                     every main transcript written in the last minutes
#   control_with_loops <rows>                   control_rows with .loop on each live session
#   control_loops_cmd [--n N] [--min M]         `deploys control loops`
# No command of its own (no x-command line). Bash 3.2.

# --- loops: the same error or the same call again and again within a few minutes -------------------------------------
# Tools that read or keep notes are left out of the same-call count: reading a file three times is no loop.
CONTROL_LOOP_SKIP='["Read","Glob","Grep","LS","TodoWrite","TaskCreate","TaskUpdate","TaskList","TaskGet","ToolSearch"]'

control_loop_n() { local n="${DEPLOYS_CONTROL_LOOP_N:-3}"; case "$n" in ''|*[!0-9]*|0|1) n=3 ;; esac; echo "$n"; }
control_loop_min() { local m="${DEPLOYS_CONTROL_LOOP_MIN:-10}"; case "$m" in ''|*[!0-9]*|0) m=10 ;; esac; echo "$m"; }
control_loop_now() { if [ -n "${DEPLOYS_CONTROL_LOOP_NOW:-}" ]; then echo "$DEPLOYS_CONTROL_LOOP_NOW"; else date +%s; fi; }

# control_loop_facts <transcript> [<n>] [<minutes>]: {session, folder, kind, count, what, since} when, within the last
# <minutes> of the transcript, one error text (kind "error": numbers and spaces do not count) or one tool call with the
# same input (kind "call", counted again after each Edit or Write: test, change, test is no loop) came <n> times or more; else null. The most repeated wins, an error before a call. Only the
# last 600 lines are read; `what` is cut to 100 characters with keys masked.
control_loop_facts() {
  local p="$1" n="${2:-$(control_loop_n)}" m="${3:-$(control_loop_min)}" out
  case "$n" in ''|*[!0-9]*) n=3 ;; esac; case "$m" in ''|*[!0-9]*) m=10 ;; esac
  [ -n "$p" ] && [ -f "$p" ] && [ -O "$p" ] || { echo null; return 0; }
  out="$(tail -n 600 "$p" 2>/dev/null | jq -Rsc --argjson n "$n" --argjson since "$(( $(control_loop_now) - m * 60 ))" \
      --argjson skip "$CONTROL_LOOP_SKIP" --arg f "$p" '
    def txt: if type == "string" then . elif type == "array" then ([.[] | objects | select(.type == "text") | .text] | join(" ")) else "" end;
    def short: gsub("\\s+"; " ") | ltrimstr(" ") | .[0:100];
    [split("\n")[] | fromjson? | objects] as $all
    | [$all[] | . + {t: ((.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null))} | select(.t != null and .t >= $since)] as $l
    | ([$l | to_entries[] | select(.value.type == "assistant") | .key as $i | .value.t as $t | .value.message.content[]? | objects
        | select(.type == "tool_use") | {id, name, input, t: $t, i: $i}] | unique_by(.id)) as $uses
    | ([$uses[] | select(.name | IN("Edit", "Write", "MultiEdit", "NotebookEdit")) | .i]) as $edits
    | ([$uses[] | select(.name as $x | $skip | index($x) | not)
        | .i as $i
        | {id, t, seg: ([$edits[] | select(. < $i)] | length), k: ({name, input} | tojson),
           what: (.name + " " + ((.input.command // .input.file_path // .input.url // .input.pattern // (.input | tojson)) | tostring | short))}]) as $calls
    | [$l[] | select(.type == "user") | .t as $t | .message.content[]? | objects | select(.type == "tool_result" and .is_error == true)
        | (.content | txt) as $x | select($x != "")
        | {t: $t, k: ($x | gsub("[0-9]+"; "#") | gsub("\\s+"; " ") | .[0:200]), what: ($x | short)}] as $errs
    | ([$errs | group_by(.k)[] | select(length >= $n) | {kind: "error", count: length, what: .[-1].what, since: (map(.t) | min)}]
       + [$calls | group_by([.k, .seg])[] | select(length >= $n) | {kind: "call", count: length, what: .[-1].what, since: (map(.t) | min)}])
    | sort_by(-.count, (if .kind == "error" then 0 else 1 end)) | .[0] // null
    | if . == null then null else
        {session: ([$all[] | .sessionId // empty][0] // ($f | split("/") | last | sub("\\.jsonl$"; ""))),
         folder: ([$all[] | .cwd // empty] | last // "" | sub("/+$"; "") | split("/") | last // "")} + . end' 2>/dev/null)" || out=null
  [ -n "$out" ] || out=null
  if declare -F af_mask >/dev/null; then printf '%s\n' "$out" | af_mask; else printf '%s\n' "$out"; fi
}

# control_loops [<n>] [<minutes>]: JSON [{session, folder, kind, count, what, since}] over every main transcript
# (DEPLOYS_CLAUDE_PROJECTS) written in the last <minutes>: sessions with or without the plugin.
control_loops() {
  local root="${DEPLOYS_CLAUDE_PROJECTS:-$HOME/.claude/projects}" m="${2:-$(control_loop_min)}" f
  [ -d "$root" ] || { echo '[]'; return 0; }
  # -mmin: only what changed in the window (+1 for the clock); a test clock (DEPLOYS_CONTROL_LOOP_NOW) reads all
  { if [ -n "${DEPLOYS_CONTROL_LOOP_NOW:-}" ]; then find "$root" -name '*.jsonl' -type f ! -path '*/subagents/*' 2>/dev/null
    else find "$root" -name '*.jsonl' -type f -mmin "-$((m + 1))" ! -path '*/subagents/*' 2>/dev/null; fi; } \
    | while IFS= read -r f; do control_loop_facts "$f" "${1:-}" "$m"; done | jq -sc 'map(select(. != null)) | sort_by(-.count)'
}

# control_with_loops <rows>: control_rows with .loop ({kind, count, what, since} or null) on each live session.
control_with_loops() {
  local rows="$1" out='{}' id tr l
  while IFS=$'\t' read -r id tr; do
    [ -n "$id" ] && [ -n "$tr" ] || continue
    l="$(control_loop_facts "$tr")"; [ "$l" != null ] || continue
    out="$(jq -c --arg k "$id" --argjson v "$l" '.[$k] = ($v | del(.session, .folder))' <<<"$out")"
  done < <(jq -r '.[] | select(.state != "ended" and .state != "gone") | [.session, (.transcript // "")] | @tsv' <<<"$rows")
  jq -c --argjson l "$out" 'map(. + {loop: ($l[.session] // null)})' <<<"$rows"
}

# control_loops_cmd [--n N] [--min M]: `deploys control loops`, the sessions that turn in circles now.
control_loops_cmd() {
  local ln="" lm="" row
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --n) ln="${2:-}"; shift ;;
      --min) lm="${2:-}"; shift ;;
      *) die_usage "Usage: deploys control loops [--n 3] [--min 10] [--json]" ;;
    esac; shift
  done
  [ -z "$ln" ] || [[ "$ln" =~ ^[0-9]+$ && "$ln" -ge 2 ]] || die_usage "--n takes 2 or more (how often the same error or call)."
  [ -z "$lm" ] || [[ "$lm" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "--min takes minutes, 1 to 9999."
  [ -n "$lm" ] || lm="$(control_loop_min)"
  row="$(control_loops "$ln" "$lm")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$row"; return 0; fi
  if [ "$(jq length <<<"$row")" = 0 ]; then echo "No session turns in circles (the same error or call ${ln:-$(control_loop_n)} times within $lm min)."; return 0; fi
  jq -r --argjson m "$lm" '.[] | "↻ \(.session[0:8])  \(if .folder == "" then "?" else .folder end): \(if .kind == "error" then "the same error" else "the same call" end) \(.count)x in \($m) min\n    \(.what)"' <<<"$row"
  echo "Only shown: nothing was stopped. 'deploys control send <session> <text>' can tell one to change course."
}
