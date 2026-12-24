# shellcheck shell=bash
# lib/x-undo-window.sh — `deploys undo-window <project>`: can the deploy just started still be taken back, and how?
#
#   deploys undo-window <project> [--seconds 60] [--json]
#
# Looks at the newest production deploy (its phase, else its raw state; live since liveAt, else lastAt). Still building: the way back is `deploys cancel`. Live for less than the
# window (60 s unless --seconds): the way back is `deploys rollback`. Otherwise there is nothing to undo that fast.
# It only prints the command and never runs it. Exit 0 when a way back is open, 1 when the window is closed, 2 when the
# state is unknown. Sourced by deploys; uses resolve, safe_name, SELF, die, die_usage, json.
# x-command: undo-window | is the deploy just started still inside its undo window, and the cancel or rollback command for it (exit 1: closed, 2: unknown) | deploys undo-window <project> [--seconds 60] [--json]

# undo_from <phase, else raw state> <live since epoch or empty> <now> <window seconds>: cancel | rollback | closed | unknown
undo_from() {
  local s
  s="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  [ -n "$s" ] || { echo unknown; return; }
  case "$s" in
    building|queued|initializing|pending|created|in_progress|build_in_progress|deploying) echo cancel; return ;;
    ready|live|succeeded|success|deployed) ;;
    failed|failure|error|canceled) echo closed; return ;;
    *) echo unknown; return ;;
  esac
  [[ "$2" =~ ^[0-9]+$ ]] || { echo unknown; return; }
  if [ $(($3 - $2)) -le "$4" ]; then echo rollback; else echo closed; fi
}

x_undo_window_main() {
  local usage="Usage: deploys undo-window <project> [--seconds 60] [--json]" p="" win=60 j st ph at way out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --seconds) [[ "${2:-}" =~ ^[0-9]{1,5}$ ]] || die_usage "$usage"; win="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  safe_name "$p"; resolve "$p"
  j="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null | jq -c --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // empty')"
  [ -n "$j" ] || die "$PNAME not found"
  st="$(jq -r '.latestState // .lastState // empty' <<<"$j")"; ph="$(jq -r '.phase // empty' <<<"$j")"
  at="$(jq -r '.liveAt // .lastAt // empty' <<<"$j")"  # lastAt is when the build started
  way="$(undo_from "${ph:-$st}" "$at" "$(date +%s)" "$win")"
  [ "$PLAT" != hook ] || way=closed  # a deploy hook can neither cancel nor roll back
  out="$(jq -nc --arg p "$PNAME" --arg s "$st" --arg w "$way" --argjson win "$win" '{project: $p, state: (if $s == "" then null else $s end), windowSeconds: $win, way: $w,
    command: (if $w == "cancel" then "deploys cancel \($p)" elif $w == "rollback" then "deploys rollback \($p) --dry-run" else null end)}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if .way == "cancel" then "\(.project) is still building. Stop it with: \(.command)"
      elif .way == "rollback" then "\(.project) went live less than \(.windowSeconds) s ago. See what a rollback does: \(.command)"
      elif .way == "closed" then "The undo window of \(.project) is closed."
      else "Unknown: the state of \(.project) could not be read." end' <<<"$out"
  fi
  case "$way" in closed) return 1 ;; unknown) return 2 ;; esac
}
