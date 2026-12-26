# shellcheck shell=bash
# lib/x-done-check.sh — `deploys done-check`: a session says it is done, but its folder says otherwise.
#
#   deploys done-check [--hours 72] [--json]     the sessions that rest, with files not committed, commits on no
#                                                remote, or a branch with commits and no pull request
#   deploys done-check --nudge --yes             tell those that claimed "done" to finish it (`deploys control send`);
#                                                --json: {confirmed, sent, waiting} (without --yes also wouldSend)
#
# Only Claude desktop sessions that do not work right now and were active in the last --hours. "claimsDone": the last
# words of the session say done, pushed, merged or fertig. Exit 1 when a session claimed done and is not. Reads only;
# without --yes nothing is sent. Sessions sharing one folder show the same files. Sourced by deploys; uses dsess_snapshot
# (lib/desktopsessions.sh), control_send, wsess_beats (lib/x-waiting-sessions.sh), die, die_usage, json.
# x-command: done-check | sessions that claim "done" but left files uncommitted, unpushed or without a pull request | deploys done-check [--hours 72] [--json] [--nudge --yes]

DONE_CHECK_RE='(^|[^a-z])(done|finished|completed|pushed|merged|fertig|erledigt|gepusht|gemergt|abgeschlossen)([^a-z]|$)'
DONE_CHECK_NOT='(not|nicht|noch nicht|isn.t|once|wenn|sobald) +(yet +)?(done|finished|completed|pushed|merged|fertig|erledigt|gepusht|gemergt|abgeschlossen)'

