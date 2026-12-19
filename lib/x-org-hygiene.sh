# shellcheck shell=bash
# lib/x-org-hygiene.sh — `deploys org-hygiene`: how a GitHub organization is set up for safe deploys, as a score.
#
#   deploys org-hygiene [--org <name>]... [--json] [--min-score <n>]
#
# Without --org: the organizations that own the projects' repos (`deploys list`; a personal account is skipped). For
# each, gh reads the organization and counts its owners, members, members without two-factor sign-in and outside
# collaborators: counts only, never a name. What only an owner may read (the 2FA rule, members without 2FA, the base
# permission, outside collaborators) is "not known" for others and left out of the score.
#   2fa-required     two-factor sign-in is required for members                      30 points
#   2fa-members      no member is without two-factor sign-in                         20
#   base-permission  members get read access (or none) by default, not write/admin   20
#   owners           at most 3 owners                                                10
#   public-repos     members cannot create public repositories                       10
#   outside          no outside collaborators (each needs a reason)                  10
# The score is the share of points of the checks that could be read. The iPhone app scores the same way
# (ios/App/OrgHygiene.swift); both are tested against ios/Tests/fixtures/org-hygiene/cases.json. Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: org-hygiene | how each GitHub organization of the projects is set up: 2FA, base permission, owners, public repos, outside collaborators; a score (counts only) | deploys org-hygiene [--org <name>]... [--json] [--min-score <n>]

