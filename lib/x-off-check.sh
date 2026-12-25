# shellcheck shell=bash
# lib/x-off-check.sh — `deploys off-check`: before auto-deploy goes off: is the host's own check (Vercel, Render, Netlify) a required
# one on the branch? With no build it never reports, and then no pull request can be merged.
#
#   deploys off-check [--repo <owner/repo>]... [--exit-zero] [--json]     exit 1 when such a check is required somewhere
#
# Branch protection and rulesets are read with gh; a repo whose rules this login cannot read is named, not taken for fine. Nothing
# is changed: take the check out in the repo's settings or with `deploys prs drop-check`. Sourced by deploys; uses
# prs_required_checks (lib/prsfix.sh), x_all_json, default_branch_of, die, die_usage, json.
# x-command: off-check | before turning auto-deploy off: is the host's own check required on the branch, so that no pull request could be merged any more (exit 1) | deploys off-check [--repo <owner/repo>]... [--exit-zero] [--json]

x_off_check_main() {
  local zero=0 repos="" all rows="" r br req why out usage="Usage: deploys off-check [--repo <owner/repo>]... [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/repo"; repos="$repos$2"$'\n'; shift ;;
      --exit-zero) zero=1 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys off-check reads the repos with gh: install it and run gh auth login"
  if [ -z "$repos" ]; then
    all="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    repos="$(jq -r '[.[] | .repo // empty | select(test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))] | unique_by(ascii_downcase)[]' <<<"$all")"
  fi
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    br="$(default_branch_of "$r" </dev/null)" || br=""; why=""; req=""
    if [ -z "$br" ]; then why="the default branch could not be read"
    # rules/branches answers for everyone who can read the repo; without it nothing is known.
    elif ! gh api "repos/$r/rules/branches/$br" >/dev/null 2>&1 </dev/null; then why="its branch rules could not be read"
    else req="$(prs_required_checks "$r" "$br")"; fi
    rows="$rows$(jq -nc --arg r "$r" --arg b "$br" --arg w "$why" --arg q "$req" '{repo:$r, branch:$b, unread:(if $w == "" then null else $w end),
      required:($q | split("\n") | map(select(length > 0))), traps:($q | split("\n") | map(select(test("vercel|render|netlify"; "i"))))}')"$'\n'
  done <<<"$repos"
  out="$(printf '%s' "$rows" | jq -sc '{repos:., traps:(map(select(.traps | length > 0)) | length), unread:(map(select(.unread)) | length)}')"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"
  else jq -r 'if (.repos | length) == 0 then "No project with a GitHub repo." else
      (.repos[] | if .unread then "?  \(.repo): \(.unread)" elif (.traps | length) > 0 then "!  \(.repo) (\(.branch)): required: \(.traps | join(", ")). Without a build it never reports and no pull request can be merged: take it out first (the repo settings, or deploys prs drop-check)" else "ok \(.repo) (\(.branch)): no check of a host is required" end) end' <<<"$out"; fi
  [ "$zero" = 1 ] || jq -e '.traps + .unread == 0' <<<"$out" >/dev/null
}
