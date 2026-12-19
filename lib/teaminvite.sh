# shellcheck shell=bash
# `deploys team invite`, sourced by lib/team.sh (kept apart for its size; docs/TEAM.md).

# team_invite [owner/repo]: what to send a teammate, as text to paste (IDEEN-12 E #54). Without a repo, the shared repos
# this Mac reads. It installs nothing, reads no key, and names no person: the teammate runs the lines themselves.
team_invite() {
  local repos r
  if [ -n "${1:-}" ]; then repos="$(team_repo_arg "$1")" || exit 1; else repos="$(team_repo_list)"; fi
  [ -n "$repos" ] || die "No shared repo yet. Usage: deploys team invite <owner/repo> (or deploys team add <owner/repo> first)"
  echo "Deploy Center reads our shared deploy settings from GitHub. To join (nothing deploys until you click or type --yes):"
  echo
  echo "  curl -fsSL https://deploycenter.app/install.sh | sh     # the CLI (the Mac app: https://deploycenter.app)"
  while IFS= read -r r; do [ -z "$r" ] || echo "  deploys team add $r"; done <<<"$repos"
  echo "  deploys team doctor                                     # checks your GitHub login and the shared file"
}
