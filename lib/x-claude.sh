# shellcheck shell=bash
# lib/x-claude.sh — `deploys claude …`: steers Deploy Center's own Claude browser (claude.ai/code, one signed-in browser
# per Claude account, see the Mac app's Claude accounts panel). The Mac app has to run.
#
# A request goes to ~/.config/deploys/claude-browser/inbox/<id>.json (folder 700, written atomically), the app answers in
# outbox/<id>.json. Commands:
#   status                 accounts, signed in or not, last cleanup run and error, archived in 7 days
#   list [--account A]     the cloud sessions in the sidebar, with status and whether they count as finished
#   archive <session_id>   archives that one cloud session (Claude's "Archive"; nothing is deleted)
#   open [<session_id>]    opens the browser window (at that session)
#   cleanup [--test]       the hourly cleanup now; --test reports what it would archive and archives nothing
# --account takes an account id or label; without it the first signed-in account. Bash 3.2.
# Tests (only with DEPLOYS_TESTING=1): DEPLOYS_CLAUDE_BROWSER_DIR points at a made-up folder; DEPLOYS_CLAUDE_BROWSER_NOAPP=1 skips the app check.
# x-command: claude | steer Deploy Center's own Claude browser: list, archive, open, clean up cloud sessions | deploys claude status|list|archive <session_id>|open [<session_id>]|cleanup [--test] [--account A] [--json]

xclaude_dir() {
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_CLAUDE_BROWSER_DIR:-}" ]; then echo "$DEPLOYS_CLAUDE_BROWSER_DIR"; return; fi
  echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/claude-browser"
}
xclaude_usage() { echo "Usage: deploys claude status | list [--account A] | archive <session_id> | open [<session_id>] | cleanup [--test] [--json]"; }

xclaude_app() {  # is the Mac app running?
  { [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_CLAUDE_BROWSER_NOAPP:-}" ]; } || pgrep -f 'Deploy Center.app/Contents/MacOS/' >/dev/null 2>&1
}

xclaude_pid() {  # the running app, to notice a restart
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_CLAUDE_BROWSER_NOAPP:-}" ]; then cat "$(xclaude_dir)/pid" 2>/dev/null || true; return 0; fi
  # By its whole path: the iPhone app in a simulator has the same process name.
  pgrep -f '^/.*/Deploy Center\.app/Contents/MacOS/DeployCenter$' 2>/dev/null | head -1 || true
}

# Hands a request to the app and waits for its answer, which goes to XCLAUDE_OUT. Not for $( ): the trap below has to work.
xclaude_ask() {  # <seconds> <request JSON>
  local dir id f i=0 pid now
  XCLAUDE_OUT=""
  xclaude_app || { echo "Deploy Center is not running: open the app first" >&2; return 1; }
  dir="$(xclaude_dir)"
  ( umask 077; mkdir -p "$dir/inbox" "$dir/outbox" ) || return 1
  id="$(date +%s)-$$-${RANDOM:-0}"
  ( umask 077; printf '%s\n' "$2" > "$dir/inbox/.$id.tmp" ) || return 1
  # Ctrl-C takes the request back: the app must not act after the command was given up.
  XCLAUDE_PENDING="$dir/inbox/$id.json"
  trap 'rm -f "$XCLAUDE_PENDING"; exit 130' INT TERM HUP
  pid="$(xclaude_pid)"
  mv "$dir/inbox/.$id.tmp" "$dir/inbox/$id.json"
  f="$dir/outbox/$id.json"
  while [ ! -f "$f" ]; do
    i=$((i + 1))
    if [ "$i" -gt "$1" ]; then
      rm -f "$dir/inbox/$id.json"; trap - INT TERM HUP
      echo "Deploy Center did not answer within ${1}s" >&2; return 1
    fi
    sleep 1
    # Picked up, then the app was restarted: its window is gone. A sign-in question is put again; anything that may have acted is not.
    [ ! -f "$dir/inbox/$id.json" ] && [ ! -f "$f" ] || continue
    now="$(xclaude_pid)"
    if [ -n "$now" ] && [ "$now" != "$pid" ]; then
      case "$2" in
        *'"cmd":"login-request"'*) pid="$now"; ( umask 077; printf '%s\n' "$2" > "$dir/inbox/.$id.tmp" ) && mv "$dir/inbox/.$id.tmp" "$dir/inbox/$id.json" ;;
        *) trap - INT TERM HUP; echo "Deploy Center was restarted before it answered: try again" >&2; return 1 ;;
      esac
    fi
  done
  trap - INT TERM HUP
  XCLAUDE_OUT="$(cat "$f")"; rm -f "$f"
}

