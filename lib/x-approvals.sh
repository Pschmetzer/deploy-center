# shellcheck shell=bash
# lib/x-approvals.sh — `deploys approvals`: the Claude Code sessions on this Mac that wait for your approval or answer
# right now, and a push to your phone when one waits too long.
#
#   deploys approvals [--min 2] [--notify] [--json]
#
# Two sources, merged by session:
#   the heartbeats of the deploy-center plugin (option session_control, `deploys control`): a permission question that
#            is open ("permission"), or a turn that ended and waits for your next prompt ("input")
#   hook-log.sh as a Notification hook (integrations/hooks, `deploys hook-stats --setup`): the marks in
#            <config>/hooks/waiting/<session>.json, kept until the session goes on
# --notify tells about each wait once, when it is --min minutes old (2): through the channels of `deploys notify` (the
# Mac notification, DEPLOYS_NOTIFY_CMD and the push webhook, which reaches the phone; no own push service). What was
# told is kept in approvals-state.json; a wait that ended drops out, so the next one is told again. Nothing is approved,
# answered or sent to a session here. Sourced by deploys; uses control_rows (lib/x-control.sh), notify_send
# (lib/x-notify.sh), af_notify, CONFIG_DIR, atomic_write, die_usage, json, DEPLOYS_NOW (tests).
# x-command: approvals | Claude Code sessions that wait for your approval or answer now; --notify pushes each long wait once to your phone | deploys approvals [--min 2] [--notify] [--json]

APPROVALS_USAGE="Usage: deploys approvals [--min 2] [--notify] [--json]"

# approvals_from <control rows> <marks> <now> <min>: {min, waiting: [{session, folder, kind, since, waitingMin, source, due}]}.
# A mark whose session the heartbeats show as working again is left out. Pure.
# since is the recorded start where there is one: askingS was measured by another call of date, and a second between
# the two made a new "told" key, so the same wait was pushed again.
approvals_from() {
  jq -cn --argjson rows "$1" --argjson marks "$2" --argjson now "$3" --argjson min "$4" '
    [$rows[] | select((.alive // true) and .state != "ended" and .state != "gone")
      | if .askingS != null and (.asking.kind // "") == "permission" then
          {session: .session, folder: (.folder // ""), kind: "permission", since: (.asking.since // ($now - .askingS)), source: "control", message: (.asking.message // "")}
        elif .waitingS != null then {session: .session, folder: (.folder // ""), kind: "input", since: (.waitingSince // .lastAt // ($now - .waitingS)), source: "control", message: ""}
        else empty end] as $c
    | ([$rows[] | select(.state == "working" and .askingS == null) | .session]) as $busy
    | [$marks[] | select((.session // "") != "" and ((.since // 0) | type) == "number")
        | select(.session as $s | ($c | map(.session) | index($s)) == null and ($busy | index($s)) == null)
        | {session, folder: (.folder // ""), kind: (.kind // "input"), since, source: "hook", message: (.message // "")}] as $h
    | {min: $min, waiting: ([$c[], $h[]] | map(. + {waitingMin: ((($now - .since) / 60) | floor)} | . + {due: (.waitingMin >= $min)})
        | sort_by(.since))}'
}

approvals_print() {
  jq -r '
    if (.waiting | length) == 0 then "No Claude Code session waits for you."
    else
      "Waiting for you: \(.waiting | length)",
      (.waiting[] | "  \(.session[0:8])  \(.folder)  \(if .kind == "permission" then "a permission question" else "your answer" end), \(.waitingMin) min"
        + (if .message != "" then "  (\(.message[0:60]))" else "" end)),
      "Answer them in the session: nothing is approved from here."
    end,
    (if (.told // null) != null then "Told: \(.told | length) new" else empty end)' <<<"$1"
}

# approvals_marks: the waiting marks of hook-log.sh as one JSON array.
approvals_marks() {
  local d="$CONFIG_DIR/hooks/waiting"
  set -- "$d"/*.json
  [ -e "$1" ] || { echo '[]'; return 0; }
  jq -sc 'map(select(type == "object"))' "$@" 2>/dev/null || echo '[]'
}

# approvals_tell <report>: each due wait not told before; prints the report with "told".
approvals_tell() {
  local f="$CONFIG_DIR/approvals-state.json" st new sent='[]' t k msg
  if declare -F control_quiet >/dev/null && control_quiet; then jq -c '. + {told: []}' <<<"$1"; return 0; fi  # quiet hours: send nothing, remember nothing
  st="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null || echo '{}')"
  new="$(jq -c --argjson s "$st" '[.waiting[] | select(.due) | . + {key: "\(.session):\(.since)"} | select(.key as $k | ($s.told // []) | index($k) | not)]' <<<"$1")"
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    k="$(jq -r .key <<<"$t")"
    msg="$(jq -r '"Claude Code waits for your " + (if .kind == "permission" then "approval" else "answer" end) + " for \(.waitingMin) min" + (if .folder != "" then " in \(.folder)" else "" end) + "."' <<<"$t")"
    if declare -F notify_send >/dev/null; then notify_send "$msg" || continue
    else af_notify "$msg" >/dev/null; fi
    sent="$(jq -c --arg k "$k" '. + [$k]' <<<"$sent")"
  done < <(jq -c '.[]' <<<"$new")
  mkdir -p "$CONFIG_DIR" 2>/dev/null || true
  jq -n --argjson s "$st" --argjson sent "$sent" --argjson r "$1" \
    '{told: ((($s.told // []) + $sent) | unique | map(select(. as $k | [$r.waiting[] | "\(.session):\(.since)"] | index($k))))}' | atomic_write "$f" 2>/dev/null || true
  jq -c --argjson sent "$sent" '. + {told: $sent}' <<<"$1"
}

x_approvals_main() {
  local min=2 notify=0 now rows marks out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --min) [[ "${2:-}" =~ ^[0-9]{1,4}$ ]] || die_usage "--min takes minutes (0 to 9999)"; min="$2"; shift ;;
      --notify) notify=1 ;;
      --json) json=1 ;;
      -h|--help) echo "$APPROVALS_USAGE"; return 0 ;;
      *) die_usage "Unknown option $1. $APPROVALS_USAGE" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  rows='[]'
  if declare -F control_rows >/dev/null; then rows="$(control_rows 2>/dev/null)" || die "Could not read the sessions (deploys control list), so it is not known whether one waits."; fi
  jq -e 'type == "array"' <<<"${rows:-x}" >/dev/null 2>&1 || die "Could not read the sessions (deploys control list), so it is not known whether one waits."
  marks="$(approvals_marks)"
  out="$(approvals_from "$rows" "$marks" "$now" "$min")" || die "Could not work out which sessions wait."
  [ "$notify" = 0 ] || out="$(approvals_tell "$out")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  approvals_print "$out"
}
