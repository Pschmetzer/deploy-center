# shellcheck shell=bash
# lib/autofixdedup.sh — autofix counts a failure by (project, commit), not by the id of one build: a commit built again
# (a redeploy, a second push of the same head) is the same failure and is not handed to Claude a second time. And when
# the same kind of failure (deploys error-kind) comes a third time in one red streak, autofix stops and asks you instead
# of starting another Claude run, pull request or redeploy. No count of runs is capped: only doubles are left out.
# Sourced by deploys; the state (autofix.json) comes on stdin; uses af_notify and error_kind_of (lib/x-error-kind.sh).

# af_fire_of <platform> <project> <deploy id> <sha>: the deployId of the fire this failure belongs to: the one of this
# build, else the newest one of the same commit of this project; the build's own id when there is none.
af_fire_of() {
  jq -r --arg pl "$1" --arg p "$2" --arg d "$3" --arg s "${4:-}" '
    ([.fires[]? | select(.deployId == $d)][0].deployId)
    // (if ($s | length) >= 7 then
          ([.fires[]? | select(.project == $p and (.platform // $pl) == $pl and (.sha // "") != ""
              and (((.sha | ascii_downcase) | startswith($s | ascii_downcase)) or (($s | ascii_downcase) | startswith(.sha | ascii_downcase))))]
           | sort_by(.at // 0) | last | .deployId) else null end)
    // $d' 2>/dev/null || printf '%s\n' "$3"
}

# af_kind_of <payload file>: the kind of failure its masked log shows (deploys error-kind), or nothing.
af_kind_of() { declare -F error_kind_of >/dev/null || return 0; error_kind_of < "$1" 2>/dev/null | jq -r '.kind // empty' 2>/dev/null || true; }

# af_kind_streak <platform> <project> <kind>: how often this kind was handed over before in the project's red streak
# (fires not marked green since).
af_kind_streak() {
  jq -r --arg pl "$1" --arg p "$2" --arg k "${3:-}" 'if $k == "" then 0 else
    [.fires[]? | select(.project == $p and (.platform // $pl) == $pl and .green != true and (.kind // "") == ""
       and (.status | IN("fired", "pending", "failed")) and (.errorKind // "") == $k)] | length end' 2>/dev/null || echo 0
}

# af_kind_pause <platform> <project> <deploy id> <sha> <kind> <now>: the state with this failure written down as waiting
# for a person (status "unsupported", paused: true), so nothing is started for it; the person is told once per commit.
af_kind_pause() {
  local out
  out="$(jq -c --arg pl "$1" --arg p "$2" --arg d "$3" --arg s "$4" --arg k "$5" --argjson t "$6" '
    .fires |= map(select(.deployId != $d))
    | .fires += [{deployId:$d, project:$p, platform:$pl, sha:$s, at:$t, status:"unsupported", paused:true, errorKind:$k, needsHuman:true,
                  reason:("paused: the same kind of failure (\($k)) a third time in a row; it needs you, not another Claude run")}]')" || return 1
  printf '%s\n' "$out"
}
