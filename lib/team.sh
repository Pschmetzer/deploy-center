# shellcheck shell=bash
# Team mode for `deploys`, without a server: a shared config in each repo, observers, and the two-person rule. Sourced by
# `deploys` (it needs CONFIG_DIR, REPOS, die and mtime from there). See docs/TEAM.md. Nothing here starts a build; it only
# decides whether one may start.
#
# The shared file is deploy-center.json (or .deploy-center.json) at a repo root, on the default branch, read with `gh api
# .../contents` and kept for ten minutes in $CONFIG_DIR/team-cache. Merge order, lowest first: what the platform says <
# the repo file's defaults < the repo file's entry for the project < this Mac's files (vercel-repos.json, ignored.json,
# window.json, overrides.json). Two values this Mac can only tighten, never loosen: `approvals` (a local number counts
# only when it is higher) and `observers` (all lists are joined). --force is the way past a missing approval, and it is
# journaled.

TEAM_CACHE="$CONFIG_DIR/team-cache"
TEAM_TTL="${DEPLOYS_TEAM_TTL:-600}"; case "$TEAM_TTL" in ''|*[!0-9]*) TEAM_TTL=600 ;; esac   # "10m" is not seconds
TEAM_REPOS="$CONFIG_DIR/team-repos"
TEAM_OVERRIDES="$CONFIG_DIR/overrides.json"
TEAM_JOURNAL="$CONFIG_DIR/team-journal.jsonl"
# The stricter rules (blockOnCriticalAlerts, requireStaging, maxDeploysPerDay …): lib/teampolicy.sh.
# shellcheck source=lib/teampolicy.sh
. "${BASH_SOURCE[0]%/*}/teampolicy.sh"

