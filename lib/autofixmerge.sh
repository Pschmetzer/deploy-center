# shellcheck shell=bash
# lib/autofixmerge.sh — `deploys autofix merge <platform> <project> [--pr <n>] [--dry-run] [--yes]`: merge an autofix
# pull request from here, only when it is green and small. A person asks each time (--yes or "y"); autofix itself
# never merges. Refused: a PR autofix does not follow, a draft, a fork, another base branch, failing, running or missing
# checks, more than AF_MERGE_LINES changed lines or AF_MERGE_FILES files, workflow, .env or deploy setting files.
# The merge is pinned to the commit that was looked at. Uses from deploys: af_state, githost_of, ci_of, confirm_live,
# freeze_check, journal_add, safe_name, safe_repo, die, die_usage.

AF_MERGE_LINES=50
AF_MERGE_FILES=5

af_merge() {
  local usage="Usage: deploys autofix merge <platform> <project> [--pr <number>] [--dry-run] [--yes]"
  local plat="" name="" n="" dry="" yes="" fire repo base pr sha lines files bad v err m
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run|-n) dry=1 ;;
      --yes) yes=1 ;;
      --pr) n="${2:-}"; case "$n" in ''|*[!0-9]*) die_usage "--pr takes a number. $usage" ;; esac; shift ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) if [ -z "$plat" ]; then plat="$1"; elif [ -z "$name" ]; then name="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  [ -n "$name" ] || die_usage "$usage"
  safe_name "$name" "$plat"
  # Only what autofix handed over and follows: never a number that is merely typed.
  fire="$(af_state | jq -c --arg pl "$plat" --arg p "$name" --arg n "$n" '[.fires[] | select(.platform == $pl and .project == $p and (.kind // "") == ""
    and .prState == "open" and .prNumber != null and .repo != null and ($n == "" or (.prNumber | tostring) == $n))] | sort_by(.at) | last // empty')"
  [ -n "$fire" ] || die "autofix follows no open pull request${n:+ #$n} of $plat $name (deploys autofix sync brings the list up to date)"
  repo="$(jq -r .repo <<<"$fire")"; n="$(jq -r .prNumber <<<"$fire")"; base="$(jq -r '.branch // "main"' <<<"$fire")"
  safe_repo "$repo"; [ "$(githost_of "$repo")" = github ] || die "autofix merge works with GitHub repos only"
  pr="$(gh api "repos/$repo/pulls/$n" 2>/dev/null)" || die "GitHub could not be asked about $repo#$n (is gh logged in?)"
  v="$(jq -r --arg r "$repo" --arg b "$base" 'if .state != "open" then "it is not open any more"
    elif .draft then "it is a draft"
    elif .head.repo.full_name != $r then "its branch is in a fork"
    elif (.head.ref | startswith("claude/") | not) then "its branch \(.head.ref) is not one of Claude\u0027s"
    elif .base.ref != $b then "it goes into \(.base.ref), not into \($b)"
    elif .mergeable == false then "it has conflicts"
    else "" end' <<<"$pr")" || die "GitHub gave an answer about $repo#$n that could not be read"
  [ -z "$v" ] || die "Not merged: $repo#$n: $v."
  lines="$(jq -r '.additions + .deletions' <<<"$pr")"; files="$(jq -r .changed_files <<<"$pr")"; sha="$(jq -r .head.sha <<<"$pr")"
  { [ "$lines" -le "$AF_MERGE_LINES" ] && [ "$files" -le "$AF_MERGE_FILES" ]; } 2>/dev/null \
    || die "Not merged: $repo#$n changes $lines line(s) in $files file(s); here at most $AF_MERGE_LINES in $AF_MERGE_FILES. Read it and merge it on GitHub."
  bad="$(gh api "repos/$repo/pulls/$n/files?per_page=100" 2>/dev/null | jq -r '[.[] | .filename, (.previous_filename // empty)
    | select(test("(^|/)\\.github/|(^|/)\\.env|(^|/)(vercel\\.json|render\\.yaml|netlify\\.toml|fly\\.toml|railway\\.(json|toml))$"))] | first // ""')" \
    || die "The files of $repo#$n could not be read"
  [ -z "$bad" ] || die "Not merged: $repo#$n changes $bad (workflows, .env and deploy settings are for you to merge on GitHub)."
  v="$(ci_of "$repo" "$sha")"
  [ "$(jq -r .state <<<"$v")" = green ] || die "Not merged: the checks of $repo#$n are not green ($(jq -r '"\(.state): \(.reason)"' <<<"$v"))."
  if [ -n "$dry" ]; then echo "Would merge $repo#$n ($lines line(s) in $files file(s), checks green)."; return 0; fi
  freeze_check "$name"
  confirm_live "Merge $repo#$n ($lines line(s), checks green) into $base? If the build of $name is still failed, autofix then deploys it." "$yes" "deploys autofix merge $plat $name --pr $n" || return 1
  err=""
  for m in squash merge rebase; do
    err="$(gh api -X PUT "repos/$repo/pulls/$n/merge" -f "sha=$sha" -f "merge_method=$m" 2>&1 >/dev/null)" && break
    case "$err" in *"not allowed"*) ;; *) break ;; esac
  done
  [ -z "$err" ] || die "GitHub did not merge $repo#$n: $(printf '%s' "$err" | head -n 1 | cut -c1-200)"
  journal_add "$plat" "$name" other "Merged autofix PR $repo#$n at ${sha:0:7}" || true
  echo "Merged $repo#$n."
}
