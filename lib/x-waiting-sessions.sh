# shellcheck shell=bash
# lib/x-waiting-sessions.sh — `deploys waiting-sessions`: Claude desktop sessions that wait for you, and what to do.
#
#   deploys waiting-sessions [--json]            the waiting sessions, each with a suggestion
#   deploys waiting-sessions --archive --yes     queue those whose pull requests are all merged or closed for archiving
#   deploys waiting-sessions --nudge --yes       send a "continue" to those that still take a step
#
# Suggestion per session: "open" (answer it in the app) when it asks you something (a permission question, a turn waiting
# for you, or an open action it noted); else "archive" when it has pull requests and every one is merged or closed; else
# "nudge" when a heartbeat of the control channel (deploy-center plugin, session_control) reaches it and its turn has not
# ended (then no hook runs and a message is read only once you type there); else "open". Without --yes nothing is sent or queued.
# Archiving goes into the queue of `deploys desktop-sessions archive` (the Claude app archives it); no branch and no pull
# request is touched. Each session is nudged once per waiting spell. Sourced by deploys; uses dsess_snapshot,
# dsess_queue_read, dsess_queue_write, dsess_now (lib/desktopsessions.sh), control_send, CONTROL_DIR, journal_add.
# x-command: waiting-sessions | sessions that wait for you: archive the ones with a merged/closed PR, nudge those a message reaches | deploys waiting-sessions [--json] [--archive|--nudge --yes]

wsess_text() { printf '%s' "Deploy Center: this session waited for an answer. If nothing is open for you to decide, continue with the task and finish it (commit, push, pull request). If you need a decision, ask it in one short question."; }

# wsess_list <snapshot> <beats JSON array>: one row per waiting session.
wsess_list() {
  jq -c --argjson beats "$2" '
    [.accounts[] | .label as $l | .id as $aid | .sessions[] | select(.state == "waiting") | . as $s
     | ([$beats[] | select(.pid as $p | ($s.pids | index($p)) != null and .entrypoint == "claude-desktop" and .state != "ended")] | max_by(.lastAt // 0)) as $b
     | (($s.prs | length) > 0 and ($s.prs | all(.state == "MERGED" or .state == "CLOSED"))) as $done
     | (($b.asking.kind // "") == "permission" or $s.awaiting == true or $s.needsAction == true) as $asks
     | {id: $s.id, account: $l, accountId: $aid, title: ($s.title | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:80]), folder: $s.folder, idleMin: $s.idleMin,
        prs: [$s.prs[] | "#\(.number // "?") \(.state | ascii_downcase)"], pinned: $s.pinned,
        control: ($b.session // null), asking: (($b.asking // null) != null and ($b.asking.kind // "") == "permission"),
        suggest: (if $asks then "open" elif $done and ($s.pinned | not) then "archive" elif $b != null and $b.state != "waiting" then "nudge" else "open" end)}]' <<<"$1"
}

wsess_beats() {
  local f out; out="$(for f in "$CONTROL_DIR"/sessions/*.json; do if [ -f "$f" ]; then jq -c . "$f" 2>/dev/null || true; fi; done | jq -sc . 2>/dev/null)" || out=""
  printf '%s\n' "${out:-[]}"
}

x_waiting_sessions_main() {
  local act="" yes=0 snap rows n=0 row id sid q now state new
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;; --archive) act=archive ;; --nudge) act=nudge ;; --yes) yes=1 ;;
      *) die_usage "Usage: deploys waiting-sessions [--json] [--archive|--nudge --yes]" ;;
    esac
    shift
  done
  declare -F dsess_snapshot >/dev/null || die "waiting-sessions needs lib/desktopsessions.sh"
  snap="$(dsess_snapshot)" || return 1
  rows="$(wsess_list "$snap" "$(wsess_beats)")" || return 1
  if [ -z "$act" ]; then
    if [ "${json:-0}" = 1 ]; then jq -c '{waiting: length, sessions: .}' <<<"$rows"; return 0; fi
    [ "$(jq length <<<"$rows")" -gt 0 ] || { echo "No session waits for you."; return 0; }
    jq -r '"Sessions waiting for you: \(length)", (.[] | "  \(.suggest)  \(.title) — \(.folder)" + (if (.prs | length) > 0 then " (\(.prs | join(", ")))" else "" end)),
      "Archive the done ones: deploys waiting-sessions --archive --yes. A session that ended its turn reads a message only once you type there: open it in the app.",
      (if any(.[]; .suggest == "nudge") then "Send those marked nudge a continue: deploys waiting-sessions --nudge --yes" else empty end)' <<<"$rows"
    return 0
  fi
  if [ "$yes" != 1 ]; then echo "Nothing is $act""d without --yes; list: deploys waiting-sessions"; return 0; fi
  now="$(dsess_now)"
  if [ "$act" = archive ]; then
    q="$(dsess_queue_read)"
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      id="$(jq -r .id <<<"$row")"
      [[ "$id" =~ ^local_[0-9a-f-]+$ ]] || continue
      jq -e --arg i "$id" 'any(.[]; .id == $i)' <<<"$q" >/dev/null && continue
      q="$(jq -c --argjson r "$row" --argjson now "$now" '. + [{id: $r.id, title: $r.title, account: $r.account, accountId: $r.accountId, queuedAt: $now}]' <<<"$q")"
      n=$((n + 1)); echo "  queued: $(jq -r .title <<<"$row")"
      journal_add cli waiting-sessions live "Queued waiting session $id for archiving (its pull requests are merged or closed)" 2>/dev/null || true
    done < <(jq -c '.[] | select(.suggest == "archive")' <<<"$rows")
    printf '%s\n' "$q" | dsess_queue_write
    echo "Queued $n. The Claude app archives them when a session runs the prompt of: deploys desktop-sessions archive --prompt"
    return 0
  fi
  state="$CONFIG_DIR/waiting-nudged.json"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    sid="$(jq -r .control <<<"$row")"; id="$(jq -r .id <<<"$row")"
    [[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    if [ "$(jq -r --arg k "$id" '.[$k] // 0' "$state" 2>/dev/null)" -gt $((now - 21600)) ] 2>/dev/null; then continue; fi
    control_send "$sid" note "$(wsess_text)" auto
    new="$(jq -c --arg k "$id" --argjson t "$now" '(if type == "object" then . else {} end) | with_entries(select(.value >= $t - 86400)) | .[$k] = $t' "$state" 2>/dev/null)" || new=""
    [ -n "$new" ] || new="$(jq -cn --arg k "$id" --argjson t "$now" '{($k): $t}')"
    printf '%s\n' "$new" > "$state"
    n=$((n + 1)); echo "  nudged: $(jq -r .title <<<"$row")"
  done < <(jq -c '.[] | select(.suggest == "nudge")' <<<"$rows")
  echo "Nudged $n (each session once per 6 hours; it gets the message at its next step)."
  echo "A session that ended its turn gets none: it reads a message only once you type there."
}
