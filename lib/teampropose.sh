# shellcheck shell=bash
# `deploys team init` and `deploys team propose`, sourced by lib/team.sh (kept apart for its size; docs/TEAM.md).

# team_init_json <owner/repo>: a deploy-center.json for one repo from this Mac's settings (repos, branches, health,
# window, approvals, ignored, groups), printed only. `team init` prints it, `team propose` checks it and proposes it.
team_init_json() {
  DEPLOYS_NO_GITHUB=1 team_effective | jq --arg r "$1" '
    [.projects | to_entries[] | select(.value.repo.value == $r)] as $mine
    | ($mine | map(.key)) as $names
    | {"$schema":"https://raw.githubusercontent.com/Pschmetzer/deploy-center/main/docs/deploy-center.schema.json", version:1,
       projects:($mine | map(select(.value.ignored.value != true) | {key, value:(.value
         | {platform:(.platform.value // (if .repo.from == "vercel-repos.json" then "vercel" else null end)),
            branch:(.branch.value // null), health:(.health.value // null), window:(.window.value // null | if type == "object" and has("deny") then null else . end),
            approvals:(if (.approvals.value // 0) > 0 then .approvals.value else null end)}
         | with_entries(select(.value != null)))}) | from_entries),
       ignored:($mine | map(select(.value.ignored.value == true) | .key)),
       groups:(.groups | with_entries(.value.value as $g | ($g | if type == "array" then . else (.order // .projects // []) end) as $m
         | select(($m | length) > 0 and ($m | all(. as $x | $names | index($x))))) | map_values(.value))}
    | if (.ignored | length) == 0 then del(.ignored) else . end
    | if (.groups | length) == 0 then del(.groups) else . end'
}

# team_propose <owner/repo> <yes>: the file `team init` prints, checked with team_validate; with yes=1 a draft pull
# request that adds it (a new branch, one new file: never a change to an existing file, never a merge).
team_propose() {
  local r="$1" yes="${2:-}" tmpf out branch base sha b64 url
  case "$r" in */*/*|*[!A-Za-z0-9._/-]*|"") die "Give the repo as owner/name";; */*) ;; *) die "Give the repo as owner/name";; esac
  tmpf="$(mktemp "${TMPDIR:-/tmp}/dc-team-XXXXXX")" || die "No temporary file"
  team_init_json "$r" > "$tmpf" 2>/dev/null || { rm -f "$tmpf"; die "Could not build a file for $r from this Mac's settings"; }
  if [ "$(jq -r '(.projects // {}) | length' "$tmpf" 2>/dev/null)" = 0 ]; then rm -f "$tmpf"; die "No project of $r is set up on this Mac, so there is nothing to propose (deploys team add $r first)"; fi
  out="$(team_validate "$tmpf" 2>&1)" || { printf '%s\n' "$out" | sed "s|$tmpf|deploy-center.json (proposal)|"; rm -f "$tmpf"; echo "Not proposed: fix the problems above first." >&2; return 1; }
  jq . "$tmpf"
  if [ "$yes" != 1 ]; then rm -f "$tmpf"; echo "Checked: ok. Nothing was written. To open a draft pull request that adds this file to $r: deploys team propose $r --yes" >&2; return 0; fi
  command -v gh >/dev/null 2>&1 || { rm -f "$tmpf"; die "gh is needed to open a pull request (gh auth login)"; }
  # An existing file is never replaced: the proposal is for a repo that has none yet.
  if gh api "repos/$r/contents/deploy-center.json" >/dev/null 2>&1 || gh api "repos/$r/contents/.deploy-center.json" >/dev/null 2>&1; then
    rm -f "$tmpf"; die "$r already has a deploy-center.json; change it by hand or in its own pull request"
  fi
  base="$(gh api "repos/$r" --jq .default_branch 2>/dev/null)" || { rm -f "$tmpf"; die "Cannot read $r with gh"; }
  sha="$(gh api "repos/$r/git/ref/heads/$base" --jq .object.sha 2>/dev/null)" || { rm -f "$tmpf"; die "Cannot read the branch $base of $r"; }
  branch="deploy-center/shared-config-$(date +%s)"
  gh api -X POST "repos/$r/git/refs" -f "ref=refs/heads/$branch" -f "sha=$sha" >/dev/null 2>&1 || { rm -f "$tmpf"; die "Cannot create the branch in $r (no write access?)"; }
  b64="$(jq . "$tmpf" | base64 | tr -d '\n')"; rm -f "$tmpf"
  gh api -X PUT "repos/$r/contents/deploy-center.json" -f "message=chore: add deploy-center.json (shared deploy rules)" -f "content=$b64" -f "branch=$branch" >/dev/null 2>&1 || die "Cannot add the file on $branch"
  url="$(gh api -X POST "repos/$r/pulls" -f "title=Add deploy-center.json (shared deploy rules)" -f "head=$branch" -f "base=$base" -F draft=true \
    -f "body=Proposed by deploys team propose from one Mac's settings: projects, branches, health checks, windows, approvals and groups. Read it, adjust it and merge it yourself; nothing deploys because of it. Docs: docs/TEAM.md" --jq .html_url 2>/dev/null)" || die "The file is on branch $branch, but the pull request could not be opened"
  echo "Draft pull request: $url"
}
