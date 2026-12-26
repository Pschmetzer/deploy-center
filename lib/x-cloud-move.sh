# shellcheck shell=bash
# lib/x-cloud-move.sh — `deploys cloud-move`: desktop sessions that need nothing of this Mac (`deploys cloud-fit`) are
# asked to continue in the cloud.
#
#   deploys cloud-move [--yes] [--json]   the sessions that would be asked (a list without --yes)
#   deploys cloud-move on|off|status      ask them by itself, every 5 minutes from the perf agent ("cloudMove" in
#                                         desktop-sessions.json)
#
# Deploy Center cannot start a cloud session for another session (the CLI creates one only interactively), so the
# session is asked through `deploys control send`: it commits, pushes and moves itself with the Claude app's "continue in
# cloud" tool, keeping its conversation. It gets the message at its next step, each session once. Nothing is ended,
# committed or pushed from here. Needs the deploy-center plugin with session_control.
# Sourced by deploys; uses die, die_usage, journal_add, json, control_send, cloudfit_snapshot and lib/desktopsessions.sh.
# x-command: cloud-move | ask sessions that need nothing of this Mac to continue in the cloud | deploys cloud-move [--yes] | on|off|status

cloudmove_on() { [ "$(jq -r '.cloudMove // false' "$DSESS_CONF" 2>/dev/null)" = true ]; }
cloudmove_state() { echo "$CONFIG_DIR/cloud-move.json"; }

cloudmove_text() {
  printf '%s' "Deploy Center (cloud-move, turned on by the user): this session needs nothing of this Mac (no Xcode, simulator or local database), so continue it in the cloud. When your current step is done: commit and push your branch, then call the Claude app's move_to_cloud tool with a short summary of what is left, and say in it that the cloud session pushes a branch and opens a pull request. Do not move when nothing is left to do, when you still need something of this Mac, or when you have no such tool: then go on as before and say so in one line. Never force-push and never commit files that hold secrets."
}

