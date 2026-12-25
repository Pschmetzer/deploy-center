# shellcheck shell=bash
# lib/x-identity.sh — `deploys identity`: who you are for the team file (deploy-center.json), as the iPhone app reads it
# (ios/App/Roles.swift; both are checked against ios/Tests/fixtures/identity/cases.json).
#
#   deploys identity [whoami] [--file f] [--login l] [--teams "@org/a,@org/b"] [--json]
#                               your GitHub login, its teams (gh api user/teams, kept an hour), the role they give
#                               ("roles"), whether you may deploy from a phone ("phoneUsers") and go past a rule on
#                               purpose ("breakGlassTeams"); --login/--teams answer for someone else without asking GitHub
#   deploys identity of <vercel user> [--file f]
#                               the GitHub login behind a Vercel user name ("identities")
#   deploys identity map [--file f]
#                               reads journal lines (JSON) and adds byGithub where "by" is a Vercel user name listed
#   deploys team whoami         the same as `deploys identity whoami`
#
# The roles come from the GitHub teams, which a company's directory sync (SCIM) maintains at GitHub: Deploy Center
# only reads them. Without "roles" everyone is a deployer, as before; with it, whoever matches nothing is a viewer, and
# a login whose teams cannot be read (gh without read:org) gets only the role of the login itself.
# With "breakGlassTeams", `--force` on a deploy (lib/team.sh) works only for an admin or a member of those teams.
# Reads only. Sourced by deploys; uses CONFIG_DIR, TEAM_CACHE, team_me, team_sources, die, die_usage, json.
# x-command: identity | who you are for deploy-center.json: GitHub login, teams, the role they give, phone and break-glass rights; Vercel user to GitHub login | deploys identity [whoami] [--file f] [--login l] [--teams list] [--json] | of <vercel user> | map

# The checks of `deploys team validate` for the keys above, put into TEAM_VALIDATE (lib/team.sh) where it says so.
IDENTITY_VALIDATE='
  (select(has("identities")) | .identities | if type != "object" then "identities: must be an object" else to_entries[] | "identities.\(.key)" as $at
     | (.key | select(test("^[A-Za-z0-9][A-Za-z0-9-]{0,38}$") | not) | "\($at): must be a GitHub login"),
       (.value | if type != "object" then "\($at): must be an object" else unknown(["vercel","renderDomain","displayName"]; "\($at).") end) end),
  (select(has("roles")) | .roles | if type != "object" then "roles: must be an object" else to_entries[]
     | (select(.key | test("^(@[A-Za-z0-9-]+/[A-Za-z0-9_-]+|[A-Za-z0-9][A-Za-z0-9-]{0,38})$") | not) | "roles.\(.key): an @org/team or a login"),
       (select(.value | IN("viewer","deployer","admin") | not) | "roles.\(.key): viewer, deployer or admin") end),
  (select(has("phoneUsers")) | .phoneUsers | list("phoneUsers"; select(type != "string" or (test("^[A-Za-z0-9][A-Za-z0-9-]{0,38}$") | not)) | "phoneUsers: \(.) is no GitHub login")),
  (select(has("breakGlassTeams")) | .breakGlassTeams | list("breakGlassTeams"; select(type != "string" or (test("^@[A-Za-z0-9-]+/[A-Za-z0-9_-]+$") | not)) | "breakGlassTeams: \(.) is no @org/team")),
  (select(has("requireSignedCommits")) | select(.requireSignedCommits | type != "boolean") | "requireSignedCommits: true or false"),
  (select(has("allowedWebhookHosts")) | .allowedWebhookHosts | list("allowedWebhookHosts"; select(type != "string" or (test("^[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$") | not)) | "allowedWebhookHosts: \(.) is no host name")),
'
_mark='  # people: identities, roles, phoneUsers, breakGlassTeams, requireSignedCommits, allowedWebhookHosts (lib/x-identity.sh)'
# Cut and join: bash 3.2 keeps the quotes of a quoted ${v/a/b} replacement as text.
case "${TEAM_VALIDATE:-}" in *"$_mark"*)
  # What follows is cut by length: ${v#*"$mark"} tries every start in the 13,000 characters again (180 ms at each start of deploys).
  _p="${TEAM_VALIDATE%%"$_mark"*}"; TEAM_VALIDATE="$_p$IDENTITY_VALIDATE${TEAM_VALIDATE:$((${#_p} + ${#_mark}))}" ;; esac
unset _mark _p

