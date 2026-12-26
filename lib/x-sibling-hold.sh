# shellcheck shell=bash
# lib/x-sibling-hold.sh — `deploys sibling-hold <backend> <web>`: is the web held back because the backend build is red?
#
#   deploys sibling-hold <backend> <web> [--json]
#
# Looks at the newest build of the backend (its phase, else its raw state). When it failed or is still queued or
# building, the web that goes with it should stay out of the queue: it would start against a backend that is not there
# (yet). Prints hold or go; unknown when the newest build was canceled (or skipped, which some hosts call the same):
# whether the backend is up to date cannot be told from it. Reads only, starts and
# stops nothing; use it in a script before `deploys deploy <web> ...`. Exit 1 on hold, 2 when the state is unknown.
# Sourced by deploys; uses resolve, safe_name, SELF, die, die_usage, json.
# x-command: sibling-hold | is the web held back because the backend's newest build failed or still runs (exit 1: hold, 2: unknown) | deploys sibling-hold <backend> <web> [--json]

# sibling_verdict <backend phase, else raw state, or empty>: hold | go | unknown (a state nobody knows is not a go)
sibling_verdict() {
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    failed|error|failure|build_failed|update_failed|canceled_by_new_deploy_failed|queued|building) echo hold ;;
    ready|live|succeeded|success) echo go ;;
    *) echo unknown ;;
  esac
}

x_sibling_hold_main() {
  local usage="Usage: deploys sibling-hold <backend> <web> [--json]" be="" web="" j st ph v out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) if [ -z "$be" ]; then be="$1"; elif [ -z "$web" ]; then web="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  [ -n "$web" ] || die_usage "$usage"
  safe_name "$be"; resolve "$be"
  j="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null | jq -c --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // empty')"
  [ -n "$j" ] || die "$PNAME not found"
  st="$(jq -r '.latestState // .lastState // empty' <<<"$j")"
  ph="$(jq -r '.phase // empty' <<<"$j")"
  v="$(sibling_verdict "${ph:-$st}")"
  out="$(jq -nc --arg b "$PNAME" --arg w "$web" --arg s "$st" --arg v "$v" --arg ph "$ph" \
    '{backend: $b, web: $w, state: (if $s == "" then null else $s end), phase: (if $ph == "" then null else $ph end), verdict: $v}
    | if $v == "unknown" and (((if $ph == "" then $s else $ph end) | ascii_downcase) | test("^cancell?ed$"))
      then .reason = "the newest build of \($b) was canceled or skipped, so the backend may still be the old one" else . end')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if .verdict == "hold" then "Hold \(.web): the newest build of \(.backend) is \(.phase // .state)."
      elif .verdict == "go" then "Go: the newest build of \(.backend) is \(.phase // .state)."
      elif .reason then "Unknown: \(.reason)."
      else "Unknown: the state of \(.backend) could not be read." end' <<<"$out"
  fi
  case "$v" in hold) return 1 ;; unknown) return 2 ;; esac
}