# One JSON object per session to ask: {session, title}. A desktop session that fits, with a heartbeat, not asked before.
cloudmove_list() {
  local fit asked beats f
  fit="$(cloudfit_snapshot)" || return 1
  asked="$(jq -c 'if type == "object" then . else {} end' "$(cloudmove_state)" 2>/dev/null)" || asked='{}'
  [ -n "$asked" ] || asked='{}'
  beats="$(for f in "$CONTROL_DIR"/sessions/*.json; do [ -f "$f" ] && jq -c . "$f" 2>/dev/null; done | jq -sc .)"
  jq -c --argjson beats "$beats" --argjson asked "$asked" '
    .sessions[] | select(.fit) | . as $s
    | ([$beats[] | select(.pid == $s.pid and .entrypoint == "claude-desktop" and .state != "ended")] | max_by(.lastAt)) as $b
    | select($b != null and ($asked[$b.session] == null))
    | {session: $b.session, cwd: ($s.cwd // $s.repo), title: ((if $s.title == "" then $s.folder else $s.title end) | gsub("[\\x00-\\x1f\\x7f\"\\\\]"; " ") | .[0:80])}' <<<"$fit"
}

# cloudmove_gitstate <dir>: the commit and push check before a move, read only: {dirty, unpushed, noUpstream}.
# dirty = files changed or new (a cloud session sees only what is pushed); unpushed = commits not on the upstream branch.
cloudmove_gitstate() {
  local d="$1" st up unp rem
  # Unknown (all null) when the folder is empty or git cannot be read: a failed look is not "nothing to push".
  local unk='{"dirty":null,"unpushed":null,"noUpstream":null,"ready":null}'
  { [ -n "$d" ] && [ -d "$d" ]; } || { echo "$unk"; return 0; }
  st="$(git -C "$d" status --porcelain --untracked-files=all 2>/dev/null)" || { echo "$unk"; return 0; }
  st="$(printf '%s' "$st" | grep -c . )" || true
  if up="$(git -C "$d" rev-parse --abbrev-ref '@{upstream}' 2>/dev/null)" && [ -n "$up" ]; then
    # A branch that tracks a local branch proves no push: the upstream must be a remote-tracking branch.
    rem="$(git -C "$d" config --get "branch.$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null).remote" 2>/dev/null)" || rem=""
    if [ -z "$rem" ] || [ "$rem" = . ]; then
      jq -cn --argjson d "${st:-0}" '{dirty: $d, unpushed: null, noUpstream: true, ready: false}'; return 0
    fi
    unp="$(git -C "$d" rev-list --count "$up..HEAD" 2>/dev/null)" || { echo "$unk"; return 0; }
    jq -cn --argjson d "${st:-0}" --argjson u "${unp:-0}" '{dirty: $d, unpushed: $u, noUpstream: false, ready: ($d == 0 and $u == 0)}'
  else
    jq -cn --argjson d "${st:-0}" '{dirty: $d, unpushed: null, noUpstream: true, ready: false}'
  fi
}

# cloudmove_list_git: cloudmove_list with the git state of each session's folder (git).
cloudmove_list_git() {
  local rows row cwd g
  rows="$(cloudmove_list)" || return 1
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    cwd="$(jq -r '.cwd // ""' <<<"$row")"; g='{"dirty":null,"unpushed":null,"noUpstream":null,"ready":null}'
    g="$(cloudmove_gitstate "$cwd")"
    jq -c --argjson g "$g" '. + {git: $g}' <<<"$row"
  done <<<"$rows"
}

cloudmove_run() {  # cloudmove_run <yes 0|1>
  local rows row sid title n=0 state new now rc=0 locked
  rows="$(cloudmove_list)" || return 1
  now="$(date +%s)"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    sid="$(jq -r .session <<<"$row")"; title="$(jq -r .title <<<"$row")"
    [[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    n=$((n + 1))
    if [ "$1" != 1 ]; then
      local gs=""; gs="$(cloudmove_gitstate "$(jq -r '.cwd // ""' <<<"$row")" 2>/dev/null | jq -r 'if .dirty == null then "git state unknown" elif .ready then "committed and pushed" else "to commit/push first: \(.dirty) changed files" + (if .noUpstream then ", no remote upstream branch (never pushed?)" else ", \(.unpushed) unpushed commits" end) end')" || gs=""
      echo "  would ask: $title${gs:+ ($gs)}"; continue
    fi
    # In a subshell: control_send ends the shell when it fails; only a message that went out counts as asked.
    (control_send "$sid" note "$(cloudmove_text)" auto) || { echo "  not asked: $title"; n=$((n - 1)); rc=1; continue; }
    state="$(cloudmove_state)"; locked=""
    ! declare -F job_lock_wait >/dev/null || { job_lock_wait "$state.lock" 20 && locked=1; }
    new="$(jq -c --arg s "$sid" --argjson t "$now" '(if type == "object" then . else {} end) | with_entries(select(.value >= $t - 1209600)) | .[$s] = $t' "$state" 2>/dev/null)" || new=""
    [ -n "$new" ] || new="$(jq -cn --arg s "$sid" --argjson t "$now" '{($s): $t}')"
    printf '%s\n' "$new" | atomic_write "$state" || rc=1
    [ -z "$locked" ] || job_unlock "$state.lock"
    journal_add claude "$title" other "Asked to continue in the cloud (it needs nothing of this Mac)" 2>/dev/null || true
    echo "  asked: $title"
  done <<<"$rows"
  [ "$1" != 1 ] || [ "$n" = 0 ] || dsess_notify "$n Claude session(s) asked to continue in the cloud; they get the message at their next step."
  [ "$n" -gt 0 ] || [ "$rc" != 0 ] || echo "No session to ask (each one is asked once; a list of those that could run in the cloud: deploys cloud-fit)."
  return "$rc"
}

# From perf tick, every 5 minutes, in the background (it reads every session's repo).
cloudmove_tick() {
  cloudmove_on || return 0
  local stamp="$PERF_DIR/cloudmove.stamp" now last
  now="$(date +%s)"; last="$(cat "$stamp" 2>/dev/null)" || last=0; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ $(( now - last )) -ge 300 ] || return 0
  declare -F disk_detach >/dev/null || return 0
  mkdir -p "$PERF_DIR"; echo "$now" > "$stamp"
  disk_detach "$PERF_DIR/clean.log" cloud-move --yes
}

x_cloud_move_main() {
  local yes=0 act=""
  while [ $# -gt 0 ]; do
    case "$1" in
      on|off|status) act="$1" ;;
      --yes) yes=1 ;;
      --json) json=1 ;;
      *) die_usage "Usage: deploys cloud-move [--yes] | on|off|status" ;;
    esac
    shift
  done
  [ -n "$act" ] || [ "$yes" != 1 ] || [ "${json:-0}" != 1 ] || die_usage "--json only lists and does nothing: use --yes without --json."
  case "$act" in
    on) dsess_conf_set cloudMove true || return 1
        echo "Sessions that need nothing of this Mac are asked to continue in the cloud, by the perf agent." ;;
    off) dsess_conf_set cloudMove false && echo "Sessions are no longer asked to move to the cloud." ;;
    status) on_json cloudmove_on || if cloudmove_on; then echo on; else echo off; fi ;;
    "") if [ "${json:-0}" = 1 ]; then local l; l="$(cloudmove_list_git)" || return 1; jq -sc '{sessions: .}' <<<"$l"; return 0; fi
        cloudmove_run "$yes" ;;
  esac
}