x_claude_main() {
  local cmd="${1:-status}" test=false account="" session="" wait=60 out j=0
  [ "${json:-0}" = 1 ] && j=1
  [ "$#" -gt 0 ] && shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) j=1 ;;
      --test) test=true ;;
      --account) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; account="$2"; shift ;;
      --account=*) account="${1#*=}" ;;
      -h|--help) xclaude_usage; return 0 ;;
      -*) xclaude_usage >&2; return 2 ;;
      *) [ -z "$session" ] || { xclaude_usage >&2; return 2; }; session="$1" ;;
    esac
    shift
  done
  # --test is a dry run only for cleanup; elsewhere it would be silently ignored (archive would really archive).
  if [ "$test" = true ] && [ "$cmd" != cleanup ]; then echo "--test only works with cleanup" >&2; xclaude_usage >&2; return 2; fi
  case "$cmd" in
    status|list) [ -z "$session" ] || { xclaude_usage >&2; return 2; } ;;
    archive) [ -n "$session" ] || { xclaude_usage >&2; return 2; } ;;
    open) ;;
    cleanup) wait=1800 ;;
    help|-h|--help) xclaude_usage; return 0 ;;
    *) xclaude_usage >&2; return 2 ;;
  esac
  # Archiving changes the sessions on claude.ai: not in observer mode (--test only reports).
  if [ "$cmd" = archive ] || { [ "$cmd" = cleanup ] && [ "$test" = false ]; }; then require_write "claude $cmd"; fi
  [ "$cmd" = list ] && wait=180
  [ "$cmd" = archive ] && wait=180
  if [ -n "$session" ]; then
    case "$session" in session_*) ;; *) echo "not a cloud session id: $session" >&2; return 2 ;; esac
    case "$session" in *[!A-Za-z0-9_]*) echo "not a cloud session id: $session" >&2; return 2 ;; esac
  fi
  case "$account" in *[!A-Za-z0-9@._+\ -]*) echo "not an account id or label: $account" >&2; return 2 ;; esac
  xclaude_ask "$wait" "$(jq -nc --arg c "$cmd" --arg s "$session" --arg a "$account" --argjson t "$test" \
    '{cmd: $c, test: $t} + (if $s != "" then {session: $s} else {} end) + (if $a != "" then {account: $a} else {} end)')" || return 1
  out="$XCLAUDE_OUT"
  if [ "$j" = 1 ]; then printf '%s\n' "$out"; jq -e '.ok' >/dev/null <<<"$out"; return $?; fi
  if ! jq -e '.ok' >/dev/null <<<"$out"; then
    echo "claude $cmd: $(jq -r '.error // .result // "failed"' <<<"$out")" >&2; return 1
  fi
  case "$cmd" in
    status) jq -r '"Archived in 7 days: \(.archivedLastWeek) · automatic cleanup: \(if .autoClean then "on" else "off" end)\(if .running then " · running now" else "" end)",
                   (.accounts[] | "  \(if .signedIn then "signed in " else "signed out" end)  \(.label)\(if .lastError then " — " + .lastError else "" end)\(if .waiting > 0 then " · \(.waiting) waiting for 24 h" else "" end)"),
                   (if (.accounts | map(select(.signedIn)) | length) == 0 then "Sign in once: deploys claude open" else empty end)' <<<"$out" ;;
    list) jq -r '"\(.rows | length) cloud sessions, \(.rows | map(select(.finished)) | length) finished",
                 (.rows[] | "  \(if .finished then "done " else "     " end) \(.id)  \(.title)  [\(.status)]")' <<<"$out" ;;
    archive) echo "Archived $session" ;;
    open) echo "Opened the Claude browser" ;;
    cleanup) jq -r '(if (.entries | length) == 0 then "Nothing to archive" else (.entries[] | "  \(.action)  \(.session)  \(.title)") end), (.warning // empty)' <<<"$out" ;;
  esac
}

# For `deploys ai` (ai_project, ai_run): a failed comparison is said, as diff and notes say it.
ai_incomplete() {  # ai_incomplete <details JSON>
  local cerr; cerr="$(jq -r '.compareError // empty' <<<"$1")"
  [ -z "$cerr" ] || echo "The changes could not be compared, so what follows is incomplete: $cerr" >&2
}
# ai_waiting <project>: ai_project, for notes and ship. They judge the waiting commits: a failed comparison that left
# none is not "nothing waiting", so nobody is asked.
ai_waiting() {
  local j; j="$(ai_project "$1")" || return 1
  ! jq -e '.d.compareError and ((.d.commits | length) == 0)' >/dev/null <<<"$j" || die "The changes could not be compared: nothing was asked (no tokens used)"
  printf '%s\n' "$j"
}
