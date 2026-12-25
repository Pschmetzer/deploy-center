# shellcheck shell=bash
# lib/dsesscloud.sh — the cloud part of `deploys desktop-sessions` (sourced by lib/desktopsessions.sh). Bash 3.2.

# Cloud sessions (Claude Code on the web) started from a desktop session: the app keeps them in the parent's
# .cloudSpawnedTasks {sessionId, taskId, title}. They are matched to pull requests by the link Claude writes into each
# PR body (claude.ai/code/session_…), in the repo of the parent's folder. done = at least one PR and none open;
# open = an open PR; nopr = no PR found (never counted as done). gone = the parent was told it was archived or deleted.
# Only parents changed in the last 14 days and titled tasks count. Hidden ones (cloud hide <id>: archived by hand) are left out. Cached in cloud-sessions.json; the snapshot only reads
# the cache and refreshes it in the background after 15 min. Read: those fields, the parent's cwd and gh pr list.
DSESS_CLOUD="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/cloud-sessions.json"
DSESS_CLOUD_HIDDEN="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/cloud-sessions-hidden.json"
dsess_cloud_tasks() {  # [{account, id, title, dir, gone}], one per cloud session id
  local base; base="$(dsess_base)"; [ -d "$base" ] || { echo '[]'; return 0; }
  # Only parents touched in the last 14 days: older cloud sessions are mostly archived already, and the app keeps no
  # local record of that.
  find "$base" -mindepth 3 -maxdepth 3 -name 'local_*.json' -mtime -"${DSESS_CLOUD_DAYS:-14}" -print0 2>/dev/null \
    | xargs -0 grep -l '"cloudSpawnedTasks"' 2>/dev/null \
    | while IFS= read -r f; do
        a="${f#"$base"/}"; a="${a%%/*}"
        jq -c --arg a "$a" '(.pendingSystemReminder // "" | tostring) as $r
          | (.originCwd // .cwd // "") as $d
          | .cloudSpawnedTasks[]? | select((.sessionId | type) == "string" and (.sessionId | test("^session_[A-Za-z0-9]+$")) and ((.title // "") | tostring | length) > 0)
          | {account: $a, id: .sessionId, title: (.title // "" | tostring), dir: $d,
             gone: ((.taskId // "") as $t | $t != "" and ($r | test("task " + $t + " [^\n]*was archived or deleted")))}' "$f" 2>/dev/null
      done | jq -sc 'group_by(.id) | map({account: .[0].account, id: .[0].id, title: .[0].title, dir: (map(.dir) | map(select(. != "")) | .[0] // ""), gone: any(.gone)})'
}
dsess_cloud_refresh() {  # writes the cache; prints it
  local tasks out dirs d repo prs map='{}' bad='[]' badrepos=" " unread='[]' old
  old="$(jq -c '.sessions // []' "$DSESS_CLOUD" 2>/dev/null)" || old='[]'; [ -n "$old" ] || old='[]'
  tasks="$(dsess_cloud_tasks)"
  dirs="$(jq -r '[.[] | select(.gone | not) | .dir] | unique[]' <<<"$tasks")"
  local seen=""
  while IFS= read -r d; do
    [ -n "$d" ] && [ -d "$d" ] || continue
    repo="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || continue
    case "$badrepos" in *" $repo "*) bad="$(jq -c --arg d "$d" '. + [$d]' <<<"$bad")"; continue ;; esac
    case " $seen " in *" $repo "*) continue ;; esac; seen="$seen $repo"
    # Offline, not signed in or a timeout: this repo is not readable. Its sessions keep their old state (marked stale)
    # below; they must never turn into "no PR" because of a missing network.
    prs="$(cd "$repo" && GH_PROMPT_DISABLED=1 perl -e 'alarm 60; exec @ARGV' gh pr list --state all --limit 500 --json number,state,body 2>/dev/null)" || { badrepos="$badrepos$repo "; bad="$(jq -c --arg d "$d" '. + [$d]' <<<"$bad")"; unread="$(jq -c --arg r "${repo##*/}" '. + [$r]' <<<"$unread")"; continue; }
    map="$(jq -c --argjson m "$map" '$m + ([.[] | {n: .number, s: .state, ids: [(.body // "") | scan("claude\\.ai/code/(session_[A-Za-z0-9]+)") | .[0]] | unique}
              | .ids[] as $i | {i: $i, pr: {number: .n, state: .s}}] | group_by(.i) | map({key: .[0].i, value: map(.pr)}) | from_entries)' <<<"$prs" 2>/dev/null)" || true
  done <<<"$dirs"
  # unchecked and unreadable: every session of an unreadable repo, also one never read before (not in .sessions): none of
  # them may be archived, as an open PR cannot be ruled out. unreadableRepos: those repos' folder names.
  out="$(jq -c --argjson m "$map" --argjson now "$(dsess_now)" --argjson bad "$bad" --argjson old "$old" --argjson unread "$unread" '{checkedAt: $now,
    unchecked: [.[] | select((.gone | not) and (.dir as $d | $bad | index($d))) | .id],
    unreadable: [.[] | select((.gone | not) and (.dir as $d | $bad | index($d))) | .id], unreadableRepos: $unread,
    sessions: [.[] | ($m[.id] // []) as $p
      | if (.gone | not) and (.dir as $d | $bad | index($d)) then (.id as $i | $old | map(select(.id == $i)) | .[0] // empty | . + {stale: true}) else
      {account, id, title, gone, prs: $p, url: ("https://claude.ai/code/" + .id),
         state: (if .gone then "gone" elif ($p | any(.state == "OPEN")) then "open" elif ($p | length) > 0 then "done" else "nopr" end)} end]}' <<<"$tasks")" || return 1
  [ -n "${DEPLOYS_READONLY:-}" ] || { mkdir -p "$(dirname "$DSESS_CLOUD")"; printf '%s\n' "$out" > "$DSESS_CLOUD.tmp.$$" && mv "$DSESS_CLOUD.tmp.$$" "$DSESS_CLOUD"; }
  printf '%s\n' "$out"
}
dsess_cloud_view() {  # the cache without hidden and gone ones, with counts
  local c h; c="$(cat "$DSESS_CLOUD" 2>/dev/null)"; [ -n "$c" ] || c='{"checkedAt":null,"sessions":[]}'
  h="$(cat "$DSESS_CLOUD_HIDDEN" 2>/dev/null)"; jq -e 'type == "array"' >/dev/null 2>&1 <<<"$h" || h='[]'
  jq -c --argjson h "$h" '.sessions |= map(select(.state != "gone" and (.id as $i | $h | index($i) | not)))
    | .totals = {done: ([.sessions[] | select(.state == "done")] | length), open: ([.sessions[] | select(.state == "open")] | length),
                 nopr: ([.sessions[] | select(.state == "nopr")] | length)}' <<<"$c" 2>/dev/null || echo '{"checkedAt":null,"sessions":[],"totals":{"done":0,"open":0,"nopr":0}}'
}
dsess_cloud_maybe_refresh() {  # in the background when the cache is older than 15 min
  [ -z "${DEPLOYS_READONLY:-}${DEPLOYS_DESKTOP_SESSIONS_FIXTURE:-}" ] || return 0
  local at; at="$(jq -r '.checkedAt // 0' "$DSESS_CLOUD" 2>/dev/null || echo 0)"
  [ $(( $(dsess_now) - ${at:-0} )) -ge 900 ] || return 0
  ( dsess_cloud_refresh >/dev/null 2>&1 & ) >/dev/null 2>&1 </dev/null
}
dsess_cloud() {
  local json=0 a=() x
  for x in "$@"; do case "$x" in --json) json=1 ;; *) a+=("$x") ;; esac; done
  case "${a[0]:-list}" in
    refresh) dsess_cloud_refresh >/dev/null || return 1 ;;
    hide|unhide)
      local h id="${a[1]:-}"; case "$id" in session_*) ;; *) echo "not a cloud session id: $id" >&2; return 2 ;; esac
      case "$id" in *[!A-Za-z0-9_]*) echo "not a cloud session id: $id" >&2; return 2 ;; esac
      h="$(cat "$DSESS_CLOUD_HIDDEN" 2>/dev/null)"; jq -e 'type == "array"' >/dev/null 2>&1 <<<"$h" || h='[]'
      if [ "${a[0]}" = hide ]; then h="$(jq -c --arg i "$id" '. + [$i] | unique' <<<"$h")"; else h="$(jq -c --arg i "$id" 'map(select(. != $i))' <<<"$h")"; fi
      mkdir -p "$(dirname "$DSESS_CLOUD_HIDDEN")"; printf '%s\n' "$h" > "$DSESS_CLOUD_HIDDEN"; return 0 ;;
    list) ;;
    *) echo "Usage: deploys desktop-sessions cloud [--json] | refresh | hide <session_id> | unhide <session_id>" >&2; return 2 ;;
  esac
  [ -f "$DSESS_CLOUD" ] || dsess_cloud_refresh >/dev/null
  local v; v="$(dsess_cloud_view)"
  if [ "$json" = 1 ]; then echo "$v"; return 0; fi
  jq -r '"Cloud sessions: \(.totals.done) done (all PRs merged or closed) · \(.totals.open) with an open PR · \(.totals.nopr) without a PR",
    (.sessions[] | select(.state == "done") | "  done  \(.title) — \(.prs | map("#\(.number)") | join(", ")) — \(.url)\(if .stale then " (old state: GitHub was not reachable)" else "" end)"),
    (.sessions[] | select(.state == "nopr") | "  no PR \(.title) — \(.url)\(if .stale then " (old state: GitHub was not reachable)" else "" end)"),
    ((.unreadableRepos // []) | length) as $u | (if $u > 0 then "Pull requests could not be checked in \($u) repo\(if $u == 1 then "" else "s" end) (gh auth login?): \(.unreadableRepos | join(", "))" else empty end),
    (if .totals.done > 0 then "Archive them in Claude (right-click → Archive), then: deploys desktop-sessions cloud hide <id>" else empty end)' <<<"$v"
}
