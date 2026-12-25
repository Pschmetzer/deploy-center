# shellcheck shell=bash
# lib/x-thanks.sh — `deploys thanks <project> [--yes]`: a thank-you for the approval, once the deploy is live: a heart on each
# pull request the newest live deploy took along that somebody else approved.
#
# The deploy comes from the journal and the host must serve it (live_last_or_die, lib/x-tag-live.sh). The approvers are read
# from the reviews; the reaction goes on the pull request (GitHub has none for a review). Without --yes it only says whom it
# would thank; GitHub keeps one heart per person, so a second run adds none. Sourced by deploys; uses live_last_or_die,
# require_write, die, die_usage.
# x-command: thanks | a heart on the approved pull requests the newest deploy took live, for whoever approved them (only with --yes) | deploys thanks <project> [--yes]

# thanks_approvers: stdin is the list of reviews, one array per page. The people whose newest verdict is an approval, bots left out. Pure.
thanks_approvers() {
  jq -rs '[.[][]? | select(.user.type != "Bot" and (.state | IN("APPROVED", "CHANGES_REQUESTED", "DISMISSED")))] | group_by(.user.login)
    | map(sort_by(.submitted_at) | last | select(.state == "APPROVED") | .user.login) | join(", ")'
}

x_thanks_main() {
  local p="" yes=0 l repo n who any=0 failed=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      -*) die_usage "Usage: deploys thanks <project> [--yes]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys thanks <project> [--yes]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys thanks <project> [--yes]"
  [ "$yes" = 0 ] || require_write "thanks"
  command -v gh >/dev/null 2>&1 || die "thanks needs the GitHub CLI (gh) and its login"
  l="$(live_last_or_die "$p")" || exit 1
  repo="$(jq -r .repo <<<"$l")"
  for n in $(jq -r '.prs[].n' <<<"$l"); do
    who="$(gh api --paginate "repos/$repo/pulls/$n/reviews?per_page=100" 2>/dev/null </dev/null | thanks_approvers)" || { echo "The reviews of #$n could not be read." >&2; failed=1; continue; }
    [ -n "$who" ] || continue
    any=1
    if [ "$yes" = 0 ]; then echo "Would thank $who with a heart on $repo#$n."; continue; fi
    if gh api -X POST "repos/$repo/issues/$n/reactions" -f content=heart >/dev/null 2>&1 </dev/null; then echo "Thanked $who on $repo#$n."
    else echo "No heart on #$n (may this login write to $repo?)." >&2; failed=1; fi
  done
  if [ "$any" = 0 ] && [ "$failed" = 0 ]; then echo "Nobody to thank: no pull request of the newest deploy of $p was approved."
  elif [ "$yes" = 0 ] && [ "$any" = 1 ]; then echo "Do it: deploys thanks $p --yes"; fi
  [ "$failed" = 0 ]
}