# The role from a login and its teams ($login, $teams: a list or null when not readable). Shared by the tests.
IDENTITY_ROLE_JQ='
def rank: if . == "admin" then 2 elif . == "deployer" then 1 else 0 end;
def lower_keys: with_entries(.key |= ascii_downcase);
def role_of($file; $login; $teams):
  ($file.roles // {} | lower_keys | map_values(ascii_downcase)) as $r
  | if ($r | length) == 0 then {role:"deployer", source:null}
    else
      ([($r[$login | ascii_downcase] // empty | {role:., source:$login})]
       + (if $teams == null then [] else [$teams[] | ascii_downcase] | sort | map(. as $t | $r[$t] // empty | {role:., source:$t}) end))
      | reduce .[] as $c (null; if . == null or ($c.role | rank) > (.role | rank) then $c else . end)
      | (. // {role:"viewer", source:null})
    end;
def phone_ok($file; $login): if $file.phoneUsers == null then true else ($file.phoneUsers | map(ascii_downcase) | index($login | ascii_downcase)) != null end;
def break_glass($file; $role; $teams):
  if $role == "admin" then true
  elif (($file.breakGlassTeams // []) | length) == 0 then $role == "deployer"
  elif $teams == null then false
  else ([$teams[] | ascii_downcase] - [($file.breakGlassTeams // [])[] | ascii_downcase] | length) < ($teams | length) end;
def github_for($file; $vercel): [($file.identities // {}) | to_entries[] | select((.value.vercel // "" | ascii_downcase) == ($vercel | ascii_downcase)) | .key][0];
'

# identity_file [<file>]: the team file as one JSON line: the one named, else ./deploy-center.json, else the shared
# files of the remembered repos (team_sources), joined: later files add to earlier ones. Empty object when none.
identity_file() {
  local f="${1:-}"
  if [ -n "$f" ]; then [ -f "$f" ] || die_usage "no such file: $f"; jq -c . "$f" 2>/dev/null || die "$f is not JSON"; return; fi
  if [ -f deploy-center.json ]; then jq -c . deploy-center.json 2>/dev/null || die "deploy-center.json is not JSON"; return; fi
  if [ -f .deploy-center.json ]; then jq -c . .deploy-center.json 2>/dev/null || die ".deploy-center.json is not JSON"; return; fi
  if declare -F team_sources >/dev/null 2>&1; then
    team_sources 2>/dev/null | jq -c 'reduce (.[] | .config // empty | select(type == "object")) as $c ({}; . * $c)' 2>/dev/null || echo '{}'
  else echo '{}'; fi
}

# identity_policy_files: the team files for the deploy gates (breakGlassTeams, requireSignedCommits, requireTicket,
# cooldown) as [{repo, config}], never joined: each gate takes the strictest, so one file cannot switch off another's rule.
# Only the shared files of the remembered repos, never ./deploy-center.json of the current folder, which a checkout of
# the code to deploy could carry. Empty list when none.
identity_policy_files() {
  if declare -F team_sources >/dev/null 2>&1; then
    team_sources 2>/dev/null | jq -c '[.[] | select(.config | type == "object") | {repo, config}]' 2>/dev/null || echo '[]'
  else echo '[]'; fi
}

# identity_teams <login>: the login's teams as a JSON list of "@org/slug", kept an hour; null when gh cannot read them.
identity_teams() {
  local login="$1" f t
  f="${TEAM_CACHE:-$CONFIG_DIR/team-cache}/teams-$(printf '%s' "$login" | tr -c 'A-Za-z0-9-' '_')"
  if [ -s "$f" ] && [ $(( $(date +%s) - $(mtime "$f" 2>/dev/null || echo 0) )) -lt 3600 ]; then cat "$f"; return; fi
  if [ -z "${DEPLOYS_NO_GITHUB:-}" ] && command -v gh >/dev/null 2>&1 \
     && t="$(gh api 'user/teams?per_page=100' 2>/dev/null | jq -c '[.[] | "@\(.organization.login)/\(.slug)" | ascii_downcase] | sort' 2>/dev/null)" && [ -n "$t" ]; then
    mkdir -p "$(dirname "$f")" 2>/dev/null && printf '%s\n' "$t" > "$f" 2>/dev/null
    echo "$t"; return
  fi
  echo null
}

# team_members <@org/slug>: the logins of a GitHub team (child teams included) as a lowercased JSON list, kept an hour,
# for "observers" and "approverGroups". Fails when gh cannot read them: the caller stays closed, an older list never counts.
team_members() {
  local t="$1" f m
  [[ "$t" =~ ^@[A-Za-z0-9-]+/[A-Za-z0-9_-]+$ ]] || return 1
  t="$(printf '%s' "${t#@}" | tr '[:upper:]' '[:lower:]')"
  f="${TEAM_CACHE:-$CONFIG_DIR/team-cache}/members-$(printf '%s' "$t" | tr '/' '.')"
  if [ -s "$f" ] && [ $(( $(date +%s) - $(mtime "$f" 2>/dev/null || echo 0) )) -lt 3600 ]; then cat "$f"; return 0; fi
  [ -z "${DEPLOYS_NO_GITHUB:-}" ] && command -v gh >/dev/null 2>&1 || return 1
  m="$(gh api --paginate "orgs/${t%/*}/teams/${t#*/}/members?per_page=100" --jq '.[].login' 2>/dev/null)" || return 1
  m="$(printf '%s' "$m" | jq -Rsc 'split("\n") | map(select(. != "") | ascii_downcase)')" || return 1
  mkdir -p "$(dirname "$f")" 2>/dev/null && printf '%s\n' "$m" > "$f" 2>/dev/null
  echo "$m"
}

# team_members_map: team names on stdin, one a line → {"@org/slug": [logins], or null when not readable}.
team_members_map() {
  local t m out='{}'
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    m="$(team_members "$t")" || m=null
    out="$(jq -c --arg t "$t" --argjson m "$m" '.[$t | ascii_downcase] = $m' <<< "$out")"
  done
  echo "$out"
}

# identity_answer <file JSON> <login> <teams JSON or null>: {login, displayName, teams, role, source, phone, breakGlass, projects}. Pure.
identity_answer() {
  jq -nc --argjson file "$1" --arg login "$2" --argjson teams "$3" "$IDENTITY_ROLE_JQ"'
    role_of($file; $login; $teams) as $e
    | {login:$login, displayName:(($file.identities // {}) | to_entries | map(select(.key | ascii_downcase == ($login | ascii_downcase))) | .[0].value.displayName // null),
       teams:$teams, role:$e.role, source:$e.source,
       teamsUnreadable:($teams == null and (($file.roles // {}) | length) > 0),
       phone:phone_ok($file; $login), breakGlass:break_glass($file; $e.role; $teams),
       projects:(([($file.observers // [])[] | if type == "object" then .login else . end | ascii_downcase]) as $o
         # A team in "observers": the login is in it, or its teams are not known (closed).
         | (($o | index($login | ascii_downcase)) != null or any($o[] | select(startswith("@")); . as $t | $teams == null or ([$teams[] | ascii_downcase] | index($t)) != null)) as $obs
         | ($file.projects // {}) | keys | map({name:., role:(if $obs then "viewer" else $e.role end)}))}'
}

identity_whoami() {
  local file="" login="" teams="" f
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --file) file="${2:-}"; shift ;;
      --login) login="${2:-}"; shift ;;
      --teams) teams="${2:-}"; [ -n "$teams" ] || teams=","; shift ;;
      *) die_usage "Usage: deploys identity [whoami] [--file f] [--login l] [--teams \"@org/a,@org/b\"] [--json]" ;;
    esac
    shift
  done
  case "$login" in *[!A-Za-z0-9-]*) die_usage "\"$login\" is no GitHub login" ;; esac
  f="$(identity_file "$file")"
  [ -n "$login" ] || login="$(team_me 2>/dev/null)"
  [ -n "$login" ] || die "gh cannot tell who you are: run gh auth login, or name one with --login"
  if [ -n "$teams" ]; then teams="$(printf '%s' "$teams" | jq -Rc 'split(",") | map(gsub("^ +| +$"; "") | ascii_downcase | select(. != "")) | sort')"
  else teams="$(identity_teams "$login")"; fi
  local a; a="$(identity_answer "$f" "$login" "$teams")" || die "the team file could not be read"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$a"; return; fi
  jq -r '
    "GitHub login: \(.login)\(if .displayName then " (\(.displayName))" else "" end)",
    "Teams:        \(if .teams == null then "not readable (gh needs the read:org scope)" elif (.teams | length) == 0 then "none" else (.teams | join(", ")) end)",
    "Role:         \(.role)\(if .source then " (from \(.source))" else "" end)\(if .teamsUnreadable then "; team roles could not be checked" else "" end)",
    "From a phone: \(if .phone then "may deploy" else "may look only (not in phoneUsers)" end)",
    "Break glass:  \(if .breakGlass then "may force past a freeze or missing approvals" else "may not force" end)",
    (if (.projects | length) > 0 then "Per project:", (.projects[] | "  \(.name): \(.role)") else empty end)' <<<"$a"
  # What the role allows, from the table the app and the docs share (a packaged CLI may come without it).
  local table="${DEPLOYS_DIR:-}/docs/roles.json" role; role="$(jq -r .role <<<"$a")"
  [ ! -f "$table" ] || jq -r --arg r "$role" '"May:          " + ([.actions[] | select(.[$r] == true) | .action] | join(", "))' "$table"
  echo "Read only. Roles come from your GitHub teams; your directory sync keeps them, Deploy Center only reads."
}

# identity_gate <login> <project> <owner/repo> <sha or branch>: team_gate's call for breakGlassTeams and signed commits.
identity_gate() {
  if [ -n "${DEPLOYS_FORCE_REASON:-}" ] && [ -n "$1" ]; then identity_force_ok "$1" "$3"; fi
  identity_signed_ok "$2" "$3" "$4"
}

# identity_force_ok <login> [<owner/repo>]: called by team_gate before --force counts. The list in the file of the repo
# that is deployed speaks; without one, the login must pass every file that has breakGlassTeams (with that file's roles).
# Refuses (exit 1 with the reason) when the login is no admin and in none of the teams.
identity_force_ok() {
  local files teams need
  files="$(identity_policy_files | jq -c --arg r "${2:-}" '[.[] | select((.config.breakGlassTeams // []) | length > 0)]
    | . as $all | [$all[] | select((.repo // "" | ascii_downcase) == ($r | ascii_downcase))] | if length > 0 then . else $all end')"
  [ "$files" != "[]" ] || return 0
  teams="$(identity_teams "$1")"
  need="$(jq -r --arg login "$1" --argjson teams "$teams" "$IDENTITY_ROLE_JQ"'
    [.[] | .config as $f | select(break_glass($f; role_of($f; $login; $teams).role; $teams) | not) | $f.breakGlassTeams]
    | if length == 0 then "ok" else .[0] | join(", ") end' <<<"$files")"
  [ "$need" = ok ] && return 0
  die "--force is only for an admin or a member of $need (breakGlassTeams in deploy-center.json); $1 is neither. Nothing was started."
}

# identity_signed_ok <project> <owner/repo> <sha or branch>: with "requireSignedCommits" in any team file, the commit to
# deploy must be verified on GitHub; called by team_gate. Not readable is not "signed": the deploy stops (--force goes past it).
identity_signed_ok() {
  [ "$(identity_policy_files 2>/dev/null | jq -r 'any(.[]; .config.requireSignedCommits | tostring == "true")' 2>/dev/null)" = true ] || return 0
  [ -z "${DEPLOYS_FORCE_REASON:-}" ] || return 0
  [ -n "$2" ] || die "$1: deploy-center.json requires signed commits, but no GitHub repo is known for it"
  local v; v="$(gh api "repos/$2/commits/${3:-main}" --jq '.commit.verification.verified' 2>/dev/null | head -n 1)"
  [ "$v" = true ] && return 0
  if [ "$v" = false ]; then die "$1: the commit to deploy (${3:0:12}) is not signed, and deploy-center.json requires signed commits. Nothing was started."; fi
  die "$1: deploy-center.json requires signed commits, and GitHub could not be read to check (${3:0:12}). Nothing was started."
}

x_identity_main() {
  local sub="${1:-whoami}" file="" name=""
  case "$sub" in --*) sub=whoami ;; *) [ "$#" -eq 0 ] || shift ;; esac
  case "$sub" in
    whoami) identity_whoami "$@" ;;
    of)
      name="${1:-}"; shift || true
      [ -n "$name" ] || die_usage "Usage: deploys identity of <vercel user> [--file f]"
      [ "${1:-}" != --file ] || file="${2:-}"
      local g; g="$(jq -rn --argjson file "$(identity_file "$file")" --arg v "$name" "$IDENTITY_ROLE_JQ"'github_for($file; $v) // empty')"
      [ -n "$g" ] || { echo "$name: not listed in identities" >&2; return 1; }
      echo "$g" ;;
    map)
      [ "${1:-}" != --file ] || file="${2:-}"
      jq -c --argjson file "$(identity_file "$file")" "$IDENTITY_ROLE_JQ"'
        if (.by // "") != "" then (github_for($file; .by)) as $g | if $g != null and $g != .by then . + {byGithub:$g} else . end else . end' ;;
    *) die_usage "Usage: deploys identity [whoami] [--file f] [--login l] [--teams list] [--json] | of <vercel user> | map" ;;
  esac
}
