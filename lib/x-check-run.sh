# shellcheck shell=bash
# lib/x-check-run.sh — `deploys check-run <project>`: a GitHub check run "Deploy Center: <project>" that says whether
# the merged work is live. Neutral on the branch head while commits wait ("Not live, 3 commits waiting"), green once
# they are live, also on the commits checked neutral before. Run it after merges and after deploys.
#
# Only a GitHub App may write check runs: run it with an app installation token in GH_TOKEN, or in GitHub Actions with
# its GITHUB_TOKEN and `permissions: checks: write` (a personal login gets 403; `deploys commit-status` works there).
# Without --yes it only says what it would set and calls GitHub for nothing; observer mode refuses --yes. A project whose
# live commit or branch head cannot be read gets no check at all. Running it twice changes nothing.
# Sourced by deploys; uses SELF, resolve, require_write, die, die_usage.
# x-command: check-run | a GitHub check run on the branch head: "not live, N commits waiting", green once live (only with --yes) | deploys check-run <project> [--name <name>] [--yes]

# check_run_set <repo> <sha> <name> <neutral|success> <title>: creates the check run, or updates the one of this name.
check_run_set() {
  local repo="$1" sha="$2" name="$3" concl="$4" title="$5" cur id
  cur="$(gh api -X GET "repos/$repo/commits/$sha/check-runs" -f "check_name=$name" -f filter=latest --jq '.check_runs[0] // empty | {id, conclusion, title: .output.title}' 2>/dev/null)" \
    || die "GitHub did not list the check runs of ${sha:0:7} of $repo (is gh logged in, and may its token read checks?)"
  if [ -n "$cur" ]; then
    [ "$(jq -r '"\(.conclusion) \(.title)"' <<<"$cur")" != "$concl $title" ] || return 0
    id="$(jq -r .id <<<"$cur")"
    set -- -X PATCH "repos/$repo/check-runs/$id"
  else
    set -- -X POST "repos/$repo/check-runs" -f "name=$name" -f "head_sha=$sha"
  fi
  gh api "$@" -f status=completed -f "conclusion=$concl" -f "output[title]=$title" \
    -f "output[summary]=$title. Written by deploys check-run." >/dev/null 2>&1 \
    || die "GitHub refused the check run on ${sha:0:7} of $repo. Only a GitHub App's token may write checks: in Actions add permissions: checks: write, elsewhere set GH_TOKEN to an installation token (or use deploys commit-status)."
}

x_check_run_main() {
  local usage="Usage: deploys check-run <project> [--name <name>] [--yes]" p="" name="" yes=0 j repo head live waiting n concl title old c
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --name) [ -n "${2:-}" ] || die_usage "--name takes a name"; name="$2"; shift ;;
      --yes) yes=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  resolve "$p"
  name="${name:-Deploy Center: $PNAME}"
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._:/\ -]{0,99}$ ]] || die_usage "Not a check name: $name"
  j="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null | jq -c --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // empty')" || j=""
  [ -n "$j" ] || die "$PNAME could not be read: no check run was written."
  [ -z "$(jq -r '.fetchError // empty' <<<"$j")" ] || die "The live deploy of $PNAME could not be read: no check run was written."
  repo="$(jq -r '.repo // empty' <<<"$j")"; head="$(jq -r '.headSha // empty' <<<"$j")"; live="$(jq -r '.lastSha // empty' <<<"$j")"
  [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "$PNAME has no known GitHub repository."
  [[ "$head" =~ ^[0-9a-f]{7,40}$ && "$live" =~ ^[0-9a-f]{7,40}$ ]] || die "The live commit or the branch head of $PNAME is not known: no check run was written."
  waiting="$(jq -r 'if (.changed // false) and ((.rootUntouched // false) | not) then "yes" elif .staged // false then "yes" else "no" end' <<<"$j")"
  n="$(jq -r '.pendingCommits // empty' <<<"$j")"
  if [ "$waiting" = yes ]; then
    concl=neutral
    case "$n" in 1) title="Not live, 1 commit waiting" ;; ''|*[!0-9]*|0) title="Not live, changes waiting" ;; *) title="Not live, $n commits waiting" ;; esac
  else
    concl=success; title="Live on $PLAT"
  fi
  if [ "$yes" != 1 ]; then
    echo "Would set the check \"$name\" on $repo at ${head:0:7}: $concl, \"$title\"."
    echo "Do it: deploys check-run $PNAME --yes"
    return 0
  fi
  require_write "check-run"
  command -v gh >/dev/null 2>&1 || die "check-run needs the GitHub CLI (gh)"
  for c in head live; do
    old="${!c}"
    [ "${#old}" = 40 ] || old="$(gh api "repos/$repo/commits/$old" --jq .sha 2>/dev/null)" || old=""
    [[ "$old" =~ ^[0-9a-f]{40}$ ]] || die "GitHub did not name the commit ${!c} of $repo"
    printf -v "$c" '%s' "$old"
  done
  check_run_set "$repo" "$head" "$name" "$concl" "$title"
  echo "Set \"$name\" on $repo at ${head:0:7}: $concl, \"$title\"."
  # What was waiting and is live now turns green: the live commit and up to 19 before it.
  for c in $(gh api "repos/$repo/commits?sha=$live&per_page=20" --jq '.[].sha' 2>/dev/null); do
    [[ "$c" =~ ^[0-9a-f]{40}$ ]] || continue
    [ "$c" != "$head" ] || continue
    old="$(gh api -X GET "repos/$repo/commits/$c/check-runs" -f "check_name=$name" -f filter=latest --jq '.check_runs[0].conclusion // empty' 2>/dev/null)" || continue
    [ "$old" = neutral ] || continue
    check_run_set "$repo" "$c" "$name" success "Live on $PLAT"
    echo "Live now: ${c:0:7}."
  done
}
