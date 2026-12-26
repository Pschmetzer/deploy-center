# shellcheck shell=bash
# lib/teamrepos.sh — which repos' deploy-center.json counts here, and the central one. Sourced by lib/team.sh (kept apart
# for its size; docs/TEAM.md). Uses CONFIG_DIR, REPOS, TEAM_REPOS, TEAM_OVERRIDES.

# The repos whose shared file counts here: every remembered Vercel repo, the repos added with
# `deploys team add`, and any given as arguments (a Render service's repo, for one deploy).
team_repo_named() {
  local central; central="$(team_central)"
  [ -z "$central" ] || [ -n "${TEAM_NO_CENTRAL:-}" ] || { printf '%s\n' "$central"; return 0; }
  { jq -r '.[] | select(.org and .repo) | "\(.org)/\(.repo)"' "$REPOS" 2>/dev/null || true
    cat "$TEAM_REPOS" 2>/dev/null || true
    jq -r '.projects // {} | .[] | .repo // empty' "$TEAM_OVERRIDES" 2>/dev/null || true
    printf '%s\n' "$@"
  } | { grep . || true; } | sort -u
}
# The central repo, or nothing: DEPLOYS_TEAM_FILE_REPO, else the first line of $CONFIG_DIR/team-file-repo (the app and
# scheduled jobs do not inherit a shell's variables). A value that is no owner/name is printed as it is: refused later.
team_central() {
  local r="${DEPLOYS_TEAM_FILE_REPO:-}"
  if [ -z "$r" ] && [ -e "$CONFIG_DIR/team-file-repo" ]; then
    r="$(head -n 1 "$CONFIG_DIR/team-file-repo" 2>/dev/null | tr -d '\r')" || r=""
    [ -n "$r" ] || r="(team-file-repo is empty or cannot be read)"
  fi
  printf '%s' "$r"
}
# owner/name only, and never "." or ".." as a part: the name goes into an API path and a file name.
TEAM_REPO_RE='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
team_repo_list() {
  team_repo_named "$@" | { grep -E "$TEAM_REPO_RE" || true; } | { grep -Ev '(^|/)\.{1,2}(/|$)' || true; }
}
# The named repos whose shared file is not read (a GitLab path, a typo): a note, not an error, because a GitLab
# repo is a normal thing to have. `team refresh` says it; the config's sources (the app) leave it out.
team_repo_skipped() {
  team_repo_named "$@" | awk -v re="$TEAM_REPO_RE" '$0 !~ re || /(^|\/)\.\.?(\/|$)/' \
    | jq -Rc --argjson now "$(date +%s)" '{repo:., fetchedAt:$now, note:"not a GitHub owner/name: a shared file is read from GitHub only"}'
}

# team_central_refused <central>: true when a central repo is set that is no owner/name, after printing the sources' answer
# for it: an error row, which team_unread_gate refuses. Never "no rules".
team_central_refused() {
  [ -n "$1" ] && [ -z "${TEAM_NO_CENTRAL:-}" ] || return 1
  [[ "$1" =~ $TEAM_REPO_RE ]] && ! [[ "$1" =~ (^|/)\.\.?(/|$) ]] && return 1
  jq -nc --arg r "$1" '[{repo:$r, stale:true, error:"the central team repo (DEPLOYS_TEAM_FILE_REPO or team-file-repo) is not owner/name"}]'
}