# Reads one repo's shared file into the cache. Runs under xargs, so it uses nothing but its
# arguments: <owner/repo> <cache dir> <ttl seconds> [cache-only].
# The cache holds the file ({config}), "no file here" ({none}, after a 404 on both names), or a
# file that is not a JSON object ({error}). A network error or a rate limit is not cached: the
# old copy stays (and reads as stale), or a .err note says why there is none.
# Asked with the ETag of the last answer (lib/ghcache.sh), so an unchanged file costs no API budget.
team_get() {  # team_get <cache dir> <path>: like `gh api <path>`
  if declare -F gh_etag >/dev/null && mkdir -p "$1/etag" 2>/dev/null; then DEPLOYS_ETAG_DIR="$1/etag" gh_etag "$2"
  else gh api "$2"; fi
}
team_fetch_one() {
  local repo="$1" dir="$2" ttl="$3" only="${4:-}" f now age p out err raw
  f="$dir/$(cache_name "$repo").json"; now="$(date +%s)"
  if [ -f "$f" ]; then
    age=$(( now - $(mtime "$f") ))
    [ "$age" -lt "$ttl" ] && return 0
  fi
  [ -z "$only" ] || return 0
  type -P gh >/dev/null 2>&1 || return 0
  err="$(mktemp)"
  for p in deploy-center.json .deploy-center.json; do
    if out="$(team_get "$dir" "repos/$repo/contents/$p" 2>"$err")"; then
      # Over 1 MB the contents API sends no "content" (encoding "none"): the file is asked again as raw text
      # (the raw media type goes up to 100 MB) and put in as base64, so the parse below stays the same.
      if [ "$(printf '%s' "$out" | jq -r '((.content // "") == "") and ((.size // 0) > 0)' 2>/dev/null)" = true ]; then
        if raw="$(gh api -H 'Accept: application/vnd.github.raw+json' "repos/$repo/contents/$p" 2>"$err")"; then
          out="$(printf '%s' "$out" | jq -c --arg c "$(printf '%s' "$raw" | base64 | tr -d '\n')" '.content = $c')"
        fi
      fi
      printf '%s' "$out" | jq -c --arg r "$repo" --arg p "$p" --argjson now "$now" '
          {repo:$r, path:$p, sha:(.sha // null), fetchedAt:$now}
          + ((try (.content // "" | gsub("\\s"; "") | @base64d | fromjson) catch null) as $c
             | if ($c | type) == "object" then {config:$c} else {error:"\($p) is not a JSON object"} end)' \
        > "$f.$$" 2>/dev/null && mv "$f.$$" "$f" && rm -f "$f.err"
      rm -f "$f.$$" "$err"; return 0
    fi
    grep -q 'HTTP 404' "$err" || break
    : > "$err"
    # One listing of the root says whether the other name is there, and proves the repo can be read:
    # two requests for a repo without the file instead of three.
    if [ "$p" = deploy-center.json ] && out="$(team_get "$dir" "repos/$repo/contents" 2>/dev/null)" \
       && printf '%s' "$out" | jq -e 'type == "array" and (any(.[]; .name == ".deploy-center.json") | not)' >/dev/null 2>&1; then
      printf '{"repo":"%s","none":true,"fetchedAt":%s}\n' "$repo" "$now" > "$f"; rm -f "$f.err" "$err"; return 0
    fi
  done
  if [ -s "$err" ]; then
    # Why there is no file, in words (the .err note is shown by `deploys team list`): a rate limit, no access, or a
    # repo that is gone are different things to do something about. Not cached: the next read asks again.
    if grep -qiE 'rate limit|secondary rate|HTTP 429' "$err"; then echo "GitHub's rate limit is reached; try again later" > "$f.err"
    elif grep -qE 'HTTP 40[13]|Bad credentials|auth login' "$err"; then echo "no access to the repo (HTTP 401/403): gh auth login, or ask for access" > "$f.err"
    else grep -v '^[[:space:]]*$' "$err" | tail -n 1 | cut -c1-200 > "$f.err"; fi
  elif ! gh api "repos/$repo" >/dev/null 2>&1; then
    # GitHub answers 404 for a private repo the token cannot see, too: that is no proof the file is absent, and
    # "none" would drop approvals and the observer list without a word. Not cached: the next read asks again.
    echo "the repo cannot be read (HTTP 404): wrong name, or no access with this token" > "$f.err"
  else
    printf '{"repo":"%s","none":true,"fetchedAt":%s}\n' "$repo" "$now" > "$f"; rm -f "$f.err"
  fi
  rm -f "$err"
}
par_fn team_fetch_one team_get cache_name cache_name_v

# The repos whose shared file counts here: every remembered Vercel repo, the repos added with
# `deploys team add`, and any given as arguments (a Render service's repo, for one deploy).
team_repo_named() {
  { jq -r '.[] | select(.org and .repo) | "\(.org)/\(.repo)"' "$REPOS" 2>/dev/null || true
    cat "$TEAM_REPOS" 2>/dev/null || true
    jq -r '.projects // {} | .[] | .repo // empty' "$TEAM_OVERRIDES" 2>/dev/null || true
    printf '%s\n' "$@"
  } | { grep . || true; } | sort -u
}
# owner/name only, and never "." or ".." as a part: the name goes into an API path and a file name.
TEAM_REPO_RE='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
team_repo_list() {
  team_repo_named "$@" | { grep -E "$TEAM_REPO_RE" || true; } | { grep -Ev '(^|/)\.{1,2}(/|$)' || true; }
}
# The named repos whose shared file is not read (a GitLab path, a typo): a note, not an error, because a GitLab
# repo is a normal thing to have. `team refresh` says it; the config's sources (the app) leave it out.
team_repo_skipped() {
  team_repo_named "$@" | awk -v re="$TEAM_REPO_RE" '$0 !~ re || /(^|\/)\.\.?(\/|$)/' \
    | jq -Rc --argjson now "$(date +%s)" '{repo:., fetchedAt:$now, note:"not a GitHub owner/name: a shared file is read from GitHub only"}'
}
# Only this user may write the cache: what is in it sets approvals and observers.
team_cache_dir() {
  [ -d "$TEAM_CACHE" ] || (umask 077; mkdir -p "$TEAM_CACHE")
  if [ -n "$(find "$TEAM_CACHE" -maxdepth 0 \( -perm -0020 -o -perm -0002 \) 2>/dev/null)" ]; then
    echo "Warning: others could write $TEAM_CACHE (the cached team files); it is now yours only. Read them again: deploys team refresh" >&2
  fi
  chmod 700 "$TEAM_CACHE" 2>/dev/null || true
}

# The shared files of those repos, as a JSON array. DEPLOYS_NO_GITHUB (or no gh) reads the
# cache only; DEPLOYS_TEAM_REFRESH=1 reads GitHub again whatever the cache's age.
team_sources() {
  local only="" ttl="$TEAM_TTL" list r f
  team_cache_dir
  [ -z "${DEPLOYS_NO_GITHUB:-}" ] || only=1
  [ "${DEPLOYS_TEAM_REFRESH:-}" != 1 ] || ttl=0
  list="$(team_repo_list "$@")"
  if [ -n "$list" ]; then
    printf '%s\n' "$list" | tr '\n' '\000' | xargs_par -0 -r -P "$(parallel_limit 8)" -n 1 bash -c 'team_fetch_one "$4" "$1" "$2" "$3"' _ "$TEAM_CACHE" "$ttl" "$only" 2>/dev/null || true
  fi
  {
    while IFS= read -r r; do
      [ -n "$r" ] || continue
      f="$TEAM_CACHE/$(cache_name "$r").json"
      if [ -s "$f" ]; then cat "$f"; echo
      elif [ -s "$f.err" ]; then jq -nc --arg r "$r" --rawfile e "$f.err" '{repo:$r, error:("could not read: " + ($e | rtrimstr("\n")))}'; fi
    done <<< "$list"
    team_repo_skipped "$@"
  } | jq -s --argjson now "$(date +%s)" --argjson ttl "$TEAM_TTL" \
    'map(. + {stale:(((.fetchedAt // 0) + $ttl) < $now)})'
}

# The GitHub login of whoever runs this, kept for an hour. Empty when gh cannot tell.
team_me() {
  local f="$TEAM_CACHE/me"; team_cache_dir
  # Per gh login: after `gh auth switch` (which rewrites gh's hosts.yml) or with another GH_TOKEN, the old name must not
  # count. Without asking gh: a hash of the token variables (never the token itself), and the age of hosts.yml.
  # shasum (macOS), else sha256sum, else cksum (minimal Linux images): never one file for all logins.
  local key hosts; key="$(printf '%s' "${GH_TOKEN:-}${GITHUB_TOKEN:-}" \
    | { if command -v shasum >/dev/null 2>&1; then shasum; elif command -v sha256sum >/dev/null 2>&1; then sha256sum; else cksum; fi; } 2>/dev/null \
    | tr -d ' ' | cut -c1-12)" || key=""
  [ -z "$key" ] || f="$TEAM_CACHE/me-$key"
  hosts="${GH_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/gh}/hosts.yml"
  if [ -s "$f" ] && [ $(( $(date +%s) - $(mtime "$f") )) -lt 3600 ] && ! [ "$hosts" -nt "$f" ]; then cat "$f"; return; fi
  if [ -z "${DEPLOYS_NO_GITHUB:-}" ] && type -P gh >/dev/null 2>&1; then
    local me; me="$(gh api user --jq .login 2>/dev/null | head -n 1)"
    if [ -n "$me" ]; then printf '%s' "$me" > "$f"; echo "$me"; return; fi
  fi
  cat "$f" 2>/dev/null || true
}

# Who runs this, for the journal ("who deployed what"): DEPLOYS_BY (a CI job sets the actor), else the GitHub login
# team_me keeps (read from its cache: no network while a line is written), else the account on this computer.
# Prints "unknown" when that is no plain name.
journal_by() {
  local b="${DEPLOYS_BY:-}" f best=""
  if [ -z "$b" ]; then
    for f in "$TEAM_CACHE"/me "$TEAM_CACHE"/me-*; do
      [ -s "$f" ] || continue
      if [ -z "$best" ] || [ "$f" -nt "$best" ]; then best="$f"; fi
    done
    [ -z "$best" ] || b="$(head -n 1 "$best")"
  fi
  [ -n "$b" ] || b="${USER:-$(id -un 2>/dev/null)}"
  # One line of letters, digits and . _ @ + - or a space, starting with a letter or digit, at most 64 characters.
  # Anything else is written as "unknown": every line says who, even when that cannot be told.
  case "$b" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9._@+\ -]*) printf unknown; return 0 ;; esac
  [ "${#b}" -le 64 ] || { printf unknown; return 0; }
  printf '%s' "$b"
}

# Where a start came from, for the journal (`source`): DEPLOYS_SOURCE (mcp, vscode, raycast, action, gh or a word of
# your own script), one short word in lower case; nothing when unset or anything else.
journal_source() {
  case "${DEPLOYS_SOURCE:-}" in ''|[!a-z]*|*[!a-z0-9-]*) return 0 ;; esac
  [ "${#DEPLOYS_SOURCE}" -le 32 ] || return 0
  printf '%s' "$DEPLOYS_SOURCE"
}

# docs/deploy-center.schema.json, checked here (no schema library): one line per problem.
# shellcheck source=lib/teamlinks.sh
. "${BASH_SOURCE[0]%/*}/teamlinks.sh"   # team_link_jq (the links and severities of the file) and team_link
# shellcheck source=lib/teaminvite.sh
. "${BASH_SOURCE[0]%/*}/teaminvite.sh"  # team_invite (deploys team invite)
TEAM_VALIDATE='
def unknown($ok; $at): keys[] | select(. as $k | $ok | index([$k]) | not) | "\($at)\(.): unknown key";'"$(team_link_jq)"'
def int($min; $max; $at): if type == "number" and floor == . and . >= $min and . <= $max then empty else "\($at): must be a whole number from \($min) to \($max)" end;
def path($at): if type == "string" and startswith("/") then empty else "\($at): must be a path that starts with /" end;
def str($at): if type == "string" and . != "" then empty else "\($at): must be a text" end;
def list($at; f): if type == "array" then .[] | f else "\($at): must be a list" end;
def one_or_list: if type == "array" then .[] else . end;
def time($at): if type == "string" and test("^([01][0-9]|2[0-3]):[0-5][0-9]$") then empty else "\($at): must be HH:MM" end;
def window($at): one_or_list | if type != "object" then "\($at): must be an object or a list of objects" else
    unknown(["days","from","to","tz","dates"]; "\($at)."),
    (select(has("days")) | .days | list("\($at).days"; select(IN("mon","tue","wed","thu","fri","sat","sun") | not) | "\($at).days: \(.) is not mon, tue, wed, thu, fri, sat or sun")),
    (select(has("from")) | .from | time("\($at).from")), (select(has("to")) | .to | time("\($at).to")) end;
def freeze($at): one_or_list | if type != "object" then "\($at): must be an object or a list of objects" else
    unknown(["from","to","reason","tz"]; "\($at)."),
    (("from","to") as $k | .[$k] | select((type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}([ T]([01][0-9]|2[0-3]):[0-5][0-9])?$")) | not)
      | "\($at).\($k): needed, as YYYY-MM-DD or YYYY-MM-DD HH:MM") end;
# "iphone": what the iPhone app may do (ios/App/TeamRules.swift); deploys on a Mac do not read it.
def iphone($at): if type != "object" then "\($at): must be an object" else
    unknown(["allowDeploy","hours","allowRollback","biometricsOnly","maxBulk","breakGlassPerDay","approvals"]; "\($at)."),
    (select(has("approvals")) | .approvals | int(0; 10; "\($at).approvals")),
    (("allowDeploy","allowRollback","biometricsOnly") as $k | select(has($k)) | select(.[$k] | type != "boolean") | "\($at).\($k): true or false"),
    (select(has("maxBulk")) | .maxBulk | int(1; 100; "\($at).maxBulk")), (select(has("breakGlassPerDay")) | .breakGlassPerDay | int(0; 10; "\($at).breakGlassPerDay")),
    (select(has("hours")) | .hours | window("\($at).hours")) end;
'"$TEAM_POLICY_VALIDATE"'
def common($at):
    (select(has("approvals")) | .approvals | int(0; 10; "\($at)approvals")),
    (select(has("approvalsByDay")) | .approvalsByDay | if type != "object" then "\($at)approvalsByDay: must be an object" else
      unknown(["mon","tue","wed","thu","fri","sat","sun","tz"]; "\($at)approvalsByDay."), (select(has("tz")) | .tz | str("\($at)approvalsByDay.tz")),
      (to_entries[] | select(.key != "tz") | .key as $k | .value | int(0; 10; "\($at)approvalsByDay.\($k)")) end),
    (select(has("iphone")) | .iphone | iphone("\($at)iphone")),
    (select(has("blockOnChangesRequested")) | select(.blockOnChangesRequested | type != "boolean") | "\($at)blockOnChangesRequested: true or false"),
    (select(has("dismissStale")) | select(.dismissStale | type != "boolean") | "\($at)dismissStale: true or false"),
    (select(has("approvalComment")) | select(.approvalComment | type != "boolean") | "\($at)approvalComment: true or false"),
    (select(has("membersOnly")) | select(.membersOnly | type != "boolean") | "\($at)membersOnly: true or false"),
    (select(has("approvalsValidHours")) | .approvalsValidHours | int(1; 1000000; "\($at)approvalsValidHours")),
    (select(has("approvalsFromGroups")) | .approvalsFromGroups | int(0; 10; "\($at)approvalsFromGroups")),
    (select(has("requireRollbackPlan")) | .requireRollbackPlan | if type == "boolean" then empty else int(1; 3650; "\($at)requireRollbackPlan") end),
    (select(has("health")) | .health | path("\($at)health")),
    (select(has("window")) | .window | window("\($at)window")),
    (select(has("freeze")) | .freeze | freeze("\($at)freeze")),
    links($at),
    pol($at);
if type != "object" then "the file must be a JSON object" else
  unknown(["$schema","version","approvals","approvalsByDay","approvalsValidHours","approvalsFromGroups","approverGroups","health","window","freeze","projects","ignored","groups","observers","releaseTrain","iphone","blockOnChangesRequested","dismissStale","approvalComment","membersOnly","requireRollbackPlan","previewPolicy","rollbackPolicy","bulkPolicy","requireTicket","cooldownMinutes","exceptions","identities","roles","phoneUsers","breakGlassTeams","requireSignedCommits","allowedWebhookHosts","changeNoteTemplate","runbookUrl","monitoringUrl","dashboardUrl","incidentUrl","contactUrl","severities"] + '"$TEAM_POLICY_KEYS"'; ""), severities,
  (select(has("version") and .version != 1) | "version: only 1 exists"),
  # approverGroups: {"dev": ["login", …], "ops": […]}, logins only (a GitHub team is not read here).
  (select(has("approverGroups")) | .approverGroups | if type != "object" then "approverGroups: must be an object" else to_entries[] | .key as $g | .value
     | list("approverGroups.\($g)"; select((type == "string" and test("^[A-Za-z0-9-]+$")) | not) | "approverGroups.\($g): \(tojson) is not a GitHub login") end),
  # One person, one group: someone in two groups would cover both alone (approvalsFromGroups asks for different people).
  (select(has("approverGroups") and (.approverGroups | type) == "object") | [.approverGroups | to_entries[] | .key as $g | (.value | if type == "array" then .[] else empty end) | strings | {l:ascii_downcase, g:$g}]
     | group_by(.l)[] | select(length > 1) | "approverGroups: \(.[0].l) is in \(map(.g) | sort | join(" and ")); a person belongs to one group"),
  (select(has("changeNoteTemplate")) | .changeNoteTemplate | if type == "string" and length > 0 and (utf8bytelength <= 4096) then empty else "changeNoteTemplate: a text of at most 4096 bytes" end),
  common(""),
  (select(has("projects")) | .projects | if type != "object" then "projects: must be an object" else to_entries[] | "projects.\(.key)." as $at | .value
     | if type != "object" then "projects.\($at[9:-1]): must be an object" else
       unknown(["platform","repo","branch","health","window","freeze","approvals","approvalsByDay","approvalsValidHours","approvalsFromGroups","ignored","checks","iphone","blockOnChangesRequested","dismissStale","approvalComment","membersOnly","requireRollbackPlan","freezeExempt","previewPolicy","rollbackPolicy","bulkPolicy","requireTicket","cooldownMinutes","runbookUrl","monitoringUrl","dashboardUrl","incidentUrl","contactUrl"] + '"$TEAM_POLICY_KEYS"'; $at),
       common($at),
       (select(has("freezeExempt")) | select(.freezeExempt | type != "boolean") | "\($at)freezeExempt: true or false"),
       (select(has("platform")) | select(.platform | IN("vercel","render") | not) | "\($at)platform: vercel or render"),
       (select(has("repo")) | select((.repo | type == "string" and test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")) | not) | "\($at)repo: must be owner/name"),
       (select(has("branch")) | .branch | str("\($at)branch")),
       (select(has("ignored")) | select(.ignored | type != "boolean") | "\($at)ignored: true or false"),
       (select(has("checks")) | .checks | list("\($at)checks"; if type == "string" then path("\($at)checks")
          elif type == "object" then unknown(["path","expect"]; "\($at)checks."), (.path | path("\($at)checks.path")),
            (select(has("expect")) | select((.expect | type == "string" and test("^([1-5][0-9][0-9]|[1-5]xx)$")) | not) | "\($at)checks.expect: a status like \"200\" or \"2xx\"")
          else "\($at)checks: a path, or {path, expect}" end)) end end),
  (select(has("ignored")) | .ignored | list("ignored"; str("ignored"))),
  (select(has("groups")) | .groups | if type != "object" then "groups: must be an object" else to_entries[] | "groups.\(.key)" as $at | .value
     | if type == "array" then .[] | str($at)
       elif type == "object" then unknown(["order","checks","stopOnFail"]; "\($at)."), (.order | list("\($at).order"; str("\($at).order")))
       else "\($at): a list of projects, or {order, checks, stopOnFail}" end end),
  (select(has("observers")) | .observers | list("observers"; if type == "string" then empty
     elif type == "object" and (.login | type) == "string" then unknown(["login","until"]; "observers.")
     else "observers: a GitHub login, or {login, until}" end)),
  # people: identities, roles, phoneUsers, breakGlassTeams, requireSignedCommits, allowedWebhookHosts (lib/x-identity.sh)
  (select(has("releaseTrain")) | .releaseTrain | if type != "object" then "releaseTrain: must be an object" else
     unknown(["days","at","tz","projects"]; "releaseTrain."),
     (.days | if type == "array" and length > 0 then .[] | select(IN("mon","tue","wed","thu","fri","sat","sun") | not) | "releaseTrain.days: \(.) is not mon, tue, wed, thu, fri, sat or sun"
       else "releaseTrain.days: needed, a list of days" end),
     (.at | time("releaseTrain.at")),
     (select(has("tz")) | .tz | str("releaseTrain.tz")),
     (select(has("projects")) | .projects | list("releaseTrain.projects"; str("releaseTrain.projects"))) end)
end'

# team_validate <file>: the problems of a deploy-center.json, before it is committed. Exit 1 when there are any.
team_validate() {
  local f="$1" out
  [ -f "$f" ] || die "No file $f"
  out="$(jq -r "$TEAM_VALIDATE" "$f" 2>&1)" || die "$f is not valid JSON: $(printf '%s' "$out" | head -n 1)"
  if [ -z "$out" ]; then echo "$f: ok"; return 0; fi
  printf '%s\n' "$out" | sed "s|^|$f: |"
  return 1
}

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

# team_doctor: every remembered repo, asked anew: who you are, whether the file can be read and what is wrong in it.
team_doctor() {
  local me src r out bad=0
  me="$(team_me)"; if [ "${json:-0}" = 1 ] && declare -F team_doctor_json >/dev/null; then team_doctor_json "$me"; return; fi   # lib/x-policy.sh
  if [ -n "$me" ]; then echo "GitHub: signed in as $me"; else echo "GitHub: gh cannot tell who you are (gh auth login)"; bad=1; fi
  src="$(DEPLOYS_TEAM_REFRESH=1 team_sources)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    if [ "$(jq -r 'has("config")' <<< "$r")" = true ]; then
      out="$(jq -c .config <<< "$r" | jq -r "$TEAM_VALIDATE" 2>/dev/null)" || out="the file could not be checked"
      if [ -z "$out" ]; then jq -r '"\(.repo): \(.path) ok"' <<< "$r"
      else bad=1; printf '%s\n' "$out" | sed "s|^|$(jq -r '"\(.repo): \(.path): "' <<< "$r")|"; fi; ! declare -F policy_doctor_lines >/dev/null || policy_doctor_lines "$r"   # lib/x-policy.sh
    # A name that is not read (a GitLab path) is no problem of the setup.
    elif [ "$(jq -r '(.error // "") | . != "" and (startswith("not a GitHub owner/name") | not)' <<< "$r")" = true ]; then bad=1; jq -r '"\(.repo): \(.error)"' <<< "$r"
    else jq -r '"\(.repo): \(.note // .error // "no deploy-center.json")"' <<< "$r"; fi
  done < <(jq -c '.[]' <<< "$src")
  return "$bad"
}

# The merge itself. Every value comes with where it came from: {value, from}.
TEAM_MERGE='
def cf: [$files[] | select(.config)];
def src: "\(.repo):\(.path)";
def userrepo($n): ($ov.projects[$n].repo // null) // ($repos[$n] | if . != null and .org and .repo then "\(.org)/\(.repo)" else null end);
def named($n): [cf[] | select(((.config.projects // {})[$n] != null) or ((.config.ignored // []) | index($n)))];
# The file that speaks for a project: the one in the repo it deploys from, else the first naming it.
def fileof($n):
  (userrepo($n) // (named($n)[0] | if . then ((.config.projects // {})[$n].repo // .repo) else null end) // ($extra[$n].repo // null)) as $r
  | ([cf[] | select(.repo == $r)][0]) // named($n)[0] // null;
def keep: with_entries(select(.key as $k | (["repo","branch","health","checks","window","approvals","approvalsByDay","approvalsFromGroups","ignored","platform","freeze","approvalsValidHours","blockOnChangesRequested","iphone","dismissStale","approvalComment","membersOnly","requireRollbackPlan","freezeExempt","runbookUrl","monitoringUrl","dashboardUrl","incidentUrl","contactUrl"] + '"$TEAM_POLICY_KEYS"') | index($k)));
def layers($n): fileof($n) as $f | [
  ($extra[$n] // null | if . then {from:"platform", v:(keep | with_entries(select(.value != null)))} else empty end),
  # freezeExempt: true in the entry of a project lifts the top freeze of the same file for it (others still hold).
  (if $f then {from:($f | src), v:($f.config | ({window, approvals, approvalsByDay, approvalsValidHours, approvalsFromGroups, approverGroups, health, freeze, blockOnChangesRequested, iphone, dismissStale, approvalComment, membersOnly, requireRollbackPlan, runbookUrl, monitoringUrl, dashboardUrl, incidentUrl, contactUrl} + with_entries(select(.key as $k | '"$TEAM_POLICY_KEYS"' | index($k)))) | with_entries(select(.value != null))
      | if (($f.config.projects // {})[$n].freezeExempt // false) == true then del(.freeze) else . end
      | with_entries(select(.value != null)))} else empty end),
  (if $f then {from:($f | src), v:(
      (if (($f.config.ignored // []) | index($n)) then {ignored:true} else {} end)
      + (if ($f.config.projects // {})[$n] then {repo:$f.repo} + ($f.config.projects[$n] | keep) else {} end))} else empty end),
  ($repos[$n] | if . != null and .repo then {from:"vercel-repos.json", v:({repo:"\(.org)/\(.repo)"} + (if .ref then {branch:.ref} else {} end))} else empty end),
  (if ($ign | index($n)) then {from:"ignored.json", v:{ignored:true}} else empty end),
  (if $win != null then {from:"window.json", v:{window:$win}} else empty end),
  ($ov | ({window, approvals, approvalsByDay, approvalsValidHours, approvalsFromGroups, health, freeze, blockOnChangesRequested, iphone, dismissStale, approvalComment, membersOnly, requireRollbackPlan} + with_entries(select(.key as $k | '"$TEAM_POLICY_KEYS"' | index($k)))) | with_entries(select(.value != null)) | if length > 0 then {from:"overrides.json", v:.} else empty end),
  (($ov.projects // {})[$n] // null | if . then {from:"overrides.json", v:keep} else empty end)];
def userfile: . as $f | ["vercel-repos.json","ignored.json","window.json","overrides.json"] | index($f);
def resolve($n):
  reduce (layers($n)[]) as $l ({approvals:{value:0, from:"default"}, ignored:{value:false, from:"default"}};
    reduce ($l.v | to_entries[]) as $e (.;
      # A freeze (a closed span of days) adds up from every layer: no file and no Mac can lift another one.
      if $e.key == "freeze" then
        .freeze = {value:((.freeze.value // []) + [($e.value | if type == "array" then .[] else . end) | select(type == "object") | . + {source:$l.from}]),
                   from:(if .freeze then "\(.freeze.from), \($l.from)" else $l.from end)}
      elif $e.key == "approvalsValidHours" and ($l.from | userfile) and .approvalsValidHours != null then
        # This Mac can only shorten how long an approval counts, never lengthen it.
        (if ((.approvalsValidHours.value | type) != "number") or (($e.value | type) == "number" and $e.value < .approvalsValidHours.value)
         then .approvalsValidHours = {value:$e.value, from:$l.from} else . end)
      elif $e.key == "dismissStale" and ($l.from | userfile) then
        # This Mac can only turn it on, never off.
        (if $e.value == true then .dismissStale = {value:true, from:$l.from} else . end)
      elif $e.key == "freezeExempt" and ($l.from | userfile) then .
      elif $e.key == "requireRollbackPlan" and ($l.from | userfile) then
        # This Mac can only tighten it: turn it on, or ask for a younger rollback target.
        (.requireRollbackPlan.value // false) as $c
        | (if $e.value == false or $e.value == null then .
           elif $c == false or $c == null or ($c == true and ($e.value | type) == "number")
             or (($c | type) == "number" and ($e.value | type) == "number" and $e.value < $c)
           then .requireRollbackPlan = {value:$e.value, from:$l.from} else . end)
      elif $e.key == "membersOnly" and ($l.from | userfile) then
        # This Mac can only turn it on, never off.
        (if $e.value == true then .membersOnly = {value:true, from:$l.from} else . end)
      elif $e.key == "approvalComment" and ($l.from | userfile) then
        # This Mac can only turn it on, never off.
        (if $e.value == true then .approvalComment = {value:true, from:$l.from} else . end)
      elif $e.key == "quietDays" then
        # A quiet day is a freeze of that whole day: it adds up like one, and no layer lifts another one.
        .quietDays = {value:((.quietDays.value // []) + ($e.value | if type == "array" then . else [] end) | unique), from:$l.from}
        | .freeze = {value:((.freeze.value // []) + [($e.value | if type == "array" then .[] else empty end) | select(type == "string")
                      | {from:., to:., reason:"quiet day", source:$l.from}]),
                     from:(if .freeze then "\(.freeze.from), \($l.from)" else $l.from end)}
      elif ($e.key | IN("hotfixApprovals","production")) and ($l.from | userfile) then .
      elif ($e.key | IN("blockOnCriticalAlerts","requireGreenMain","requireNoOpenIncident","lockWhileBuilding","requireStaging","requireCodeOwner")) and ($l.from | userfile) then
        # This Mac can only turn these on, never off.
        (if $e.value != false and $e.value != null then .[$e.key] = {value:$e.value, from:$l.from} else . end)
      elif $e.key == "blockOnChangesRequested" and ($l.from | userfile) then
        # This Mac can only turn it on, never off.
        (if $e.value == true then .blockOnChangesRequested = {value:true, from:$l.from} else . end)
      elif $e.key == "iphone" then
        # As the iPhone app reads it (ios/App/TeamRules.swift): each key of a project replaces the top one, one by one.
        # This Mac can only tighten: turn phone deploys or rollbacks off, ask for biometrics, never the reverse or the hours.
        (if ($e.value | type) != "object" then .
         elif ($l.from | userfile) then ($e.value | {allowDeploy:(if .allowDeploy == false then false else null end), allowRollback:(if .allowRollback == false then false else null end), biometricsOnly:(if .biometricsOnly == true then true else null end), approvals:(if (.approvals | type) == "number" and .approvals > 0 then .approvals else null end)} | with_entries(select(.value != null))) as $t | (if ($t | length) > 0 then .iphone = {value:((.iphone.value // {}) + $t), from:$l.from} else . end)
         else .iphone = {value:((.iphone.value // {}) + ($e.value | {allowDeploy, hours, allowRollback, biometricsOnly, maxBulk, breakGlassPerDay, approvals} | with_entries(select(.value != null)))),
                         from:(if .iphone then "\(.iphone.from), \($l.from)" else $l.from end)} end)
      elif $e.key == "approvalsByDay" and ($l.from | userfile) then
        # This Mac can only raise a day, never lower one or move the time zone.
        (.approvalsByDay.value // {}) as $c
        | ([$e.value | objects | to_entries[] | select(.key != "tz" and (.value | type) == "number" and .value > ($c[.key] // 0))] | from_entries) as $up
        | (if ($up | length) > 0 then .approvalsByDay = {value:($c + $up), from:$l.from} else . end)
      elif $e.key == "approvalsFromGroups" and ($l.from | userfile) then
        # This Mac can only raise it (approverGroups come from the team file alone).
        (if (($e.value // 0) > (.approvalsFromGroups.value // 0)) then .approvalsFromGroups = {value:$e.value, from:$l.from} else . end)
      elif $e.key == "approverGroups" and ($l.from | userfile) then .
      elif $e.key == "approvals" and ($l.from | userfile) then
        # This Mac can only tighten it: a lower number here does not count (--force is for that).
        (if (($e.value // 0) > .approvals.value) then .approvals = {value:$e.value, from:$l.from} else . end)
      else .[$e.key] = {value:$e.value, from:$l.from} end));
([cf[] | (.config.projects // {} | keys[]), (.config.ignored // [])[]] + ($repos | keys) + ($ign)
   + (($ov.projects // {}) | keys) + ($extra | keys) | unique) as $names
# FEA-053: an observer is a login, or {"login":…, "until":"2026-12-31"} that counts until that day
# ends (UTC; a full ISO time counts to the second). A date that cannot be read keeps it counting.
| def obs: if type == "string" then .
    elif type == "object" and (.login | type) == "string" then
      (if .until == null then .login
       else ((.until | tostring) as $u | (try (if ($u | test("T")) then ($u | sub("\\.[0-9]+"; "") | fromdateiso8601) else ($u + "T23:59:59Z" | fromdateiso8601) end) catch 1e12)) as $end
            | if $end > now then .login else empty end end)
    else empty end;
  (reduce ((cf[] as $f | ($f.config.observers // [])[] | obs | {login:., from:($f | src)}),
           (($ov.observers // [])[] | obs | {login:., from:"overrides.json"})) as $o
     ({}; if .[$o.login] then . else .[$o.login] = $o.from end)) as $obs
| ($obs | to_entries | map(select((.key | ascii_downcase) == ($me | ascii_downcase))) | .[0].value // null) as $meObs
| {me:(if $me == "" then null else $me end),
   # The highest format version of the files read (lib/teampolicy.sh refuses one it does not know).
   version:{value:([cf[] | .config.version | numbers] | max // 1), from:"deploy-center.json"},
    # source: env, file or team, for the app (the from text is for people and may change).
    readonly:(if $ro != "" then {value:true, from:$ro, source:(if ($ro | startswith("DEPLOYS_READONLY")) then "env" else "file" end)}
              elif $meObs then {value:true, from:"observers in \($meObs)", source:"team"}
              # Fail closed: with an observers list and no login, nobody can tell whether you are on it.
              elif $me == "" and ($obs | length) > 0 then {value:true, from:"observers listed, and gh cannot tell who you are (gh auth login)", source:"team"}
              else {value:false, from:"default", source:null} end),
   observers:{value:($obs | keys), from:$obs},
   groups:(reduce ((cf[] as $f | ($f.config.groups // {}) | to_entries[] | {k:.key, v:.value, from:($f | src)}),
                   (($ov.groups // {}) | to_entries[] | {k:.key, v:.value, from:"overrides.json"})) as $g
             ({}; .[$g.k] = {value:$g.v, from:$g.from})),
   projects:(reduce $names[] as $n ({}; .[$n] = resolve($n))),
   sources:[$files[] | select(.note | not) | {repo, path:(.path // null), sha:(.sha // null), fetchedAt:(.fetchedAt // null),
                        found:(.config != null), stale, error:(.error // null)}],
   configDir:$dir}'

# The effective config as JSON. Arguments: extra "name=owner/repo@branch@platform" entries for
# projects this Mac knows only from the platform (a Render service), for one deploy.
# One merge per process: repos_json, team_ignored, team_group and the rest each asked for the whole merge again. Most of
# them run in $(...), where a variable set inside is lost, so the first plain call (no extra projects) writes it to
# team-cache/eff.<pid> ($$ is the same in every subshell, a child process has its own), with the environment it was made
# in as the first line; a call in another environment merges anew. Writing team or readonly config calls
# team_eff_forget; deploys removes the file on exit, and leftovers go after an hour.
# The pid alone is not enough: a later run may get the same pid and find an old file. The token
# is made once per process (subshells share it, a child process makes its own).
TEAM_EFF_TOKEN="$$.$RANDOM.${EPOCHSECONDS:-$(date +%s)}"   # EPOCHSECONDS (bash 5): no date process
team_eff_file() { echo "$TEAM_CACHE/eff.$TEAM_EFF_TOKEN"; }
team_eff_key() { printf '%s|%s|%s|%s' "${DEPLOYS_NO_GITHUB:-}" "${DEPLOYS_TEAM_REFRESH:-}" "${DEPLOYS_READONLY-unset}" "$CONFIG_DIR"; }
team_eff_forget() { rm -f "$(team_eff_file)"; }
team_effective() {
  local f k out rc=0
  if [ $# = 0 ]; then
    f="$(team_eff_file)"; k="$(team_eff_key)"
    if [ -s "$f" ] && [ "$(head -n 1 "$f")" = "$k" ]; then tail -n +2 "$f"; return 0; fi
    out="$(team_merge)" || rc=$?
    if [ "$rc" = 0 ] && [ -n "$out" ] && mkdir -p "$TEAM_CACHE" 2>/dev/null; then
      find "$TEAM_CACHE" -name 'eff.*' -mmin +60 -exec rm -f {} + 2>/dev/null || true
      local t="$f.$RANDOM.t"; printf '%s\n%s\n' "$k" "$out" > "$t" 2>/dev/null && mv -f "$t" "$f" 2>/dev/null || rm -f "$t"
    fi
    [ -z "$out" ] || printf '%s\n' "$out"
    return "$rc"
  fi
  team_merge "$@"
}
team_merge() {
  local extra='{}' e n rest repos=()
  for e in "$@"; do
    n="${e%%=*}"; rest="${e#*=}"
    extra="$(jq -c --arg n "$n" --arg r "${rest%%@*}" --arg rest "$rest" \
      '($rest | split("@")) as $p | .[$n] = {repo:(if $r == "" then null else $r end), branch:($p[1] // null | if . == "" then null else . end), platform:($p[2] // null)}' <<< "$extra")"
    [ -z "${rest%%@*}" ] || repos+=("${rest%%@*}")
  done
  local files ign='[]' win=null ov='{}'
  files="$(team_sources ${repos[@]+"${repos[@]}"})"
  [ -s "$CONFIG_DIR/ignored.json" ] && ign="$(jq -c 'if type == "array" then . else [] end' "$CONFIG_DIR/ignored.json" 2>/dev/null || echo '[]')"
  [ -s "$CONFIG_DIR/window.json" ] && win="$(jq -c . "$CONFIG_DIR/window.json" 2>/dev/null || echo null)"
  [ -s "$TEAM_OVERRIDES" ] && ov="$(jq -c 'if type == "object" then . else {} end' "$TEAM_OVERRIDES" 2>/dev/null || echo '{}')"
  jq -n --argjson files "$files" --slurpfile repos "$REPOS" --argjson ign "$ign" --argjson win "$win" \
    --argjson ov "$ov" --argjson extra "$extra" --arg ro "$(readonly_from)" --arg me "$(team_me)" \
    --arg dir "$CONFIG_DIR" '$repos[0] as $repos | '"$TEAM_MERGE"
}

# vercel-repos.json as the commands read it: the remembered repos, and below them the projects a
# shared file maps (so a new teammate can deploy without disconnecting anything first).
team_repos_json() {
  team_effective | jq --slurpfile r "$REPOS" '(.projects | to_entries
      | map(select(.value.repo.value and ((.value.platform.value // "vercel") == "vercel"))
            | {key, value:({org:(.value.repo.value | split("/")[0]), repo:(.value.repo.value | split("/")[1]),
                            ref:(.value.branch.value // "main"), shared:.value.repo.from})})
      | from_entries) + $r[0]'
}

# Names the effective config leaves out of `changed` and `deploy-changed`.
team_ignored() { team_effective | jq -c '[.projects | to_entries[] | select(.value.ignored.value == true) | .key]'; }

# Observer by the shared lists (cache only, no network): prints where it comes from, or nothing.
# With an observers list and no login known yet, gh is asked once who you are (team_me keeps it).
team_observer_from() {
  local r f='select(.readonly.value and (.readonly.from | startswith("observers"))) | .readonly.from'
  r="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null | jq -r "$f" 2>/dev/null || true)"
  case "$r" in *"cannot tell who you are"*)
    team_me >/dev/null 2>&1 || true
    r="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null | jq -r "$f" 2>/dev/null || true)" ;;
  esac
  printf '%s' "$r"
}

# A group's members in deploy order, or nothing when the name is no group.
team_group() { team_effective | jq -r --arg g "$1" '.groups[$g].value // empty | if type == "array" then .[] else (.order // .projects // [])[] end'; }

team_journal() {  # team_journal <json object>
  mkdir -p "$CONFIG_DIR"
  if declare -F change_seal >/dev/null; then change_seal "$1"; else jq -c --argjson at "$(date +%s)" '{at:$at} + .' <<< "$1" >> "$TEAM_JOURNAL"; fi   # lib/x-change.sh: prevHash, ticket
}

# ---------- the two-person rule ----------

# Approvals of <sha> in <owner/repo> by anyone but <me>, as JSON {have:[{user, via, url}], prs:[...]}.
# Counted: an APPROVED review (the newest review of that person) on a PR the commit belongs to,
# and a label deploy-approved-by:<user> on that PR, or on an open issue that names the commit
# (its first 12 characters), added by <user> themself (read from the issue's events: anyone may
# add a label with someone else's name, and that does not count).
# Who approved a commit (team_can_write, team_label_fresh, team_approvals): lib/team-approvals.sh.
# shellcheck source=lib/team-approvals.sh
. "${BASH_SOURCE[0]%/*}/team-approvals.sh" || . "${BASH_SOURCE[0]%/*}/team-approvals.sh" || . "${BASH_SOURCE[0]%/*}/team-approvals.sh"

# Whether <project> may go live, and with which commit. Prints the commit to deploy (pinned, so
# what was approved is what goes live), or nothing when no approval is needed; stops with what
# is missing otherwise. DEPLOYS_FORCE_REASON skips a missing approval and is journaled.
# team_expire <effective> <project> <approvals>: with approvalsValidHours, the approvals older than that move
# from .have to .expired (with ageHours); an approval without a time counts, as before.
team_expire() {
  local valid; valid="$(jq -r --arg p "$2" '.projects[$p].approvalsValidHours.value // empty' <<< "$1")"
  [ -n "$valid" ] || { printf '%s\n' "$3"; return 0; }
  case "$valid" in *[!0-9]*|0) die "\"approvalsValidHours\" for $2 is \"$valid\" ($(jq -r --arg p "$2" '.projects[$p].approvalsValidHours.from' <<< "$1")): it must be a whole number of hours (1 or more). Fix the file; until then $2 is not deployed." ;; esac
  jq -c --argjson now "$(team_now)" --argjson h "$valid" '
    def age: if (.at | type) == "string" then $now - (.at | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0) else $now end;
    .validHours = $h | .expired = [.have[] | select(age > $h * 3600) | . + {ageHours:(age / 3600 | floor)}]
    | .have = [.have[] | select(age <= $h * 3600)]' <<< "$3"
}

# team_ask <project> [json]: what a production deploy of <project> still needs, to send to the people who
# can approve it (integrations/notify/notify.sh --ask posts it, with the pull request as the button).
# The branch head is the commit asked about; the ask is written to the team journal (not with --no-journal, a look
# only, as the app's waiting line takes one). Starts nothing.
team_ask() {
  local p="$1" js="${2:-}" nj="${3:-}" eff plat repo ref need sha me a
  [ -n "$p" ] || die "Usage: deploys team ask <project> [--json]"
  eff="$(team_effective)" || die "Could not work out the team config (see above)"
  jq -e --arg p "$p" '.projects | has($p)' <<< "$eff" >/dev/null || die "$p is not in the team config (deploys config lists the projects)"
  plat="$(jq -r --arg p "$p" '.projects[$p].platform.value // ""' <<< "$eff")"
  repo="$(jq -r --arg p "$p" '.projects[$p].repo.value // ""' <<< "$eff")"
  ref="$(jq -r --arg p "$p" '.projects[$p].branch.value // "main"' <<< "$eff")"
  need="$(jq -r --arg p "$p" '.projects[$p].approvals.value // 0' <<< "$eff")"
  case "$need" in ''|*[!0-9]*) die "\"approvals\" for $p is \"$need\": it must be a whole number (0, 1, 2 …)" ;; esac
  local day; day="$(team_day_need "$eff" "$p")" || exit 1
  [ -z "$day" ] || [ "${day%% *}" -le "$((10#$need))" ] || need="${day%% *}"
  local fg; fg="$(jq -r --arg p "$p" '.projects[$p].approvalsFromGroups.value // 0' <<< "$eff")"
  case "$fg" in ''|*[!0-9]*) die "\"approvalsFromGroups\" for $p is \"$fg\": it must be a whole number (0, 1, 2 …)" ;; esac
  [ "$((10#$fg))" -le "$((10#$need))" ] || need="$((10#$fg))"
  # phone: whether the iPhone app may deploy it to production ("iphone" in deploy-center.json); the app checks it itself.
  local phone; phone="$(jq -c --arg p "$p" '.projects[$p].iphone // null | {allowDeploy:(.value.allowDeploy != false), hours:(.value.hours // null), allowRollback:(.value.allowRollback != false),
    biometricsOnly:(.value.biometricsOnly == true), maxBulk:(.value.maxBulk // null), breakGlassPerDay:(.value.breakGlassPerDay // null), approvals:(.value.approvals // null)}
    + (if . then {from} else {} end)' <<< "$eff")"
  if [ "$((10#$need))" -lt 1 ]; then
    if [ -n "$js" ]; then jq -nc --arg p "$p" --argjson ph "$phone" '{project:$p, need:0, ready:true, phone:$ph}'
    else echo "$p needs no approval."; team_phone_line "$phone"; fi
    return 0
  fi
  type -P gh >/dev/null 2>&1 || die "Asking for approvals needs the gh CLI"
  [ -n "$repo" ] || die "$p needs $need approval(s), but no GitHub repo is known for it"
  me="$(jq -r '.me // ""' <<< "$eff")"; [ -n "$me" ] || die "gh cannot tell who you are. Run: gh auth login"
  sha="$(gh api "repos/$repo/commits/$ref" --jq .sha 2>/dev/null | head -n 1)"
  [ -n "$sha" ] || die "The head of $repo $ref could not be read"
  a="$(team_approvals "$repo" "$sha" "$me" "$(jq -r --arg p "$p" '.projects[$p].dismissStale.value == true' <<< "$eff")" \
    "$(jq -r --arg p "$p" '.projects[$p].approvalComment.value == true' <<< "$eff")" \
    "$(jq -r --arg p "$p" '.projects[$p].membersOnly.value == true' <<< "$eff")")"
  [ -z "$(jq -r '.error // empty' <<< "$a")" ] || die "GitHub could not be read to check the approvals of $p ($(jq -r .error <<< "$a"))"
  a="$(team_expire "$eff" "$p" "$a")" || exit 1
  # requireCodeOwner first: the groups count only the approvals that still count.
  [ "$(jq -r --arg p "$p" '.projects[$p].requireCodeOwner.value // false' <<< "$eff")" != true ] || a="$(team_codeowner_only "$repo" "$sha" "$a")"
  a="$(team_groups "$eff" "$p" "$a")" || exit 1
  # blockOnChangesRequested: who asked for changes is named, and the commit is not ready until that is resolved.
  local blk=false
  [ "$(jq -r --arg p "$p" '.projects[$p].blockOnChangesRequested.value // false' <<< "$eff")" = true ] && blk=true
  a="$(jq -c --arg p "$p" --arg pl "$plat" --arg r "$repo" --arg b "$ref" --arg sha "$sha" --arg me "$me" --argjson need "$((10#$need))" --argjson blk "$blk" '
    (if $blk then (.blocked // []) else [] end) as $cr
    | {project:$p, platform:$pl, repo:$r, branch:$b, sha:$sha, by:$me, need:$need, have, prs:[.prs[] | {number, url}],
     approveUrl:(.prs[0].url // null), ready:(((.have | length) >= $need) and ((.groupsHave // []) | length) >= (.groupsNeed // 0) and ($cr | length) == 0)}
     + (if .validHours then {validHours, expired} else {} end) + (if .groupsNeed then {groups:{need:.groupsNeed, have:.groupsHave, missing:.groupsMissing}} else {} end)
     + (if .unexplained then {approvalComment:true, unexplained} else {} end)
     + (if $blk then {blockOnChangesRequested:true, changesRequested:$cr} else {} end)' <<< "$a")"
  local journal_a; journal_a="$a"; a="$(jq -c --argjson ph "$phone" '. + {phone:$ph}' <<< "$a")"
  [ "$nj" = --no-journal ] || team_journal "$(jq -c '{kind:"asked", project, platform, sha, by, need, approvals:.have} + (if (.changesRequested // []) != [] then {changesRequested} else {} end)' <<< "$journal_a")"
  if [ -n "$js" ]; then printf '%s\n' "$a"; return 0; fi
  jq -r '"\(.project) at \(.sha[0:7]) (\(.repo) \(.branch)): \(.have | length) of \(.need) approval(s)" + (if .ready then ", ready to deploy." else "." end),
    (if (.have | length) > 0 then "  Approved by: " + ([.have[] | "\(.user) (\(.via))"] | join(", ")) else empty end),
    (if ((.expired // []) | length) > 0 then "  Expired: " + ([.expired[] | .user] | join(", ")) + " (approvals count for \(.validHours) h)" else empty end),
    (if ((.unexplained // []) | length) > 0 then "  Without a reason (approvalComment): " + ([.unexplained[] | "\(.user) (\(.via))"] | join(", ")) + ". An approval counts with a written reason: the text of the review, or a comment by them next to the label." else empty end),
    (if .groups then "  Groups (approvalsFromGroups): \(.groups.have | length) of \(.groups.need)" + (if (.groups.have | length) > 0 then " (" + (.groups.have | join(", ")) + ")" else "" end)
      + (if (.groups.have | length) < .groups.need then ". Still open: " + (.groups.missing | join(", ")) + "." else "." end) else empty end),
    (if ((.changesRequested // []) | length) > 0 then "  Changes requested by: " + ([.changesRequested[] | "\(.user) (\(.via))"] | join(", ")) + ". It does not go live until that is resolved." else empty end),
    (if .ready or ((.have | length) >= .need and (.groups == null or (.groups.have | length) >= .groups.need)) then empty else
      (.prs[] | "  Approve: an approving review on PR #\(.number) \(.url)"),
      "  Or the label deploy-approved-by:<login> on \(if (.prs | length) > 0 then "that PR, or " else "" end)an open issue in \(.repo) that names \(.sha[0:12]), added by that person.",
      "  Your own reviews and labels do not count. To post this to the team chat: integrations/notify/notify.sh --ask \(.project)" end)' <<< "$a"
  team_phone_line "$phone"
}

# team_day_need <effective> <project>: "approvalsByDay": {"fri": 2, "tz": "Europe/Berlin"} raises the approvals on that
# weekday, read in "tz" (default UTC). Prints "<n> approvalsByDay.<day> (<from>)" when it asks for any, else nothing.
# An unknown zone would read as UTC without a word: refused (exit 1), so the deploy stays shut until the file is fixed.
team_day_need() {
  local o z d; o="$(jq -c --arg p "$2" '.projects[$p].approvalsByDay // empty' <<< "$1")"; [ -n "$o" ] || return 0
  z="$(jq -r '.value.tz // "UTC"' <<< "$o")"
  if [ "${DEPLOYS_TESTING:-}" != 1 ] && [ ! -f "/usr/share/zoneinfo/$z" ]; then
    echo "\"approvalsByDay\" for $2 names an unknown time zone \"$z\" ($(jq -r .from <<< "$o")). Fix the file; until then $2 is not deployed." >&2; return 1
  fi
  d="$(now_parts "$z")"; d="${d%% *}"
  jq -r --arg d "$d" '(.value[$d] // 0) as $n | if ($n | type) == "number" and $n > 0 then "\($n) approvalsByDay.\($d) (\(.from))" else empty end' <<< "$o"
}

# The lines on the iPhone app when deploy-center.json limits it (nothing when it may do anything at any time).
team_phone_line() {
  jq -r '. as $o | (if .allowDeploy == false then "  From the iPhone app: no production deploys (\(.from))." elif .hours then "  From the iPhone app: production deploys only in its hours (\(.from))." else empty end),
    (if .allowRollback == false then "  From the iPhone app: no rollbacks (\(.from))." else empty end), ([if .biometricsOnly == true then "Face ID or Touch ID only" else empty end, if .maxBulk then "at most \(.maxBulk) at once" else empty end,
      if .breakGlassPerDay != null then "break glass \(.breakGlassPerDay) a day" else empty end, if (.approvals // 0) > 0 then "\(.approvals) approval(s) at least" else empty end] | if length > 0 then "  On the iPhone app: \(join(", ")) (\($o.from))." else empty end)' <<< "$1"
}

# team_refused_take: true (once) when team_gate of this run refused a deploy for missing approvals and journaled it
# as skipped already; the caller then writes no "the start failed" line for it. $$ is this run's, in subshells too.
team_refused_take() { [ -f "$CONFIG_DIR/team-refused.$$" ] && rm -f "$CONFIG_DIR/team-refused.$$"; }

# team_gate <platform> <project> <owner/repo> <branch> [<sha>]
# Now, in epoch seconds; DEPLOYS_NOW ("tue 10:00 2026-11-10") counts only with DEPLOYS_TESTING=1, as in now_parts.
team_now() {
  if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then
    jq -rn --arg n "$DEPLOYS_NOW" '$n | split(" ") | "\(.[2])T\(.[1]):00Z" | fromdateiso8601'
  else date +%s; fi
}

team_gate() {
  local plat="$1" p="$2" repo="$3" ref="$4" sha="${5:-}" eff need me a n
  eff="$(team_effective "$p=$repo@$ref@$plat")" || die "Could not work out the team config for $p, so its approvals are unknown (see above)"
  me="$(jq -r '.me // ""' <<< "$eff")"
  if [ "$(jq -r '.readonly.value' <<< "$eff")" = true ]; then
    die "Observer mode ($(jq -r '.readonly.from' <<< "$eff")): $me may look, not deploy. Deploying $p is refused."
  fi
  ! declare -F identity_gate >/dev/null || identity_gate "$me" "$p" "$repo" "${sha:-${ref:-main}}"; ! declare -F change_gate >/dev/null || change_gate "$me" "$p" "$repo" "${sha:-${ref:-main}}"   # lib/x-identity.sh: breakGlassTeams, requireSignedCommits; lib/x-change.sh: requireTicket, cooldownMinutes
  # The freeze and the window once more, with the name and repo the platform answered: freeze_check
  # saw the name as typed (a Render srv- id finds no project), and a repo known only now was not read.
  local shut; shut="$(TEAM_EFF_CACHE="$eff" team_window_denied "$p")"
  if [ -n "$shut" ]; then
    if [ "${forced:-}" != 1 ] && [ -z "${DEPLOYS_FORCE_REASON:-}" ]; then die "No deploys of $p now: $shut. To deploy anyway: --force \"why\""; fi
    # Forced: journaled here when freeze_check did not see it (it journals what it saw itself).
    if [[ "${frozen:-}" != *"$shut"* ]] && declare -F journal_add >/dev/null; then
      journal_add "$plat" "$p" forced "Deployed in the window \"$p: $shut\": ${DEPLOYS_FORCE_REASON:-${force_reason:-}}"
    fi
  fi
  team_rollback_gate "$plat" "$p" "$eff"
  # The stricter rules (lib/teampolicy.sh): they may hold it back, pin the commit they looked at, or change the approvals.
  team_policy_gate "$plat" "$p" "$repo" "$ref" "$sha" "$eff"
  [ -z "$TEAM_POLICY_SHA" ] || sha="$TEAM_POLICY_SHA"
  need="$(jq -r --arg p "$p" '.projects[$p].approvals.value // 0' <<< "$eff")"
  local from; from="$(jq -r --arg p "$p" '.projects[$p].approvals.from' <<< "$eff")"
  if [ -n "$TEAM_POLICY_NEED" ]; then
    case "$need" in ''|*[!0-9]*) ;; *) need="$TEAM_POLICY_NEED"; from="$from, ${TEAM_POLICY_WHY:-sensitivePaths}" ;; esac
  fi
  # Only a whole number counts. "two", true or 1.5 must not read as "no approval needed": the rule
  # stays shut until the file says what it means (--force does not get past a broken file either).
  case "$need" in
    ''|*[!0-9]*) die "\"approvals\" for $p is \"$need\" ($from): it must be a whole number (0, 1, 2 …). Fix the file; until then $p is not deployed." ;;
  esac
  local day; day="$(team_day_need "$eff" "$p")" || exit 1
  [ -z "$day" ] || [ "${day%% *}" -le "$((10#$need))" ] || { need="${day%% *}"; from="${day#* }"; }
  # approvalsFromGroups: each group needs one approval, so it needs at least that many (lib/team-approvals.sh team_groups).
  local fg; fg="$(jq -r --arg p "$p" '.projects[$p].approvalsFromGroups.value // 0' <<< "$eff")"
  case "$fg" in ''|*[!0-9]*) die "\"approvalsFromGroups\" for $p is \"$fg\": it must be a whole number (0, 1, 2 …). Fix the file; until then $p is not deployed." ;; esac
  [ "$((10#$fg))" -le "$((10#$need))" ] || { need="$((10#$fg))"; from="$from, approvalsFromGroups"; }
  [ "$((10#$need))" -ge 1 ] || { [ -z "$sha" ] || echo "$sha"; return 0; }
  need="$((10#$need))"
  type -P gh >/dev/null 2>&1 || die "$p needs $need approval(s) ($from), and checking them needs the gh CLI. Install it, or: --force \"reason\""
  [ -n "$repo" ] || die "$p needs $need approval(s) ($from), but no GitHub repo is known for it (approvals are read from GitHub; a GitLab repo cannot have them yet)"
  [ -n "$me" ] || die "$p needs $need approval(s) ($from), but gh cannot tell who you are. Run: gh auth login"
  if [ -z "$sha" ]; then
    sha="$(gh api "repos/$repo/commits/${ref:-main}" --jq .sha 2>/dev/null | head -n 1)"
    [ -n "$sha" ] || die "$p needs $need approval(s), but the head of $repo ${ref:-main} could not be read"
  fi
  a="$(team_approvals "$repo" "$sha" "$me" "$(jq -r --arg p "$p" '.projects[$p].dismissStale.value == true' <<< "$eff")" \
    "$(jq -r --arg p "$p" '.projects[$p].approvalComment.value == true' <<< "$eff")" \
    "$(jq -r --arg p "$p" '.projects[$p].membersOnly.value == true' <<< "$eff")")"
  local gherr; gherr="$(jq -r '.error // empty' <<< "$a")"
  if [ -n "$gherr" ] && [ -z "${DEPLOYS_FORCE_REASON:-}" ]; then
    die "$p needs $need approval(s) ($from), but GitHub could not be read to check them ($gherr). Nothing was started. Try again, or deliberately: --force \"reason\""
  fi
  # approvalsValidHours: an approval older than that no longer counts (an approval without a time counts, as before).
  a="$(team_expire "$eff" "$p" "$a")" || exit 1
  # requireCodeOwner first: the groups count only the approvals that still count.
  [ "$(jq -r --arg p "$p" '.projects[$p].requireCodeOwner.value // false' <<< "$eff")" != true ] || a="$(team_codeowner_only "$repo" "$sha" "$a")"
  a="$(team_groups "$eff" "$p" "$a")" || exit 1
  n="$(jq '.have | length' <<< "$a")"
  local gok grp=""; gok="$(jq -r '((.groupsHave // []) | length) >= (.groupsNeed // 0)' <<< "$a")"
  [ "$((10#$fg))" -eq 0 ] || grp=", from $(jq -r '.groupsHave | length' <<< "$a") of $((10#$fg)) groups"
  # blockOnChangesRequested: a person who may push and whose newest review asks for changes holds the deploy back,
  # however many approvals there are (--force goes past it, written to the team journal like a missing approval).
  local blk=0
  if [ "$(jq -r --arg p "$p" '.projects[$p].blockOnChangesRequested.value // false' <<< "$eff")" = true ]; then
    blk="$(jq '(.blocked // []) | length' <<< "$a")"
  else a="$(jq -c '.blocked = []' <<< "$a")"; fi
  if [ "$n" -ge "$need" ] && [ "$gok" = true ] && [ "$blk" -eq 0 ]; then
    team_journal "$(jq -c --arg p "$p" --arg pl "$plat" --arg sha "$sha" --arg me "$me" --argjson need "$need" \
      '{kind:"approved", project:$p, platform:$pl, sha:$sha, by:$me, need:$need, approvals:.have} + (if .validHours then {validHours, expired} else {} end)
       + (if .groupsNeed then {groups:.groupsHave} else {} end)' <<< "$a")"
    echo "$p: approved by $(jq -r '[.have[] | "\(.user) (\(.via))"] | join(", ")' <<< "$a")" >&2
    echo "$sha"; return 0
  fi
  if [ -n "${DEPLOYS_FORCE_REASON:-}" ]; then
    team_journal "$(jq -c --arg p "$p" --arg pl "$plat" --arg sha "$sha" --arg me "$me" --argjson need "$need" --arg why "$DEPLOYS_FORCE_REASON" \
      '{kind:"forced", project:$p, platform:$pl, sha:$sha, by:$me, need:$need, approvals:.have, reason:$why} + (if .validHours then {validHours, expired} else {} end)
       + (if (.blocked // []) != [] then {changesRequested:.blocked} else {} end) + (if .groupsNeed then {groups:.groupsHave} else {} end)' <<< "$a")"
    echo "$p: $n of $need approval(s)$grp$([ "$blk" -eq 0 ] || echo ", changes requested by $(jq -r '[.blocked[].user] | join(", ")' <<< "$a")"); deploying anyway (--force: $DEPLOYS_FORCE_REASON). Written to $TEAM_JOURNAL" >&2
    echo "$sha"; return 0
  fi
  # Refused: in the journal as skipped, with what it needs, so the team's chat can ask for it
  # (integrations/notify/watch.sh, event approval, with the pull request as its link).
  if declare -F journal_add >/dev/null; then
    if [ "$blk" -gt 0 ]; then
      journal_add "$plat" "$p" skipped "Changes requested by $(jq -r '[.blocked[].user] | join(", ")' <<< "$a") for $sha$(jq -r '.blocked[0].url // empty | " (" + . + ")"' <<< "$a")" 2>/dev/null || true
    else
      journal_add "$plat" "$p" skipped "Waiting for approval: $n of $need$grp for $sha$(jq -r '.prs[0].url // empty | " (" + . + ")"' <<< "$a")" 2>/dev/null || true
    fi
    # The caller would journal the same refusal as a failed start: this tells it not to (team_refused_take).
    find "$CONFIG_DIR" -maxdepth 1 -name 'team-refused.*' -mmin +60 -exec rm -f {} + 2>/dev/null || true
    : > "$CONFIG_DIR/team-refused.$$" 2>/dev/null || true
  fi
  # The verdict comes last: the app shows the end of a message (the whole of it is in its log).
  {
    echo "Approvals for $p at ${sha:0:7} ($from):"
    jq -r 'if ((.notOwner // []) | length) > 0 then "  Not an owner of a changed path (requireCodeOwner): " + ([.notOwner[].user] | join(", ")) else empty end' <<< "$a"
    if [ "$n" -gt 0 ]; then echo "  Found $n: $(jq -r '[.have[] | "\(.user) (\(.via))"] | join(", ")' <<< "$a")"; else echo "  Found none. Your own reviews and labels do not count."; fi
    jq -r 'if ((.expired // []) | length) > 0 then "  Expired (approvals count for \(.validHours) h): " + ([.expired[] | "\(.user) (\(.via), \(.ageHours) h ago)"] | join(", ")) + ". Ask again." else empty end' <<< "$a"
    jq -r 'if ((.unexplained // []) | length) > 0 then "  Without a reason (approvalComment): " + ([.unexplained[] | "\(.user) (\(.via))"] | join(", ")) + ". An approval counts with a written reason: the text of the review, or a comment by them next to the label." else empty end' <<< "$a"
    jq -r 'if .groupsNeed then "  Groups (approvalsFromGroups): approvals from \(.groupsNeed) different groups of approverGroups count; found \(.groupsHave | length)"
      + (if (.groupsHave | length) > 0 then " (" + (.groupsHave | join(", ")) + ")" else "" end)
      + (if (.groupsHave | length) < .groupsNeed then ". Still open: " + (.groupsMissing | join(", ")) + "." else "." end) else empty end' <<< "$a"
    if [ "$n" -lt "$need" ] || [ "$gok" != true ]; then
      echo "  Any of these counts:"
      jq -r '.prs[] | "    - an approving review on PR #\(.number) (\(.url))"' <<< "$a"
      echo "    - the label deploy-approved-by:<their login> on $(jq -r 'if (.prs | length) > 0 then "that PR, or " else "" end' <<< "$a")an open issue in $repo that names ${sha:0:12}, added by that person"
    fi
    echo "  Or, deliberately: deploys deploy $p --force \"reason\" (written to the team journal)"
    if [ "$blk" -gt 0 ]; then
      jq -r '"  Changes requested (blockOnChangesRequested): " + ([.blocked[] | "\(.user) (\(.via))"] | join(", ")) + ". A new approving review by them, or a dismissed review, lifts it."' <<< "$a"
      echo "Error: changes were requested on ${sha:0:7} of $p; it does not go live until that is resolved."
    elif [ "$n" -ge "$need" ]; then
      echo "Error: $p needs approvals from $((10#$fg)) different groups (approvalsFromGroups) before ${sha:0:7} goes live."
    else
      echo "Error: $p needs $need approval(s) from someone other than you ($me) before ${sha:0:7} goes live."
    fi
  } >&2
  exit 1
}

# requireRollbackPlan (docs/CHANGE-MANAGEMENT.md): a production deploy needs a successful production deploy of the project
# in the journal to roll back to (no older than N days with a number). team_rollback_target <project> [<days>]: its time.
team_rollback_target() {
  local f; f="$(journal_file 2>/dev/null)"; [ -s "$f" ] || return 0
  jq -Rrn --arg n "$1" --arg d "${2:-}" --argjson now "$(team_now)" '[inputs | fromjson? | select(type == "object" and .name == $n
      and (.result == "live" or .result == "rollback")) | .at | strings | select(test("^[0-9]{4}-"))] | sort | last // empty
    | select($d == "" or (((sub("\\.[0-9]+"; "") | fromdateiso8601? // 0)) >= $now - (($d | tonumber) * 86400)))' "$f" 2>/dev/null
}
# team_rollback_gate <platform> <project> <effective JSON>: refuses (exit) without a rollback target; --force goes past it, journaled.
team_rollback_gate() {
  local need days="" why
  need="$(jq -r --arg p "$2" '.projects[$p].requireRollbackPlan.value // false' <<< "$3")"
  case "$need" in false|null|'') return 0 ;; true) ;; *[!0-9]*) die "\"requireRollbackPlan\" for $2 is \"$need\": true, false or a number of days. Fix the file; until then $2 is not deployed." ;; *) days="$need" ;; esac
  [ -z "$(team_rollback_target "$2" "$days")" ] || return 0
  why="no successful production deploy of $2 in the history to roll back to$([ -z "$days" ] || echo " from the last $days days") (requireRollbackPlan, $(jq -r --arg p "$2" '.projects[$p].requireRollbackPlan.from' <<< "$3"))"
  if [ "${forced:-}" != 1 ] && [ -z "${DEPLOYS_FORCE_REASON:-}" ]; then die "No rollback plan for $2: $why. A first deploy, deliberately: --force \"why\""; fi
  ! declare -F journal_add >/dev/null || journal_add "$1" "$2" forced "Deployed without a rollback target ($why): ${DEPLOYS_FORCE_REASON:-${force_reason:-}}"
}

# The shared window of deploy-center.json (docs/TEAM.md) is the other way round: when deploys
# are allowed, {"days":["mon",…], "from":"09:00", "to":"16:00", "tz":"Europe/Berlin"} (or a
# list of them: any one open is enough). Outside it is closed. A window.json-style {"deny":…}
# that reaches a project through overrides is the local window, checked by window_json.
TEAM_WINDOW_RULE='def hm: split(":") | (.[0] | tonumber) * 60 + ((.[1] // "0") | tonumber);
  def on($d; $dt): ((.days == null) or (.days | map(ascii_downcase | .[0:3]) | index($d)))
      and ((.dates == null) or (.dates | index($dt)));
  def prev($dt): (($dt + "T00:00:00Z") | fromdateiso8601 - 86400) as $y
      | {date: ($y | strftime("%Y-%m-%d")), day: ($y | strftime("%a") | ascii_downcase)};
  def open1: ($nows[.tz // ""] // $nows[""]) as $n | ($n.time | hm) as $t | prev($n.date) as $p
      | ((.from // "00:00") | hm) as $f | ((.to // "24:00") | hm) as $u
      | if $f <= $u then on($n.day; $n.date) and $t >= $f and $t < $u
        else (on($n.day; $n.date) and $t >= $f) or (on($p.day; $p.date) and $t < $u) end;
  def says: "\((.days // ["every day"]) | join(", ")) \(.from // "00:00")–\(.to // "24:00")\(if .tz then " " + .tz else "" end)";
  (if type == "array" then . else [.] end) as $w
  | if any($w[]; open1) then {denied:false} else {denied:true, reason:"outside the shared deploy window (\($w | map(says) | join("; ")))"} end'
# A shared freeze of deploy-center.json (docs/TEAM.md): closed from "from" to "to", both included, in "tz" (default UTC).
# Each is a date (2026-12-20: the whole day) or a date and time (2026-12-20 15:00). Prints why it is closed now, or nothing.
TEAM_FREEZE_RULE='def at($z): ($nows[$z] // $nows[""]) | "\(.date) \(.time)";
  def start: (.from // "0000-01-01") | tostring | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") then . + " 00:00" else sub("T"; " ") | .[0:16] end;
  # Both ends included: "to" as a date is that whole day, with HH:MM that whole minute (the clock reads to the minute).
  def stop: (.to // "9999-12-31") | tostring | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") then . + " 24:00" else sub("T"; " ") | .[0:16] end;
  [.[] | at(.tz // "UTC") as $n | select(start <= $n and $n <= stop)][0] // empty
  | "the shared deploy freeze\(if .reason then " \"" + (.reason | tostring | gsub("[\\x00-\\x1f\"]"; " ") | .[0:80]) + "\"" else "" end) (until \(.to // "further notice")\(if .tz then " " + .tz else "" end), \(.source // "deploy-center.json"))"'
TEAM_EFF_CACHE=""
team_eff_once() { if [ -z "$TEAM_EFF_CACHE" ]; then TEAM_EFF_CACHE="$(team_effective 2>/dev/null)" || TEAM_EFF_CACHE='{}'; fi; echo "$TEAM_EFF_CACHE"; }
# team_window_denied <name>: why the shared window of that project is closed now, or nothing.
team_window_denied() {
  team_on || return 0
  local n="${1#*:}" w now fz
  is_provider "${1%%:*}" || n="$1"
  w="$(team_eff_once | jq -c --arg n "$n" '.projects[$n].window.value // null | if type == "object" and has("deny") then null else . end' 2>/dev/null)"
  fz="$(team_eff_once | jq -c --arg n "$n" '.projects[$n].freeze.value // [] | if type == "array" then . else [] end' 2>/dev/null)" || fz='[]'
  [ -n "$fz" ] || fz='[]'
  { [ -n "$w" ] && [ "$w" != null ]; } || [ "$fz" != '[]' ] || return 0
  [ -n "$w" ] || w=null
  # DEPLOYS_NOW counts only with DEPLOYS_TESTING=1, as in now_parts.
  local testnow=""; [ -z "${DEPLOYS_NOW:-}" ] || [ "${DEPLOYS_TESTING:-}" != 1 ] || testnow=1
  # Every window reads the clock in its own zone ("" = this machine's).
  local nows='{}' z
  while IFS= read -r z; do
    # An unknown zone would silently read as UTC: refused instead.
    if [ -n "$z" ] && [ -z "$testnow" ] && [ ! -f "/usr/share/zoneinfo/$z" ]; then
      echo "the shared deploy window of $n names an unknown time zone \"$z\""; return 0
    fi
    if [ -n "$testnow" ] || [ -z "$z" ]; then now="$(now_parts)"
    else now="$(TZ="$z" LC_ALL=C date '+%a %H:%M %Y-%m-%d' | tr '[:upper:]' '[:lower:]')"; fi
    nows="$(jq -c --arg z "$z" --arg d "${now%% *}" --arg t "$(echo "$now" | cut -d' ' -f2)" --arg dt "${now##* }" \
      '. + {($z): {day:$d, time:$t, date:$dt}}' <<<"$nows")"
  done < <({ echo "$w" | jq -r 'if . == null then empty else (if type == "array" then . else [.] end)[] | (.tz // "") end'
              echo "$fz" | jq -r '.[] | (.tz // "UTC")'; } | sort -u)
  # A freeze first: it closes whatever the window says.
  local why
  why="$(echo "$fz" | jq -r --argjson nows "$nows" "$TEAM_FREEZE_RULE" 2>/dev/null)" || why="the shared deploy freeze of $n could not be read"
  if [ -n "$why" ]; then echo "$why"; return 0; fi
  [ "$w" != null ] || return 0
  echo "$w" | jq -r --argjson nows "$nows" "$TEAM_WINDOW_RULE"' | if .denied then .reason else empty end' 2>/dev/null || echo "the shared deploy window of $n could not be read"
}