# The jq definition: an org's facts -> {org, score, checks:[{id, ok, points, detail}]}.
ORG_HYGIENE_JQ='def org_score:
  . as $o
  | [ {id:"2fa-required", points:30, ok:(if $o.twoFactorRequired == null then null else $o.twoFactorRequired end),
       detail:(if $o.twoFactorRequired == null then "not known (only an owner can read it)" elif $o.twoFactorRequired then "two-factor sign-in is required" else "two-factor sign-in is not required" end)},
      {id:"2fa-members", points:20, ok:(if $o.without2FA == null then null else $o.without2FA == 0 end),
       detail:(if $o.without2FA == null then "not known (only an owner can read it)" elif $o.without2FA == 0 then "every member signs in with two factors" else "\($o.without2FA) member(s) without two-factor sign-in" end)},
      {id:"base-permission", points:20, ok:(if $o.basePermission == null then null else (["read","none"] | index($o.basePermission)) != null end),
       detail:(if $o.basePermission == null then "not known (only an owner can read it)" else "members get \($o.basePermission) access to every repository by default" end)},
      {id:"owners", points:10, ok:(if $o.owners == null then null else $o.owners <= 3 end),
       detail:(if $o.owners == null then "not known" else "\($o.owners) owner(s)\(if $o.members != null then " of \($o.members) member(s)" else "" end)" end)},
      {id:"public-repos", points:10, ok:(if $o.publicReposByMembers == null then null else ($o.publicReposByMembers | not) end),
       detail:(if $o.publicReposByMembers == null then "not known (only an owner can read it)" elif $o.publicReposByMembers then "members can create public repositories" else "members cannot create public repositories" end)},
      {id:"outside", points:10, ok:(if $o.outside == null then null else $o.outside == 0 end),
       detail:(if $o.outside == null then "not known (only an owner can read it)" elif $o.outside == 0 then "no outside collaborators" else "\($o.outside) outside collaborator(s): does each still need access?" end)} ] as $c
  | ([$c[] | select(.ok != null) | .points] | add // 0) as $possible
  | ([$c[] | select(.ok == true) | .points] | add // 0) as $earned
  | {org:$o.org, score:(if $possible == 0 then null else ($earned * 100 / $possible | floor) end),
     failing:[$c[] | select(.ok == false) | .id], unknown:[$c[] | select(.ok == null) | .id], checks:$c};'

# org_hygiene_facts <org>: the facts gh can read, as {org, twoFactorRequired, ...}; counts null when not readable.
org_hygiene_facts() {
  local o="$1" info admins members no2fa outside
  info="$(gh api "orgs/$o" 2>/dev/null)" || info=""
  jq -e 'type == "object" and .login' >/dev/null 2>&1 <<<"$info" || { jq -nc --arg o "$o" '{org:$o, error:"not readable (no such organization, or no access)"}'; return 0; }
  # A list GitHub refuses (403: only owners) is not known, not empty.
  _oh_count() { local out; out="$(gh api --paginate "$1" 2>/dev/null)" || { echo null; return 0; }
    jq -s 'if length > 0 and all(.[]; type == "array") then map(length) | add else null end' <<<"$out" 2>/dev/null || echo null; }
  admins="$(_oh_count "orgs/$o/members?role=admin&per_page=100")"; members="$(_oh_count "orgs/$o/members?per_page=100")"
  no2fa="$(_oh_count "orgs/$o/members?filter=2fa_disabled&per_page=100")"; outside="$(_oh_count "orgs/$o/outside_collaborators?per_page=100")"
  jq -c --arg o "$o" --argjson a "${admins:-null}" --argjson m "${members:-null}" --argjson n "${no2fa:-null}" --argjson x "${outside:-null}" '
    {org:$o, twoFactorRequired:.two_factor_requirement_enabled, basePermission:.default_repository_permission,
     publicReposByMembers:.members_can_create_public_repositories, owners:$a, members:$m, without2FA:$n, outside:$x}' <<<"$info"
}

x_org_hygiene_main() {
  local orgs="" min="" o facts rows="" r rc=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --org) [ -n "${2:-}" ] || die_usage "--org takes an organization name"; orgs="$orgs $2"; shift ;;
      --min-score) min="${2:-}"; shift ;;
      *) die_usage "Usage: deploys org-hygiene [--org <name>]... [--json] [--min-score <n>]" ;;
    esac
    shift
  done
  case "$min" in *[!0-9]*) die_usage "--min-score takes a number from 0 to 100" ;; esac
  command -v gh >/dev/null 2>&1 || die "org-hygiene reads GitHub with the gh CLI: install it and run gh auth login"
  if [ -z "$orgs" ]; then
    orgs="$(all_json 2>/dev/null | jq -r '.[].repo // empty | split("/")[0]' 2>/dev/null | sort -u | tr '\n' ' ')"
    # A personal account is no organization: only owners GitHub answers as one.
    local keep=""; for o in $orgs; do gh api "orgs/$o" --jq .login >/dev/null 2>&1 && keep="$keep $o"; done; orgs="$keep"
    [ -n "$orgs" ] || die "No GitHub organization owns a project's repo here. Name one: deploys org-hygiene --org <name>"
  fi
  for o in $orgs; do
    case "$o" in *[!A-Za-z0-9-]*) die_usage "\"$o\" is no organization name" ;; esac
    facts="$(org_hygiene_facts "$o")"; rows="$rows$facts"$'\n'
  done
  r="$(printf '%s' "$rows" | jq -cs "$ORG_HYGIENE_JQ"'map(if .error then {org, error, score:null, failing:[], unknown:[], checks:[]} else (org_score + {facts:.}) end)')" || die "the organizations could not be scored"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"
  else
    jq -r '.[] | if .error then "\(.org): \(.error)" else
      "\(.org): score \(.score // "not known")\(if (.unknown | length) > 0 then " (\(.unknown | length) check(s) not readable)" else "" end)",
      (.checks[] | "  \(if .ok == true then "ok  " elif .ok == false then "FIX " else "?   " end)\(.id)\(" " * ([16 - (.id | length), 1] | max))\(.detail)") end' <<<"$r"
    echo "Counts only, no names. Reads only: nothing was changed."
  fi
  if [ -n "$min" ] && [ "$(jq --argjson m "$min" '[.[] | select(.score != null and .score < $m)] | length' <<<"$r")" -gt 0 ]; then rc=1; fi
  return "$rc"
}
