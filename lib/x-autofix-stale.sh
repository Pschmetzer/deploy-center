# shellcheck shell=bash
# lib/x-autofix-stale.sh — `deploys autofix-stale`: open autofix pull requests whose project is green again (IDEEN-6 #872).
#
#   deploys autofix-stale [<project>...] [--json]
#
# An autofix PR (branch claude/autofix-<project>-…, or a title "autofix(<project>): …") that is still open while the
# project's newest deploy is ready again, and that deploy came after the PR was opened, fixed nothing that still needs
# fixing: someone else's push did. Listed with the command that closes it; nothing is closed here. Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json, gh.
# x-command: autofix-stale | open autofix pull requests whose project is green again (to close them by hand) | deploys autofix-stale [<project>...] [--json]

# afs_from <projects> <prs: {"<repo>": [pr …]}>: the stale PRs. Pure.
afs_from() {
  jq -nc --argjson all "$1" --argjson prs "$2" '
    [ $all[] | select(.repo and .phase == "ready") | . as $p
      | (($p.liveAt // $p.lastAt // 0) | tonumber? // 0) as $green
      | ($prs[$p.repo] // [])[]
      | select(((.head.ref // "") | startswith("claude/autofix-\($p.name)-")) or ((.title // "") | startswith("autofix(\($p.name)):")))
      | ((.created_at // "") | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601? // null) as $opened
      | select($opened != null and $green > $opened)
      | {platform:$p.platform, name:$p.name, repo:$p.repo, number, title:(.title // ""), url:.html_url,
         openedAt:.created_at, greenAt:($green | todate), days:((($green - $opened) / 86400) | floor)} ]
    | sort_by([.platform, .name, .number]) | {stale:., count:length}'
}

x_autofix_stale_main() {
  local names=() all repos r prs="{}" page out unread="" usage="Usage: deploys autofix-stale [<project>...] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys autofix-stale needs gh (GitHub CLI)"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  all="$(jq -c --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" \
    '[.[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))]' <<<"$all")"
  [ "${#names[@]}" = 0 ] || [ "$(jq length <<<"$all")" != 0 ] || die "No project named ${names[*]}. The projects: deploys list"
  repos="$(jq -r '[.[] | select(.phase == "ready") | .repo // empty | select(test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))] | unique[]' <<<"$all")"
  for r in $repos; do
    page="$(gh api --cache 2m --paginate "repos/$r/pulls?state=open&per_page=100" 2>/dev/null \
      | jq -cs '[(add // empty)[] | select(.head.repo.full_name == .base.repo.full_name and (((.head.ref // "") | startswith("claude/autofix-")) or ((.title // "") | startswith("autofix(")))) | {number, title, html_url, created_at, head:{ref:.head.ref}}]' 2>/dev/null)" || page=""
    # A repo GitHub did not answer for is no "nothing stale": it is named at the end, exit 1.
    [ -n "$page" ] || { unread="$unread${unread:+, }$r"; page='[]'; }
    prs="$(jq -c --arg r "$r" --argjson p "$page" '. + {($r): $p}' <<<"$prs")"
  done
  out="$(afs_from "$all" "$prs")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; [ -z "$unread" ] || { echo "Could not read the pull requests of $unread." >&2; return 1; }; return 0; fi
  [ -z "$unread" ] || { echo "Could not read the pull requests of $unread (gh auth status)." >&2; [ "$(jq .count <<<"$out")" != 0 ] || return 1; }
  if [ "$(jq .count <<<"$out")" = 0 ]; then echo "No open autofix pull request whose project is green again."; return 0; fi
  echo "Open autofix pull requests whose project is green again (a later deploy is ready):"
  jq -r '.stale[] | "  \(.platform):\(.name)  #\(.number) \(.title)\n    \(.url)  (green again \(.days) d after it was opened)\n    close: gh pr close \(.number) -R \(.repo) --comment \"Green again without it.\""' <<<"$out"
  [ -z "$unread" ]
}
