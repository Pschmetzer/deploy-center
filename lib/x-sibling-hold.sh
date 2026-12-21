# shellcheck shell=bash
# lib/x-sibling-hold.sh — `deploys sibling-hold <backend> <web>`: is the web held back because the backend build is red?
#
#   deploys sibling-hold <backend> <web> [--json]
#
# Looks at the newest build of the backend. When it failed (ERROR, FAILED, failure), the web that goes with it should
# stay out of the queue: it would start against a backend that is not there. Prints hold or go. Reads only, starts and
# stops nothing; use it in a script before `deploys deploy <web> ...`. Exit 1 on hold, 2 when the state is unknown.
# Sourced by deploys; uses resolve, safe_name, SELF, die, die_usage, json.
# x-command: sibling-hold | is the web held back because the backend's newest build failed (exit 1: hold, 2: unknown) | deploys sibling-hold <backend> <web> [--json]

# sibling_verdict <backend state or empty>: hold | go | unknown
sibling_verdict() {
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    "") echo unknown ;;
    error|failed|failure|build_failed|update_failed|canceled_by_new_deploy_failed) echo hold ;;
    *) echo go ;;
  esac
}

x_sibling_hold_main() {
  local usage="Usage: deploys sibling-hold <backend> <web> [--json]" be="" web="" j st v out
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
  v="$(sibling_verdict "$st")"
  out="$(jq -nc --arg b "$PNAME" --arg w "$web" --arg s "$st" --arg v "$v" '{backend: $b, web: $w, state: (if $s == "" then null else $s end), verdict: $v}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if .verdict == "hold" then "Hold \(.web): the newest build of \(.backend) is \(.state)."
      elif .verdict == "go" then "Go: the newest build of \(.backend) is \(.state)."
      else "Unknown: the state of \(.backend) could not be read." end' <<<"$out"
  fi
  case "$v" in hold) return 1 ;; unknown) return 2 ;; esac
}