# done_check_last <cli session id>: the last words of the assistant in that transcript.
done_check_last() {
  local f
  case "$1" in ""|*[!0-9A-Za-z-]*) return 0 ;; esac
  for f in "$(dsess_projects)"/*/"$1.jsonl"; do [ -f "$f" ] && break; done
  [ -f "$f" ] || return 0
  tail -n 80 "$f" 2>/dev/null | jq -Rsr '[split("\n")[] | fromjson? | select(.type? == "assistant") | [.message.content[]? | select(.type == "text") | .text] | join(" ") | select(. != "")] | last // ""' 2>/dev/null
}

done_check_claims() { printf '%s' "$1" | grep -i -v -E -- "$DONE_CHECK_NOT" | grep -q -i -E -- "$DONE_CHECK_RE"; }

# done_check_git <folder>: "<uncommitted files> <commits on no remote> <commits ahead of the default branch> <branch>", or nothing.
done_check_git() {
  local d="$1" dirty unpushed ahead=0 base branch
  [ -d "$d" ] && git -C "$d" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  dirty="$(GIT_OPTIONAL_LOCKS=0 git -C "$d" status --porcelain 2>/dev/null | grep -c . || true)"
  unpushed="$(git -C "$d" rev-list --count HEAD --not --remotes 2>/dev/null)" || unpushed=0
  base="$(git -C "$d" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null)" || base=""
  [ -n "$base" ] || base="refs/remotes/origin/main"
  branch="$(git -C "$d" symbolic-ref -q --short HEAD 2>/dev/null)" || branch=""
  if [ "refs/remotes/origin/$branch" != "$base" ]; then ahead="$(git -C "$d" rev-list --count "$base..HEAD" 2>/dev/null)" || ahead=0; fi
  echo "${dirty:-0} ${unpushed:-0} ${ahead:-0} $branch"
}

x_done_check_main() {
  local hours=72 nudge=0 yes=0 snap row rows="" cwd cli g dirty unpushed ahead branch claims out sid beats n=0 sent="" waiting="" item
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --nudge) nudge=1 ;; --yes) yes=1 ;;
      --hours) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--hours takes a number, 1 or more" ;; esac; hours="$2"; shift ;;
      *) die_usage "Usage: deploys done-check [--hours 72] [--json] [--nudge --yes]" ;;
    esac
    shift
  done
  declare -F dsess_snapshot >/dev/null || die "done-check needs lib/desktopsessions.sh"
  snap="$(dsess_snapshot)" || return 1
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    cwd="$(jq -r .cwd <<<"$row")"; cli="$(jq -r .cli <<<"$row")"
    g="$(done_check_git "$cwd")"; [ -n "$g" ] || continue
    read -r dirty unpushed ahead branch <<<"$g"
    claims=false; ! done_check_claims "$(done_check_last "$cli")" || claims=true
    rows="$rows$(jq -c --argjson d "$dirty" --argjson u "$unpushed" --argjson a "$ahead" --arg b "$branch" --argjson c "$claims" '
      del(.cli) + {branch: (if $b == "" then null else $b end), claimsDone: $c, uncommitted: $d, unpushed: $u,
        noPr: ($a > 0 and .prs == 0)}
      | .problems = ([(if $d > 0 then "\($d) file(s) not committed" else empty end),
                      (if $u > 0 then "\($u) commit(s) not pushed" else empty end),
                      (if .noPr then "commits but no pull request" else empty end)])
      | select(.problems != [])' <<<"$row")
"
  done < <(jq -c --argjson max "$((hours * 60))" '.accounts[].sessions[] | select(.state != "running" and .idleMin != null and .idleMin <= $max)
      | {id, title: (.title // "" | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:80]), cwd, folder, state, idleMin, prs: (.prs | length), pids, cli: (.cli | last // "")}' <<<"$snap")
  out="$(printf '%s' "$rows" | jq -sc 'map(del(.pids) + {pids}) | sort_by((.claimsDone | not), .idleMin) | {sessions: ., claimedNotDone: (map(select(.claimsDone)) | length)}')"
  if [ "$nudge" = 1 ]; then
    if [ "$yes" != 1 ]; then
      if [ "${json:-0}" = 1 ]; then jq -c '{confirmed: false, sent: [], waiting: [], wouldSend: [.sessions[] | select(.claimsDone) | {id, title, folder, problems}]}' <<<"$out"
      else echo "Nothing is sent without --yes; list: deploys done-check"; fi
      return 0
    fi
    beats="$(wsess_beats)"
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      sid="$(jq -r --argjson r "$row" '[.[] | select(.pid as $p | ($r.pids | index($p)) != null and .state != "ended")] | max_by(.lastAt // 0) | .session // empty' <<<"$beats")"
      [[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] || continue
      control_send "$sid" note "Deploy Center: you reported this task as done, but: $(jq -r '.problems | join(", ")' <<<"$row"). Commit, push and open the pull request, or say what is still open." auto
      n=$((n + 1))
      item="$(jq -c --arg s "$sid" '{id, session: $s, title, folder, problems}' <<<"$row")"$'\n'
      if control_rests "$sid"; then waiting="$waiting$item"; [ "${json:-0}" = 1 ] || echo "  queued: $(jq -r .title <<<"$row") (read only once you type there)"
      else sent="$sent$item"; [ "${json:-0}" = 1 ] || echo "  told: $(jq -r .title <<<"$row")"; fi
    done < <(jq -c '.sessions[] | select(.claimsDone)' <<<"$out")
    if [ "${json:-0}" = 1 ]; then jq -nc --slurpfile s <(printf '%s' "$sent") --slurpfile w <(printf '%s' "$waiting") '{confirmed: true, sent: $s, waiting: $w}'
    else echo "Sent to $n session(s)."; fi
    return 0
  fi
  if [ "${json:-0}" = 1 ]; then jq -c 'del(.sessions[].pids)' <<<"$out"
  else
    jq -r 'if (.sessions | length) == 0 then "Nothing left over: every resting session is committed, pushed and has its pull request."
      else (.sessions[] | "\(if .claimsDone then "DONE?" else "open " end)  \(.title) — \(.folder)\(if .branch then " [\(.branch)]" else "" end): \(.problems | join(", "))"),
        (if .claimedNotDone > 0 then "Ask them to finish: deploys done-check --nudge --yes" else empty end) end' <<<"$out"
  fi
  [ "$(jq .claimedNotDone <<<"$out")" = 0 ]
}
