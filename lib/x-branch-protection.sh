# shellcheck shell=bash
# lib/x-branch-protection.sh — `deploys branch-protection`: is the branch you deploy from protected?
#
#   deploys branch-protection [--repo <owner/repo>]... [--exit-zero] [--json]
#
# For each project's GitHub repo (or each --repo), the default branch is read with gh: classic branch protection and
# the rulesets that apply to it (GitHub's rules endpoint, readable without admin rights). Per repo: protected or not,
# whether a pull request is required, whether status checks are required, and whether force pushes and deletion are
# blocked. "Unprotected" (anyone who can push can force-push or delete the branch production deploys from) is a
# problem; a protected branch without a required pull request or status check is a note. Where only an admin may read
# the classic settings, the answer is "unknown" rather than a guess. Unprotected first; exit 1 on an unprotected one
# (--exit-zero: 0 all the same). Reads only: nothing is changed on GitHub.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: branch-protection | is the default branch of each project's repo protected (pull request, checks, force push)? | deploys branch-protection [--repo <owner/repo>]... [--exit-zero] [--json]

# bpr_repo <owner/repo>: {repo, default, private, branchProtected, branchChecks, rules, classic}; nothing when the repo
# cannot be read.
bpr_repo() {
  local r="$1" info def e br rules classic=null err
  info="$(gh api "repos/$r" --jq '{default: .default_branch, private: (.private // false)}' 2>/dev/null)" || return 0
  def="$(jq -r '.default // empty' <<<"$info" 2>/dev/null)"
  [ -n "$def" ] || return 0
  e="$(jq -rn --arg s "$def" '$s | @uri')"
  br="$(gh api "repos/$r/branches/$e" --jq '{protected: (.protected // false), checks: ((.protection.required_status_checks.contexts // []) | length)}' 2>/dev/null)" || return 0   # an API error is not "unprotected"
  [ -n "$br" ] || return 0
  err="$(mktemp)"
  if ! rules="$(gh api "repos/$r/rules/branches/$e" --jq '[.[]?.type] | unique' 2>"$err")"; then
    # no rulesets on this plan (or none at all) is an answer; anything else leaves an unprotected branch unknown
    if [ "$(jq -r .protected <<<"$br")" != true ] && ! grep -qE 'Upgrade to|HTTP 404' "$err"; then rm -f "$err"; return 0; fi
    rules="[]"
  fi
  rm -f "$err"
  [ -n "$rules" ] || rules="[]"
  if [ "$(jq -r .protected <<<"$br")" = true ]; then
    classic="$(gh api "repos/$r/branches/$e/protection" --jq '{pullRequest: (.required_pull_request_reviews != null), statusChecks: (.required_status_checks != null), forcePush: (.allow_force_pushes.enabled // false), deletion: (.allow_deletions.enabled // false)}' 2>/dev/null)" || classic=null
    [ -n "$classic" ] || classic=null
  fi
  jq -c --arg r "$r" --argjson br "$br" --argjson rules "$rules" --argjson c "$classic" \
    '{repo: $r, default, private, branchProtected: $br.protected, branchChecks: $br.checks, rules: $rules, classic: $c}' <<<"$info"
}

# bpr_from <rows: [{repo, projects, default, private, branchProtected, branchChecks, rules, classic}|{repo, projects,
# unreadable:true}]>: the report. Pure.
bpr_from() {
  jq -c '
    [ .[] | select(.unreadable | not)
      | (.rules | index("pull_request") != null) as $rpr
      | (.rules | index("required_status_checks") != null) as $rsc
      | (.branchProtected or (.rules | length) > 0) as $prot
      | {repo, projects, default, private, protected: $prot,
         pullRequest: (if $rpr then true elif .classic != null then .classic.pullRequest elif .branchProtected then null else false end),
         statusChecks: (if $rsc or .branchChecks > 0 then true elif .classic != null then .classic.statusChecks elif .branchProtected then null else false end),
         forcePushBlocked: (if .rules | index("non_fast_forward") != null then true elif .branchProtected | not then false elif .classic != null then .classic.forcePush | not else null end),
         deletionBlocked: (if .rules | index("deletion") != null then true elif .branchProtected | not then false elif .classic != null then .classic.deletion | not else null end)}
      | . + {state: (if .protected | not then "unprotected" elif .pullRequest == true and .statusChecks == true then "ok" else "partial" end),
             notes: (if .protected | not then [] else [
               if .pullRequest == false then "no pull request required" elif .pullRequest == null then "pull request rule unknown (only an admin can read it)" else empty end,
               if .statusChecks == false then "no status check required" elif .statusChecks == null then "status checks unknown (only an admin can read them)" else empty end,
               if .forcePushBlocked == false then "force pushes allowed" elif .forcePushBlocked == null then "force push rule unknown (only an admin can read it)" else empty end,
               if .deletionBlocked == false then "the branch can be deleted" elif .deletionBlocked == null then "deletion rule unknown (only an admin can read it)" else empty end] end)} ] as $repos
    | {repos: ($repos | sort_by([(if .state == "unprotected" then 0 elif .state == "partial" then 1 else 2 end), .repo])),
       unprotected: ([$repos[] | select(.state == "unprotected")] | length),
       partial: ([$repos[] | select(.state == "partial")] | length),
       unreadable: [.[] | select(.unreadable) | .repo]}' <<<"$1"
}

bpr_print() {
  jq -r 'if (.repos | length) == 0 then "No GitHub repo to check." else
    "Default branches of the repos, unprotected first:",
    (.repos[] | "  \(.repo)  \(.default)  " + (if .state == "unprotected" then "UNPROTECTED" elif .state == "ok" then "protected: pull request and checks required" else "protected" end)
        + (if (.projects | length) > 0 then "  (\(.projects | join(", ")))" else "" end),
      (.notes[] | "    note  \(.)"),
      (if .state == "unprotected" then "    https://\(env.GITHUB_WEB_HOST // "github.com")/\(.repo)/settings/branches" + (if .private then "  (on a free plan, private repos cannot protect branches)" else "" end) else empty end)) end,
    (if (.unreadable | length) > 0 then "Not readable: \(.unreadable | join(", "))" else empty end),
    (if .unprotected > 0 then "Protect the branch production deploys from (a branch rule or ruleset on GitHub). Nothing was changed here." else empty end)' <<<"$1"
}

x_branch_protection_main() {
  local zero=0 repos="" all rows="[]" r ps res out usage="Usage: deploys branch-protection [--repo <owner/repo>]... [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/repo"; repos="$repos$2 "; shift ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys branch-protection reads the repos with gh: install it and run gh auth login"
  if [ -n "$repos" ]; then
    all="$(tr ' ' '\n' <<<"$repos" | jq -Rnc '[inputs | select(length > 0) | {repo: ., projects: []}] | unique_by(.repo | ascii_downcase)')"
  else
    all="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    all="$(jq -c '[map(select((.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))) | group_by(.repo | ascii_downcase)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}]' <<<"$all")"
  fi
  while IFS=$'\x1f' read -r r ps; do
    [ -n "$r" ] || continue
    res="$(bpr_repo "$r")"
    if [ -z "$res" ]; then
      rows="$(jq -c --arg r "$r" --argjson ps "$ps" '. + [{repo: $r, projects: $ps, unreadable: true}]' <<<"$rows")"
    else
      rows="$(jq -c --argjson x "$res" --argjson ps "$ps" '. + [$x + {projects: $ps}]' <<<"$rows")"
    fi
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$all")
  out="$(bpr_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else bpr_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq '.unprotected + (.unreadable | length)' <<<"$out")" = 0 ] || return 1
}
