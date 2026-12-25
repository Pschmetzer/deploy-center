# shellcheck shell=bash
# shellcheck disable=SC2154  # CONFIG_DIR, REPOS, RED, PLAIN and the helpers come from `deploys`.
# Vercel, through the `vercel` CLI on this Mac. Sourced by `deploys`. Auth: VERCEL_TOKEN, else a
# token in the keychain item deploy-center-vercel (`deploys vercel set-key`), else the CLI login
# (`vercel login`). A token is preferred: the login is renewed by each CLI run, and several runs
# at once can lose that race and open a browser login ("Authorize Device") nobody asked for.
# The contract every provider fulfils is in docs/PROVIDERS.md. A Vercel project's id here is its
# name: the API takes either, and every command people type uses the name.

vercel_meta() {
  printf '%s\n' '{"id":"vercel","label":"Vercel","noun":"project","defaultOn":true,"keyEnv":["VERCEL_TOKEN"],"keychain":null,"auth":"token (VERCEL_TOKEN or keychain), else vercel CLI login","onDryRun":true,"caps":{"off":true,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":true},"runtimeLogs":true}'
}

# Set up here: the CLI is installed, or projects are remembered. Under launchd's PATH the vercel
# CLI is often not found, and that must be an error, not a silent "no Vercel projects".
vercel_ready() {
  type -P vercel >/dev/null 2>&1 || [ "$(jq 'length' "$REPOS" 2>/dev/null || echo 0)" != 0 ]
}

# The team the commands act on. Detected once and remembered; a personal account has none.
# A team id goes into every API query string: letters, digits, _ and - only.
valid_team() { case "$1" in *[!A-Za-z0-9_-]*) return 1;; esac; }
# A project name or id goes into a URL path: letters, digits, . _ - only (no ?, #, / or ..).
valid_project() { case "$1" in ''|-*|.|..|*[!A-Za-z0-9._-]*) return 1;; esac; }
vercel_team() {
  if [ -n "${DEPLOYS_VERCEL_TEAM:-}" ]; then
    valid_team "$DEPLOYS_VERCEL_TEAM" || die "DEPLOYS_VERCEL_TEAM is not a team id"
    echo "$DEPLOYS_VERCEL_TEAM"; return
  fi
  # A team is remembered for good. "No team" (a personal account) only for a day: one joined
  # later is then found without anyone deleting the file.
  if [ -s "$CONFIG_DIR/vercel-team" ]; then
    valid_team "$(cat "$CONFIG_DIR/vercel-team")" || die "$CONFIG_DIR/vercel-team does not hold a team id. Set it: deploys vercel team <id>"
    cat "$CONFIG_DIR/vercel-team"; return
  fi
  if [ -f "$CONFIG_DIR/vercel-team" ] && [ $(( $(date +%s) - $(mtime "$CONFIG_DIR/vercel-team") )) -lt 86400 ]; then echo ""; return; fi
  local teams n ef e
  # The CLI's own words go along: "fetch failed" is not "not logged in", and must not send
  # people to `vercel login`. Only a login problem does.
  ef="$(mktemp)"
  if ! teams="$(vercel_api_raw /v2/teams 2>"$ef")"; then
    e="$(grep -v '^[[:space:]]*$' "$ef" | tail -n 1 | cut -c1-200)"; rm -f "$ef"
    case "$e" in ""|*[Ll]ogin*|*"logged in"*|*[Cc]redentials*|*[Tt]oken*|*401*|*403*) die "The vercel CLI is not logged in. Run: vercel login" ;; esac
    die "Could not ask Vercel for your teams ($e)"
  fi
  rm -f "$ef"
  # Only a real team list is remembered: an error body without .teams is not "no team" for a day.
  echo "$teams" | jq -e '.teams | type == "array"' >/dev/null 2>&1 || die "Vercel answered without a team list: $(printf '%s' "$teams" | head -c 200)"
  n="$(echo "$teams" | jq '.teams | length')"
  if [ "$n" = "0" ]; then
    : > "$CONFIG_DIR/vercel-team"; echo ""
  elif [ "$n" = "1" ]; then
    echo "$teams" | jq -r '.teams[0].id' | tr -d '\n' | tee "$CONFIG_DIR/vercel-team"
  else
    echo "$teams" | jq -r '.teams[] | "  \(.id)  \(.slug)"' >&2
    die "Several Vercel teams. Choose one: deploys vercel team <id>"
  fi
}

# More teams side by side (`deploys vercel team add <id>`): vercel-teams holds the extra ids, one a
# line; the list shows their projects too, and vercel-project-teams.json {name: team id} says which
# extra team a project belongs to, so that a command on it asks that team. Without extra teams
# nothing below does anything.
vercel_extra_teams() {
  local f="$CONFIG_DIR/vercel-teams" main t
  [ -s "$f" ] || return 0
  main="$(cat "$CONFIG_DIR/vercel-team" 2>/dev/null)" || main=""
  while IFS= read -r t || [ -n "$t" ]; do
    { [ -n "$t" ] && valid_team "$t" && [ "$t" != "$main" ]; } || continue
    echo "$t"
  done < "$f"
}
# vercel_team_of <project>: the extra team it was last seen in, or nothing (the chosen team).
vercel_team_of() {
  local t f="$CONFIG_DIR/vercel-project-teams.json"
  [ -n "${1:-}" ] && [ -s "$f" ] || return 0
  t="$(jq -r --arg p "$1" '.[$p] // empty' "$f" 2>/dev/null)" || return 0
  [ -n "$t" ] || return 0
  # A team that was removed since counts no more.
  if vercel_extra_teams | grep -qxF -- "$t"; then echo "$t"; fi
}
# vercel_teams_note <{name: team id}> [<team whose entries it replaces>]
vercel_teams_note() {
  local f="$CONFIG_DIR/vercel-project-teams.json" tmp old
  old="$(jq -c 'objects' "$f" 2>/dev/null)" || old=""; [ -n "$old" ] || old='{}'
  tmp="$(mktemp "$f.XXXXXX")" || return 0
  { jq -n --argjson o "$old" --slurpfile n <(printf '%s' "$1") --arg gone "${2:-}" \
      '($o | with_entries(select(.value != $gone))) + $n[0]' > "$tmp" && mv "$tmp" "$f"; } || rm -f "$tmp"
}

# Query string for the team, empty for a personal account. A failure (several teams, not logged
# in) is the caller's failure: never quietly ask the personal account instead.
team_q() { local t; t="$(vercel_team)" || return 1; if [ -n "$t" ]; then echo "teamId=$t"; else echo ""; fi; }
with_team() {
  local q; q="$(team_q)" || return 1
  case "$1" in *\?*) echo "$1${q:+&$q}";; *) echo "$1${q:+?$q}";; esac
}

# `vercel` with a time limit: macOS has no `timeout`, and perl's alarm survives the exec. A hung
# CLI then ends with 142 (SIGALRM). Without perl it runs as it is. Update notices stay off
# stderr: they would be the line a failure is reported with.
VERCEL_TIMEOUT="${DEPLOYS_VERCEL_TIMEOUT:-${DEPLOYS_CLI_TIMEOUT:-60}}"
# Not a whole number above 0 would switch the limit off (alarm 0): the default then.
case "$VERCEL_TIMEOUT" in ''|*[!0-9]*|0) VERCEL_TIMEOUT=60 ;; esac
VERCEL_KEYCHAIN="deploy-center-vercel"
# The token for the CLI: VERCEL_TOKEN, else the keychain item, else nothing (then the CLI login).
# Never an argument (--token would show in ps); the caller hands it on in the environment.
# Read once per run (not exported, set in this shell, not a subshell): one keychain read, not one
# per call. Never from stdin: a caller's pipe must not be eaten by `security`.
_VERCEL_TOKEN_READ=""; _VERCEL_TOKEN_KC=""
vercel_token_load() {
  [ -z "$_VERCEL_TOKEN_READ" ] || return 0
  _VERCEL_TOKEN_READ=1
  [ -z "${DEPLOYS_VERCEL_NO_KEYCHAIN:-}" ] || return 0
  _VERCEL_TOKEN_KC="$(security find-generic-password -a "${USER:-$(id -un)}" -s "${VERCEL_KEYCHAIN:-deploy-center-vercel}" -w </dev/null 2>/dev/null)" || _VERCEL_TOKEN_KC=""
}
vercel_token() {
  if [ -n "${VERCEL_TOKEN:-}" ]; then printf '%s' "$VERCEL_TOKEN"; return 0; fi
  vercel_token_load; printf '%s' "$_VERCEL_TOKEN_KC"
}
# vercel_cli <args>: the vercel CLI with the token (when there is one) in its environment only.
# A project name as a query value (@uri): a name with & or # must not cut the query.
vuri() { jq -rn --arg s "$1" '$s | @uri'; }

vercel_cli() {
  # An explicit VERCEL_TOKEN wins, and then the keychain is not asked at all.
  local t="${VERCEL_TOKEN:-}"; [ -n "$t" ] || { vercel_token_load; t="$_VERCEL_TOKEN_KC"; }
  if [ -n "$t" ]; then VERCEL_TOKEN="$t" vercel "$@"; else vercel "$@"; fi
}

# Costs run cost_day under xargs (a child bash): it needs these there too.
declare -F par_fn >/dev/null && par_fn vercel_cli vercel_token_load

vercel_run() {
  # An explicit VERCEL_TOKEN wins, and then the keychain is not asked at all.
  local t="${VERCEL_TOKEN:-}"; [ -n "$t" ] || { vercel_token_load; t="$_VERCEL_TOKEN_KC"; }
  # A `vercel` shell function cannot be exec'd: deploys' own (cli_limit, which ends with 124) gets
  # this limit; a test's stand-in is called as it is. The token goes in the environment of the
  # one command (an empty VERCEL_TOKEN would be ignored by the CLI, but is not set at all).
  if [ -n "$t" ]; then local -x VERCEL_TOKEN="$t"; fi
  if [ "$(type -t vercel)" = function ]; then
    DEPLOYS_CLI_TIMEOUT="$VERCEL_TIMEOUT" NO_UPDATE_NOTIFIER=1 vercel "$@"
  elif command -v perl >/dev/null 2>&1; then
    NO_UPDATE_NOTIFIER=1 perl -e 'alarm shift; exec @ARGV or die "vercel: $!\n"' "$VERCEL_TIMEOUT" vercel "$@"
  else
    NO_UPDATE_NOTIFIER=1 vercel "$@"
  fi
}

# Worth asking again: no answer, a network error, the rate limit or a server error. The words
# are the vercel CLI's and Node's (inferred, not checked against every CLI version).
vercel_transient() {  # <rc> <stderr file>
  [ "$1" = 142 ] || [ "$1" = 124 ] && return 0
  grep -qiE 'fetch failed|ETIMEDOUT|ECONNRESET|ECONNREFUSED|ENOTFOUND|EAI_AGAIN|socket hang up|network|timed? ?out|too many requests|rate.?limit|service unavailable|bad gateway|gateway time-?out|(HTTP|status|code|error)[^0-9a-z]{0,3}(429|5[0-9][0-9])([^0-9]|$)' "$2"
}

# The reason of a failed call in one line: the first "error" line, or else the last line.
vercel_reason() {  # <rc> <stderr file>
  local r; r="$(grep -m 1 -i 'error' "$2" | cut -c1-300)"
  [ -n "$r" ] || r="$(grep -v '^[[:space:]]*$' "$2" | tail -n 1 | cut -c1-300)"
  case "$1" in 142|124) r="no answer within ${VERCEL_TIMEOUT} s${r:+ ($r)}" ;; esac
  printf '%s' "${r:-failed (exit $1)}"
}

# vercel_rest <path> [--method M] [--input file] [--dangerously-skip-permissions]: the same call as
# `vercel api`, straight to api.vercel.com with the token: no Node start per call, no CLI login state.
# Opt-in (DEPLOYS_VERCEL_REST=1) and only with a token and curl. The token goes to curl on stdin as a
# config line, never as an argument (ps would show it). Prints the body; a non-2xx answer fails with
# the API's own error message on stderr.
vercel_rest() {
  local path="$1" m=GET inp="" t out code rc=0; shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --method) m="$(echo "${2:-GET}" | tr '[:lower:]' '[:upper:]')"; shift ;;
      --input) inp="${2:-}"; shift ;;
    esac
    shift
  done
  t="$(vercel_token)"; [ -n "$t" ] || { echo "vercel: no token for the REST API" >&2; return 1; }
  out="$(mktemp)"
  code="$(printf 'header = "Authorization: Bearer %s"\n' "$t" \
    | curl -sS -K - --max-time "$VERCEL_TIMEOUT" -X "$m" ${inp:+--data-binary "@$inp" -H "Content-Type: application/json"} \
        -o "$out" -w '%{http_code}' "https://api.vercel.com$path" 2>"$out.err")" || rc=$?
  if [ "$rc" = 0 ] && [ "${code:0:1}" = 2 ]; then cat "$out"; rm -f "$out" "$out.err"; return 0; fi
  local r; r="$(jq -r '.error.message // empty' "$out" 2>/dev/null | head -n 1 | cut -c1-300)"
  [ -n "$r" ] || r="$(head -n 1 "$out.err" 2>/dev/null | cut -c1-300)"
  echo "vercel: ${r:-curl exit $rc} (HTTP ${code:-000})" >&2
  rm -f "$out" "$out.err"; return 1
}

# A write (POST) over REST when that is chosen, else over the CLI; without the retry of vercel_api_raw.
vercel_api_write() {
  if [ "${DEPLOYS_VERCEL_REST:-}" = 1 ] && command -v curl >/dev/null 2>&1 && [ -n "$(vercel_token)" ]; then vercel_rest "$@"
  else vercel_run api "$@"; fi
}

# vercel_api_raw <path> [args]: `vercel api` without the team. Reads (no --method, or GET) are
# asked up to three times when the failure looks passing; POST, PATCH and DELETE never: they may
# have happened already. On failure the reason goes to stderr ("not found" and "not logged in" differ).
vercel_api_raw() {
  local path="$1" m=GET prev="" a e rc try; shift
  for a in "$@"; do [ "$prev" = --method ] && m="$(echo "$a" | tr '[:lower:]' '[:upper:]')"; prev="$a"; done
  e="$(mktemp)"
  for try in 1 2 3; do
    rc=0
    if [ "${DEPLOYS_VERCEL_REST:-}" = 1 ] && command -v curl >/dev/null 2>&1 && [ -n "$(vercel_token)" ]; then
      vercel_rest "$path" "$@" 2>"$e" || rc=$?
    else
      vercel_run api "$path" "$@" 2>"$e" || rc=$?
    fi
    [ "$rc" != 0 ] || break
    { [ "$m" = GET ] && [ "$try" -lt 3 ] && vercel_transient "$rc" "$e"; } || break
    sleep $((try * 2))
  done
  [ "$rc" = 0 ] || echo "vercel: $(vercel_reason "$rc" "$e")" >&2
  rm -f "$e"; return "$rc"
}

# vercel_call <path> [args]: the same for the chosen team.
vercel_call() {
  local u; u="$(with_team "$1")" || return 1
  shift; vercel_api_raw "$u" "$@"
}

# Every project of the chosen team.
vercel_projects() {
  local all="[]" page next="" prev="" url pages=0
  while :; do
    url="/v10/projects?limit=100${next:+&until=$next}"
    page="$(vercel_call "$url")" || die "Could not list Vercel projects"
    # An answer without a project list (a rate-limit body that came with exit 0) is an error,
    # not "no projects".
    echo "$page" | jq -e '.projects | type == "array"' >/dev/null 2>&1 \
      || die "Could not list Vercel projects: the answer has no project list ($(printf '%s' "$page" | head -c 200))"
    all="$(jq -s '.[0] + .[1].projects' <(echo "$all") <(echo "$page"))"
    prev="$next"; next="$(echo "$page" | jq -r '.pagination.next // empty')"
    pages=$((pages + 1))
    # A cursor that does not move, or more than 100 pages (10,000 projects): stop, never loop.
    [ -n "$next" ] && [ "$next" != "$prev" ] && [ "$pages" -lt 100 ] || break
  done
  [ -z "$next" ] || echo "Vercel: the project list was cut off after $pages pages; some projects are missing" >&2
  echo "$all"
}

# Every project of the chosen team and of the extra ones. A name two teams have is listed once, for the
# chosen team (else the first): names are how this tool knows a project.
vercel_all_projects() {
  local all t more dup
  all="$(vercel_projects)" || return 1
  [ -n "$(vercel_extra_teams)" ] || { printf '%s\n' "$all"; return 0; }
  for t in $(vercel_extra_teams); do
    if ! more="$(DEPLOYS_VERCEL_TEAM="$t" vercel_projects)"; then
      echo "Vercel: could not read the projects of team $t (left out of the list)" >&2; continue
    fi
    dup="$(jq -n -r --slurpfile a <(printf '%s' "$all") --slurpfile b <(printf '%s' "$more") '[$b[0][].name] - ([$b[0][].name] - [$a[0][].name]) | join(", ")')"
    [ -z "$dup" ] || echo "Vercel: team $t also has $dup; only the first one is listed (DEPLOYS_VERCEL_TEAM=$t for the other)" >&2
    all="$(jq -n --slurpfile a <(printf '%s' "$all") --slurpfile b <(printf '%s' "$more") '[$a[0][].name] as $have | $a[0] + [$b[0][] | select(.name as $n | $have | index($n) | not) | . + {dcTeam:"'"$t"'"}]')"
  done
  vercel_teams_note "$(printf '%s' "$all" | jq -c 'map(select(.dcTeam) | {key:.name, value:.dcTeam}) | from_entries')"
  printf '%s\n' "$all"
}

# Write down where a project deploys from. The first time auto-deploy was turned off (offAt)
# is kept: a later run must not move the line costs and triggers measure from.
remember_repo() {
  local entry="$1" tmp lk=""
  # Same folder as the file (a rename, never a copy across volumes) and one writer at a time: the
  # guard and a manual `off --all` must not lose each other's offAt.
  tmp="$(mktemp "$REPOS.XXXXXX")"
  if type file_lock >/dev/null 2>&1 && file_lock "$REPOS"; then lk=1; fi
  jq --argjson e "$entry" 'reduce ($e | to_entries[] | select(.value.repo != null)) as $x (.;
      .[$x.key] = ($x.value + (if .[$x.key].offAt then {offAt:.[$x.key].offAt} else {} end)))' "$REPOS" > "$tmp" && mv "$tmp" "$REPOS" || rm -f "$tmp"
  [ -z "$lk" ] || file_unlock "$REPOS"
}

# vercel_repos_edit <jq args and filter...>: the repo map rewritten under the same lock as remember_repo. A jq
# that fails (a broken file) leaves no temp file behind and returns 1: the caller says that nothing was saved.
vercel_repos_edit() {
  local tmp lk="" rc=0
  tmp="$(mktemp "$REPOS.XXXXXX")" || return 1
  if type file_lock >/dev/null 2>&1 && file_lock "$REPOS"; then lk=1; fi
  jq "$@" "$REPOS" > "$tmp" && mv "$tmp" "$REPOS" || { rm -f "$tmp"; rc=1; }
  [ -z "$lk" ] || file_unlock "$REPOS"
  return "$rc"
}

vercel_off_one() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "$1")}"
  local p="$1" info e why
  valid_project "$p" || die "Vercel: \"$p\" is not a project name"
  e="$(mktemp)"
  if ! info="$(vercel_call "/v9/projects/$p" 2>"$e")"; then
    why="$(tail -n 1 "$e")"; rm -f "$e"
    case "$why" in *[Nn]"ot found"*|*"(404)"*) die "Vercel project $p not found" ;; esac
    die "Vercel: could not read the project $p${why:+: $why}"
  fi
  rm -f "$e"
  # The link is the only place the repo is written down. Keep it before removing it.
  remember_repo "$(echo "$info" | jq --arg p "$p" '{($p): ((.link // {}) | (if .type == "gitlab"
      then {type:"gitlab", repo:'"$GITHOST_VERCEL_LINK_JQ"', projectId} else {org, repo, repoId} end)
      + {ref:(.productionBranch // "main"), offAt:(now | floor)})}')"
  [ "$(echo "$info" | jq '.link != null')" = "true" ] || { echo "Vercel: $p was already manual"; return; }
  # Without the repo written down, the project could never be connected again (a Bitbucket link
  # has owner/slug, not org/repo): leave it connected.
  jq -e --arg p "$p" '.[$p].repo != null' "$REPOS" >/dev/null 2>&1 \
    || die "Vercel: the repo of $p ($(echo "$info" | jq -r '.link.type // "unknown"')) could not be written down, so $p stays connected. Say where it deploys from first: deploys vercel map $p <owner/repo> [branch]"
  # vercel_call names the reason on stderr.
  vercel_call "/v9/projects/$p/link" --method DELETE --dangerously-skip-permissions >/dev/null \
    || die "Vercel: could not disconnect $p"
  echo "Vercel: $p no longer deploys on push"
}

# vercel_off <project>|--all: disconnect Git (remembers the repo first).
vercel_off() {
  local target="${1:-}" bad names p
  [ -n "$target" ] || die "Give a project name or --all"
  if [ "$target" = "--all" ]; then
    # One that fails does not stop the rest; they are counted and the exit code says so.
    # The list first, on its own line: a failed read must stop here (set -e), not look like "none left".
    bad=0; names="$(vercel_all_projects | jq -r '.[] | select(.link) | .name')"
    for p in $names; do ( vercel_off_one "$p" ) || bad=$((bad + 1)); done
    [ "$bad" = 0 ] || die "$bad Vercel project$([ "$bad" = 1 ] || echo s) could not be disconnected (see above); the others are done"
    echo "Done. No Vercel project deploys on push any more."
  else
    vercel_off_one "$target"
  fi
}

# Auto-deploy back on: Git connected again from the remembered repo. Every push builds (and costs) again.
vercel_on_one() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "$1")}"
  local p="$1" r t=github body err e u
  valid_project "$p" || die "Vercel: \"$p\" is not a project name"
  # A GitLab link is connected again in Vercel's dashboard: the body for it is not known here.
  if [ "$(jq -r --arg p "$p" '.[$p].type // ""' "$REPOS")" = gitlab ]; then
    die "Vercel: $p deploys from GitLab ($(jq -r --arg p "$p" '.[$p].repo' "$REPOS")); connect it again in the Vercel dashboard (Settings > Git). Deploys from here keep working without it."
  fi
  r="$(jq -r --arg p "$p" '.[$p] // {} | if .org and .repo then "\(.org)/\(.repo)" else "" end' "$REPOS")"
  [ -n "$r" ] || die "Vercel: the repo of $p is not known, so it cannot be connected again. Say where it deploys from: deploys vercel map $p <owner/repo> [branch]"
  u="$(with_team "/v9/projects/$p/link")" || exit 1
  body="$(mktemp)"; err="$(mktemp)"; jq -n --arg t "$t" --arg r "$r" '{type:$t, repo:$r}' > "$body"
  if ! vercel_api_write "$u" --method POST --input "$body" --dangerously-skip-permissions >/dev/null 2>"$err"; then
    e="$(vercel_reason 1 "$err")"; rm -f "$body" "$err"
    die "Vercel: could not connect $p to $r again${e:+: $e}"
  fi
  rm -f "$body" "$err"
  # Auto-deploy is on again: builds from now on are no longer ones it would have saved.
  vercel_repos_edit --arg p "$p" 'if .[$p] then del(.[$p].offAt) else . end' || echo "Vercel: $p is connected, but $REPOS could not be updated" >&2
  echo "Vercel: $p deploys on push again ($r)"
}

# FEA-110: what `autodeploy-on` would do (reads only). Items are "name<TAB>id<TAB>action<TAB>reason" on stdin (action
# on|skip|already); --json prints {provider, dryRun:true, items:[{name, id, action, reason}], on, skipped}, else one line each.
vercel_on_plan() {  # [--json]
  local items; items="$(jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t")
    | {name:.[0], id:.[1], action:.[2], reason:(if (.[3] // "") == "" then null else .[3] end)})')" || return 1
  if [ "${1:-}" = --json ]; then
    jq -nc --argjson i "$items" '{provider:"vercel", dryRun:true, items:$i,
      on:($i | map(select(.action == "on")) | length), skipped:($i | map(select(.action != "on")) | length)}'
  else
    echo "$items" | jq -r '.[] | if .action == "on" then "Vercel: would turn on \(.name) (pushes build again)"
      else "Vercel: \(.name) \(.action)\(if .reason then ": \(.reason)" else "" end)" end'
    echo "Dry run: nothing changed."
  fi
}

vercel_on() {
  local dry="" j="" a args=()
  for a in "$@"; do case "$a" in --dry-run) dry=1 ;; --json) j=--json ;; *) args+=("$a") ;; esac; done
  # `deploys <p> autodeploy-on … --json` takes --json off the line and sets its json=1.
  [ "${json:-0}" != 1 ] || j=--json
  if [ -n "$dry" ]; then vercel_on_dry "${args[0]:-}" $j; return; fi
  local target="${args[0]:-}" bad=0 skipped=0 names p
  [ -n "$target" ] || die "Give a project name or --all"
  if [ "$target" = "--all" ]; then
    names="$(vercel_all_projects | jq -r '.[] | select(.link | not) | .name')"
    for p in $names; do
      if ! jq -e --arg n "$p" '.[$n].repo != null' "$REPOS" >/dev/null; then skipped=$((skipped + 1)); echo "Vercel: $p skipped, its repo is not known (deploys vercel map)"; continue; fi
      jq -e --arg n "$p" '.[$n].offAt != null' "$REPOS" >/dev/null || { echo "Vercel: $p stays off (not switched off here); switch it on by its name: deploys vercel autodeploy-on $p"; continue; }
      ( vercel_on_one "$p" ) || bad=$((bad + 1))
    done
    [ "$bad" = 0 ] || die "$bad Vercel project$([ "$bad" = 1 ] || echo s) could not be connected (see above); the others are done"
    echo "Done. Every Vercel project switched off here deploys on push again."
  else
    vercel_on_one "$target"
  fi
}
vercel_cli_autodeploy_on() { vercel_on "$@"; }

# The repo vercel_on_one would connect, or nothing.
vercel_on_repo() {
  jq -r --arg p "$1" '.[$p] // {} | if .type == "gitlab" then (.repo // "" | sub("^[^/]+/"; ""))
    elif .org and .repo then "\(.org)/\(.repo)" else "" end' "$REPOS"
}
vercel_on_dry() {  # <project>|--all [--json]
  local target="$1" list p
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "$target")}"
  [ -n "$target" ] || die "Give a project name or --all"
  if [ "$target" = --all ]; then
    list="$(vercel_all_projects | jq -c '[.[] | {name, link:(.link != null)}]')" || exit 1
  else
    vercel_project_ok "$target"
    list="$(vercel_call "/v9/projects/$target" | jq -c '[{name, link:(.link != null)}]')" || die "Vercel: could not read project $target (the reason is above)"
  fi
  while IFS=$'\t' read -r p linked; do
    [ -n "$p" ] || continue
    if [ "$linked" = true ]; then [ "$target" = --all ] || printf '%s\t%s\talready\tGit is connected\n' "$p" "$p"
    elif [ "$target" = --all ] && ! jq -e --arg n "$p" '.[$n].offAt != null' "$REPOS" >/dev/null; then printf '%s\t%s\tskip\tstays off (not switched off here); switch it on by its name\n' "$p" "$p"
    elif [ -n "$(vercel_on_repo "$p")" ]; then printf '%s\t%s\ton\tconnect %s\n' "$p" "$p" "$(vercel_on_repo "$p")"
    else printf '%s\t%s\tskip\tthe repo is not known (deploys vercel map %s <owner/repo>)\n' "$p" "$p" "$p"; fi
  done < <(echo "$list" | jq -r '.[] | "\(.name)\t\(.link)"') | vercel_on_plan "${2:-}"
}

# Raw Vercel states to the shared phase (docs/PROVIDERS.md). Unknown or none: null.
VERCEL_PHASE='def vphase: (. // "" | ascii_upcase) as $s
  | if $s == "QUEUED" or $s == "INITIALIZING" then "queued" elif $s == "BUILDING" then "building"
    elif $s == "READY" then "ready" elif $s == "ERROR" or $s == "BLOCKED" then "failed" elif $s == "CANCELED" then "canceled" else null end;
  def vraw: (.readyState // .status) as $s | if $s == "READY" and .readySubstate == "STAGED" and .target == "production" then "STAGED" else $s end;'
# The commit of a deployment's .meta, whichever git host it came from.
VERCEL_META='def vsha: (.githubCommitSha // .gitlabCommitSha // .bitbucketCommitSha // null);
  def vmsg: (.githubCommitMessage // .gitlabCommitMessage // .bitbucketCommitMessage // null);'

# Start a build. Positional, for the commands below: <project> <preview: ""|1> <sha>.
# vercel_sha_on_ref <project> <repos json> <sha>: refuse a commit GitHub says is not in the
# remembered branch's history (compare ref...sha "ahead" or "diverged": on another branch or a
# fork). Not checked (a warning, and on): no gh, GitLab, or GitHub could not be asked.
# DEPLOYS_VERCEL_ANY_SHA=1 allows it on purpose.
vercel_sha_on_ref() {
  local repo ref st e
  repo="$(jq -r --arg p "$1" '.[$p] | if .type == "gitlab" or (.org | not) then "" else "\(.org)/\(.repo)" end' <<< "$2")"
  ref="$(jq -r --arg p "$1" '.[$p].ref // "main"' <<< "$2")"
  [ -n "$repo" ] && [ "${DEPLOYS_VERCEL_ANY_SHA:-}" != 1 ] || return 0
  type -P gh >/dev/null 2>&1 || { echo "Vercel: could not check that ${3:0:7} is on $repo $ref (no gh); deploying it" >&2; return 0; }
  e="$(mktemp)"
  if ! st="$(gh api "repos/$repo/compare/$ref...$3" --jq .status 2>"$e")" || [ -z "$st" ]; then
    # GitHub answered that it does not know the commit there (404/422): refused, not waved through.
    if grep -qE 'HTTP (404|422)' "$e"; then rm -f "$e"; die "Vercel: GitHub does not know ${3:0:7} in $repo $ref: a fork's commit or a typo. Deploy without --sha, or set DEPLOYS_VERCEL_ANY_SHA=1 if this is meant"; fi
    rm -f "$e"; echo "Vercel: could not check that ${3:0:7} is on $repo $ref (GitHub not reachable); deploying it" >&2; return 0
  fi
  rm -f "$e"
  case "$st" in
    identical|behind) return 0 ;;
    *) die "Vercel: ${3:0:7} is not on $repo $ref ($st): a fork or another branch would go live as $1. Deploy without --sha, or set DEPLOYS_VERCEL_ANY_SHA=1 if this is meant" ;;
  esac
}

# The id of a project's newest deploy, "none" without one, nothing when the list cannot be read.
vercel_newest_id() {
  vercel_call "/v6/deployments?app=$(vuri "$1")&limit=1" 2>/dev/null | jq -r 'if (.deployments | type) == "array" then (.deployments[0] | .uid // .id // "none") else empty end' 2>/dev/null || true
}

vercel_start() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "$1")}"
  local target="$1" preview="${2:-}" sha="${3:-}" body out lock
  local repos; repos="$(repos_json)"
  # Only a repo written down is built from, never one read from the live link alone: stop
  # before anything is asked of Vercel.
  jq -e --arg p "$target" '.[$p].repo != null' <<< "$repos" >/dev/null \
    || die "$target has no remembered repo. Turn its auto-deploy off with this tool, add it to $REPOS, or map it: deploys vercel map $target <owner/repo> [branch]"
  # Production waits for its approvals (two-person rule); the commit checked is the one deployed.
  if [ -z "$preview" ] && team_on; then
    sha="$(team_gate vercel "$target" "$(jq -r --arg p "$target" '.[$p] | if .type == "gitlab" or (.org | not) then "" else "\(.org)/\(.repo)" end' <<< "$repos")" \
      "$(jq -r --arg p "$target" '.[$p].ref // "main"' <<< "$repos")" "$sha")" || exit 1
  fi
  # `deploy --ref <branch>`: that branch instead of the remembered one.
  [ -z "${DEPLOYS_REF:-}" ] || repos="$(jq -c --arg p "$target" --arg r "$DEPLOYS_REF" '.[$p].ref = $r' <<< "$repos")"
  # FEA-042: a production build of a given commit must be on the remembered branch, not on a
  # fork or another branch (its code would go live under the project's name).
  [ -n "$preview" ] || [ -z "$sha" ] || vercel_sha_on_ref "$target" "$repos" "$sha" || exit 1
  lock="$(start_lock "vercel-$target")" || exit 1
  # Removed by hand on every way out: a `trap … RETURN` would stay set and fire on later returns.
  body="$(mktemp)"
  jq --arg p "$target" --arg prev "$preview" --arg sha "$sha" '.[$p] as $r | {name:$p, project:$p}
    + (if $prev == "" then {target:"production"} else {} end)
    + {gitSource:(if $r.type == "gitlab" then {type:"gitlab", ref:($r.ref // "main"), projectId:$r.projectId}
                  else {type:"github", ref:($r.ref // "main")} + (if $r.repoId then {repoId:$r.repoId} else {org:$r.org, repo:$r.repo} end) end
                  + (if $sha != "" then {sha:$sha} else {} end))}' <<< "$repos" > "$body"
  local errf u rc=0; u="$(with_team /v13/deployments)" || { rm -f "$lock" "$body"; exit 1; }
  errf="$(mktemp)"
  # A POST without an answer may have started a build already, so it is asked again only after the
  # list's newest deploy is still the one from before the first try (a list that cannot be read: no retry).
  # Ids, not times: this Mac's clock and Vercel's need not agree.
  local try newest="" before; before="$(vercel_newest_id "$target")"
  for try in 1 2 3; do
    rc=0; out="$(vercel_api_write "$u" --method POST --input "$body" 2>"$errf")" || rc=$?
    [ "$rc" != 0 ] || break
    [ "$try" -lt 3 ] && vercel_transient "$rc" "$errf" || break
    newest="$(vercel_newest_id "$target")"
    [ -n "$before" ] && [ "$newest" = "$before" ] || break
    sleep $((try * 3))
  done
  if [ "$rc" != 0 ]; then
    # The CLI's own hint lines (<claude-code-hint .../>) are not the reason.
    local e; e="$(grep -v 'claude-code-hint' "$errf" | tail -c 400)"; rm -f "$errf" "$body"
    # No answer (124: deploys' own limit, 142: perl's), an unclear failure, or a new build in the list: the lock stays until it ages out.
    case "$rc" in 124|142) die "Vercel: no answer within ${VERCEL_TIMEOUT} s. A build may have started anyway: look at the list before starting another" ;; esac
    local note; note="$(start_note "$e")"; [ "${newest:-$before}" = "$before" ] || note="A build may have started anyway: look at the list before starting another"; [ -n "$note" ] || rm -f "$lock"
    die "Vercel: $e $(echo "$out" | jq -r '.error.message // empty' 2>/dev/null)${note:+. $note}"
  fi
  rm -f "$errf" "$body"
  echo "$out" | jq -e '.id' >/dev/null 2>&1 || { rm -f "$lock"; die "Vercel: $(echo "$out" | head -c 400)"; }
  echo "$out" | jq "$VERCEL_PHASE"'{id, url:("https://" + .url), state:(.readyState // .status), phase:((.readyState // .status) | vphase)}'
}

# vercel_deploy_json <project> [--preview] [--sha <commit>]
vercel_deploy_json() {
  local p="${1:?project}" pv="" sha=""; shift || true
  # An unknown flag (--sah) is refused: ignored, the newest commit would go live instead.
  while [ $# -gt 0 ]; do case "$1" in --preview) pv=1;; --sha) sha="${2:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{4,40}$ ]] || die "--sha needs a commit hash (4 to 40 hex characters)"; shift;; --no-cache) die "Vercel cannot redeploy without the build cache from here (do it in the dashboard: Redeploy, cache off)";; "") ;; *) die "Unknown option $1. Usage: deploy-json <project> [--preview] [--sha <commit>]";; esac; shift; done
  vercel_start "$p" "$pv" "$sha"
}

# Every project, the newest production attempt per project from one call: a build started in the
# dashboard or the terminal is BUILDING here while targets.production still shows the finished one.
vercel_json_team() {
  local raw recent="" partial=false projects all next page=1 missing
  projects="$(vercel_projects)" || exit 1
  # The newest attempts are extra: when they cannot be read (a network blip, an odd answer), the
  # list still comes, marked partial, and a build under way may not show. Never an empty
  # --argjson: a `:-` default of {} keeps its backslash under macOS bash 3.2 ({\}).
  if raw="$(vercel_call "/v6/deployments?limit=100&target=production")" \
    && all="$(printf '%s' "$raw" | jq -c '.deployments | if type == "array" then . else error("no list") end' 2>/dev/null)"; then
    # 100 attempts of all projects together: a busy project can push the others out, and theirs
    # would then read as "ready" while a build runs. Further pages (`until`), at most five in
    # all, while a project that has deployed to production is still missing.
    while :; do
      next="$(printf '%s' "$raw" | jq -r '.pagination.next // empty' 2>/dev/null)"
      [ -n "$next" ] && [ "$(printf '%s' "$all" | jq 'length')" -ge $((page * 100)) ] || break
      # Through files, not arguments: many projects and 500 deploys passed the argument limit.
      missing="$(jq -n --slurpfile p <(printf '%s' "$projects") --slurpfile d <(printf '%s' "$all") '[$p[0][] | select(.targets.production) | .name] - [$d[0][].name] | length' 2>/dev/null)" \
        || { partial=true; break; }
      [ "${missing:-0}" -gt 0 ] || break
      [ "$page" -lt 5 ] || { echo "vercel: only the newest 500 builds were read; a build under way in $missing quiet project(s) may not show" >&2; break; }
      # Into a variable of its own: a page that is not a list must not wipe the pages before it.
      local more
      if ! raw="$(vercel_call "/v6/deployments?limit=100&target=production&until=$next")" \
        || ! more="$(jq -c -s '.[0] + (.[1].deployments | if type == "array" then . else error("no list") end)' <(printf '%s' "$all") <(printf '%s' "$raw") 2>/dev/null)" \
        || [ -z "$more" ]; then
        partial=true; break
      fi
      all="$more"
      page=$((page + 1))
    done
    recent="$(printf '%s' "$all" | jq "$VERCEL_META"'group_by(.name)
      | map({key:.[0].name, value:(max_by(.created) | {state, created, id:.uid, sha:(.meta | vsha), sub:(.readySubstate // null)})}) | from_entries' 2>/dev/null)" || recent=""
  fi
  if [ -z "$recent" ] || ! printf '%s' "$recent" | jq -e 'type == "object"' >/dev/null 2>&1; then recent='{}'; partial=true; fi
  [ "$partial" = false ] || echo "vercel: the newest builds could not be read; the list shows the live deploys only" >&2
  local rows
  local slug; slug="$(vercel_slug)"
  rows="$(printf '%s' "$projects" | jq --slurpfile r <(repos_json) --argjson recent "$recent" --argjson partial "$partial" --arg slug "$slug" "$VERCEL_PHASE$VERCEL_META"'[.[] |
    ((.link // null) | if . then {repo:'"$GITHOST_VERCEL_LINK_JQ"', ref:(.productionBranch // "main"),
      } else null end) as $live |
    ($r[0][.name] // null) as $known |
    (((.targets.production.alias // []) | map(select(endswith(".vercel.app")|not)) | .[0]) // null) as $domain |
    {name, id:.name, auto:(.link != null), paused:(.paused // false),
     repo:(if $known.repo then (if $known.type == "gitlab" then $known.repo else "\($known.org)/\($known.repo)" end) else $live.repo end),
     ref:($known.ref // (.link.productionBranch // null)),
     # Only a repo written down deploys. A project connected to Git without one is shown, not
     # built from its live link (repoUnknown): write it down with `deploys vercel map` first.
     deployable:($known.repo != null), repoUnknown:($known.repo == null and $live != null),
     domain:$domain,
     # The folder of a monorepo this project builds from: only commits that touch it (or shared code) wait for it.
     rootDir:(.rootDirectory // "" | if . == "" then null else . end),
     url:(($domain // .targets.production.alias[0]?) // null | if . then "https://\(.)" else null end),
     # The project page at Vercel (null when the slug of the team could not be read).
     dashboardUrl:(if $slug == "" then null else "https://vercel.com/\($slug)/\(.name)" end),
     lastAt:(.targets.production.createdAt // null | if . then (. / 1000 | floor) else null end),
     lastState:(.targets.production.readyState // null), liveAt:(.targets.production.readyAt // null | if . then (. / 1000 | floor) else null end),
     lastSha:(.targets.production.meta // {} | vsha),
     lastMsg:(.targets.production.meta // {} | vmsg | if . then split("\n")[0] else null end),
     # Who started the live deploy (the Vercel user only: a commit author may not be the one who deployed); and how (git, cli, hook).
     lastBy:((.targets.production.creator.username // null)
             | if . == null then null else (tostring | gsub("[^A-Za-z0-9._@+-]"; "") | if . == "" then null else . end) end),
     lastSource:(.targets.production.source // null | if . == null then null else (tostring | gsub("[^A-Za-z0-9._-]"; "") | if . == "" then null else . end) end),
     latestState:($recent[.name].state // null),
     # Not among the newest builds read: the production deploy is the newest one known.
     latestId:($recent[.name].id // .targets.production.id // null),
     latestSha:($recent[.name].sha // (.targets.production.meta // {} | vsha)),
     fetchError:null}
    + (if $partial then {partial:true} else {} end)
    # A finished production build that does not serve yet (readySubstate STAGED). "?": the newest build is not the
    # live one and the list did not say which of the two cases it is (asked below).
    + ((.targets.production.id // null) as $l | ($recent[.name] // {}) as $n
       | if ($partial | not) and $n.state == "READY" and ($n.sub == "STAGED" or ($n.sub == null and $l != null and $n.id != $l))
         then {staged:(if $n.sub == "STAGED" then $n.id else "?" end)} else {} end)
    # A build under way in either the newest attempt or the production target counts.
    | ([.latestState, .lastState] | map(vphase)) as $ph
    | . + {phase:(if ($ph | index("building")) then "building" elif ($ph | index("queued")) then "queued"
                  else ((.latestState // .lastState) | vphase) end)}] | sort_by((.name // "") | ascii_downcase)')" || return 1
  # Only after a rollback, with auto-assignment off or behind Deployment Checks; so usually no call at all.
  local n was d
  while IFS=$'\t' read -r n was; do
    [ -n "$n" ] || continue
    # Unreadable: the "?" stays (not live yet, id unknown), never a build that looks live.
    d="$(vercel_staged_of "$n" 2>/dev/null)" || { echo "Vercel: could not tell which build of $n is staged, or about its checks" >&2; continue; }
    rows="$(jq --arg n "$n" --arg w "$was" --arg d "${d%%$'\t'*}" --arg c "${d#*$'\t'}" "$VERCEL_CHECKS"'vstaged($n; $w; $d; $c)' <<<"$rows")"
  done < <(jq -r '.[] | select(.staged) | "\(.name)\t\(.staged)"' <<<"$rows")
  printf '%s\n' "$rows"
}

# The list: of the chosen team, and with extra teams theirs too, every row with its `team`.
vercel_json() {
  local extras rows more t main
  rows="$(vercel_json_team)" || return 1
  extras="$(vercel_extra_teams)"
  [ -n "$extras" ] || { printf '%s\n' "$rows"; return 0; }
  main="$(vercel_team)" || return 1
  rows="$(jq --arg t "$main" 'map(. + {team:(if $t == "" then null else $t end)})' <<<"$rows")"
  for t in $extras; do
    if ! more="$(DEPLOYS_VERCEL_TEAM="$t" vercel_json_team)"; then
      echo "Vercel: could not read team $t (its projects are left out of the list)" >&2; continue
    fi
    vercel_teams_note "$(jq -c --arg t "$t" --slurpfile a <(printf '%s' "$rows") '[$a[0][].name] as $have
      | map(select(.name as $n | $have | index($n) | not) | {key:.name, value:$t}) | from_entries' <<<"$more")" "$t"
    local dup; dup="$(jq -r --slurpfile a <(printf '%s' "$rows") '[.[].name] - ([.[].name] - [$a[0][].name]) | join(", ")' <<<"$more")"
    [ -z "$dup" ] || echo "Vercel: team $t also has $dup; only the first one is listed (DEPLOYS_VERCEL_TEAM=$t for the other)" >&2
    rows="$(jq -n --arg t "$t" --slurpfile a <(printf '%s' "$rows") --slurpfile b <(printf '%s' "$more") '[$a[0][].name] as $have
      | $a[0] + [$b[0][] | select(.name as $n | $have | index($n) | not) | . + {team:$t}] | sort_by((.name // "") | ascii_downcase)')"
  done
  printf '%s\n' "$rows"
}

# Exit 1: no such project. Exit 2: Vercel could not be asked (the reason on stderr), which is not
# "not found".
vercel_has() {
  valid_project "${1:-}" || return 1
  local e rc=0 t; e="$(mktemp)"
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "$1")}"
  vercel_call "/v9/projects/$1" >/dev/null 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then rm -f "$e"; echo "$1"; return 0; fi
  # Not in that team: one of the extra ones may have it (never listed yet).
  if grep -qiE 'not found|\(404\)' "$e"; then
    for t in $(vercel_extra_teams); do
      if DEPLOYS_VERCEL_TEAM="$t" vercel_call "/v9/projects/$1" >/dev/null 2>&1; then
        vercel_teams_note "$(jq -nc --arg p "$1" --arg t "$t" '{($p):$t}')"; rm -f "$e"; echo "$1"; return 0
      fi
    done
  fi
  if grep -qiE 'not found|\(404\)' "$e"; then rm -f "$e"; return 1; fi
  cat "$e" >&2; rm -f "$e"; return 2
}

vercel_project_ok() { case "${1:-}" in ''|*[!A-Za-z0-9._-]*) die "Vercel: \"${1:-}\" is not a project name or id" ;; esac; }

# vercel_env_names <project id>: [{key, targets}] of the project's variables. The answer may carry values: only key and
# target are taken, in the same pipe, so nothing else is kept (lib/envdiff.sh). Optional function of the provider contract.
vercel_env_names() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  vercel_project_ok "${1:-}"
  vercel_call "/v10/projects/$1/env" | jq -ce '(.envs | if type == "array" then . else error("no envs") end) | [.[] | {key:.key, targets:((.target // []) | if type == "array" then . else [.] end)}]' \
    || return 1
}

# vercel_env_ages <project id>: [{key, targets, type, updatedAt, createdAt}] (Unix seconds) of the project's variables,
# for `deploys env-age`. Like vercel_env_names, only these fields are taken in the same pipe: a value is never kept.
vercel_env_ages() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  vercel_project_ok "${1:-}"
  vercel_call "/v10/projects/$1/env" | jq -ce '(.envs | if type == "array" then . else error("no envs") end) | [.[] | {key:.key, targets:((.target // []) | if type == "array" then . else [.] end),
      type:(.type // null), updatedAt:(((.updatedAt // .createdAt // 0) / 1000) | floor), createdAt:(((.createdAt // 0) / 1000) | floor)}]' \
    || return 1
}

# deployId<TAB>phase<TAB>raw state of one deployment. A blocked one also says why, on stderr.
vercel_status() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  case "${2:-}" in ''|*[!A-Za-z0-9_-]*) die "Vercel: \"${2:-}\" is not a deployment id" ;; esac
  local d; d="$(vercel_call "/v13/deployments/${2:?deployment id}")" || return
  printf '%s' "$d" | jq -r "$VERCEL_PHASE$VERCEL_CHECKS"'if (.id // .uid) == null then error("Vercel: no deployment in the answer") else
        vraw as $r | vheld as $h | "\(.id // .uid)\t\(vline((.readyState // .status) | vphase // "") | if $r == "STAGED" and $h == "" then sub("\tREADY"; "\tSTAGED") else . end)" end' || return
  vercel_blocked_note <<< "$d"
}

# The newest deployment of a project: production, or any target with --preview. "none" if there is none.
vercel_latest() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  local tgt="&target=production"; [ "${2:-}" = --preview ] && tgt=""
  local line; line="$(vercel_call "/v6/deployments?app=$(vuri "$1")&limit=1$tgt" \
    | jq -r "$VERCEL_PHASE"'if (.deployments | type) != "array" then error("Vercel: no deployment list in the answer") else . end
        | .deployments[0] // null | if . == null then "none\t\tnone" else "\(.uid)\t\(.state | vphase // "")\t\(.state // "?")" end')" || return
  # The list does not say why one is blocked, nor whether production serves a ready one (STAGED); the deployment does.
  local st="${line##*$'\t'}"
  if [ "$st" = BLOCKED ] || { [ "$st" = READY ] && [ -n "$tgt" ]; }; then vercel_status "$1" "${line%%$'\t'*}"; else printf '%s\n' "$line"; fi
}

# vercel_cli_previews <project>: the newest preview deployment per pull request (per branch when
# no PR is named): [{id, pr, branch, url, state, phase, at}]. Vercel does not say whether the PR is
# still open; the list is what the newest 50 deployments hold.
vercel_cli_previews() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  vercel_call "/v6/deployments?app=$(vuri "${1:?project}")&limit=50" | jq "$VERCEL_PHASE$VERCEL_META"'if (.deployments | type) != "array" then error("Vercel: no deployment list in the answer") else . end
    | (if (.deployments | length) >= 50 then ("Vercel: only the newest 50 deployments were read\n" | stderr) else empty end), .
    | objects | [.deployments[]
      | select((.target // "preview") != "production")
      | {id:.uid, pr:(.meta.githubPrId // .meta.gitlabMergeRequestId // null), branch:(.meta.githubCommitRef // .meta.gitlabCommitRef // null),
         url:(if .url then "https://\(.url)" else null end), state, phase:(.state | vphase), at:((.created // 0) / 1000 | floor)}]
    | map(select(.pr != null or .branch != null)) | group_by(.pr // .branch) | map(max_by(.at)) | sort_by(-.at)'
}

vercel_cancel() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  local out st
  case "${2:-}" in ''|*[!A-Za-z0-9_-]*) die "Vercel: \"${2:-}\" is not a deployment id" ;; esac
  if ! out="$(vercel_call "/v12/deployments/${2}/cancel" --method PATCH)"; then
    st="$( (vercel_status "" "$2") 2>/dev/null | cut -f3)"
    case "$st" in READY*|STAGED*|ERROR|CANCELED|BLOCKED) die "Vercel: ${2} is already $st, there is nothing to cancel" ;; esac
    die "Vercel: could not cancel ${2}"
  fi
  # The answer is the deployment: one that had already finished was not canceled, whatever the PATCH said.
  st="$(echo "$out" | jq -r '.readyState // .status // empty' 2>/dev/null)"
  case "$st" in
    READY|ERROR|BLOCKED) die "Vercel: ${2} is already $st, there is nothing to cancel" ;;
  esac
  jq -nc --arg i "$2" --arg s "${st:-CANCELED}" "$VERCEL_PHASE"'{id:$i, state:$s, phase:($s | vphase)}'
}

# Production back to the previous ready production deployment.
# vercel_rollback_target <project>: the deployment a rollback would go back to, as JSON {id, sha, createdAt (epoch s),
# wasLive, liveId, projectId}; reads only. vercel_rollback uses it, so `deploys rollback <p> --dry-run` names the same one.
vercel_rollback_target() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  local p="${1:?project}" cur proj list t
  valid_project "$p" || die "Vercel: \"$p\" is not a project name"
  # "Before" means before the deployment that is live now, which after an earlier rollback or a
  # promotion is not always the newest one. One read of the project gives that and its id.
  proj="$(vercel_call "/v9/projects/$p")" || die "Could not read the Vercel project $p"
  cur="$(echo "$proj" | jq -r '.targets.production.id // empty' 2>/dev/null)"
  [ -n "$cur" ] || die "Vercel: could not tell which deployment of $p is live; nothing was rolled back"
  list="$(vercel_call "/v6/deployments?projectId=$p&target=production&state=READY&limit=20")" || die "Could not read the deployments of $p"
  # The live one is not among the 20 newest ready production deployments: "before it" cannot be
  # told from here, and guessing from the newest one would roll back relative to the wrong base.
  echo "$list" | jq -e --arg cur "$cur" '(.deployments // []) | map(.uid) | index($cur) != null' >/dev/null 2>&1 \
    || die "Vercel: the live deployment of $p is not among its 20 newest ready production deployments; nothing was rolled back"
  t="$(echo "$list" | jq -c --arg cur "$cur" --arg pid "$(echo "$proj" | jq -r '.id // empty' 2>/dev/null)" "$VERCEL_META"'.deployments as $d | (($d | map(.uid) | index($cur)) // 0) as $i
        | ($d[$i].meta // {} | vsha) as $sha
        # An older deploy of the same commit (a redeploy) would change nothing: skip to a different one.
        | ($d | to_entries | map(select(.key > $i) | .value)
           | map(select($sha == null or ((.meta // {} | vsha) // "") != $sha))
           # Vercel says when a build was never live (staged, not promoted): not a target.
           | map(select(.isRollbackCandidate != false)) | .[0]) as $t
        | if $t == null then empty else {id:$t.uid, sha:($t.meta // {} | vsha), createdAt:((($t.createdAt // $t.created // 0) / 1000) | floor),
            wasLive:$t.isRollbackCandidate, liveId:$cur, projectId:$pid} end')"
  [ -n "$t" ] || die "No earlier production deployment of $p to roll back to"
  echo "$t"
}

vercel_rollback() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  local p="${1:?project}" t prev pid err lock=""
  valid_project "$p" || die "Vercel: \"$p\" is not a project name"
  # The same lock as a deploy: a rollback must not run next to one.
  if declare -F start_lock >/dev/null; then lock="$(start_lock "vercel-$p")" || exit 1; fi
  if [ -n "${2:-}" ]; then
    case "$2" in *[!A-Za-z0-9_-]*) rm -f "$lock"; die "Not a deployment id: $2" ;; esac
    prev="$2"; pid="$(vercel_call "/v9/projects/$p" | jq -r '.id // empty')" || { rm -f "$lock"; die "Could not read the Vercel project $p"; }
    [ -n "$pid" ] || { rm -f "$lock"; die "Could not read the Vercel project $p"; }   # its name would get a 404 on the rollback endpoint
  else
    t="$(vercel_rollback_target "$p")" || { rm -f "$lock"; exit 1; }
    prev="$(jq -r .id <<<"$t")"
    # The project's id, not its name: Vercel answers 404 to a name on these endpoints.
    pid="$(jq -r '.projectId // empty' <<<"$t")"
  fi
  err="$(vercel_call "/v1/projects/${pid:-$p}/rollback/$prev" --method POST 2>&1 >/dev/null)" || {
    # No answer, HTTP 000 or 5xx: it may have gone through, so the lock stays until it ages out.
    [ -n "$(start_note "$err")" ] || rm -f "$lock"
    die "Vercel: rollback of $p failed${err:+ ($err)}$(start_note "$err" | sed 's/^/. /')"; }
  # Vercel moves production over after it has answered: ready only once production points there.
  local i now=""
  for i in 1 2 3 4 5; do
    now="$(vercel_call "/v9/projects/${pid:-$p}" 2>/dev/null | jq -r '.targets.production.id // empty' 2>/dev/null)" || now=""
    [ -n "$now" ] && [ "$now" != "$prev" ] || break
    [ "$i" = 5 ] || sleep 2
  done
  if [ "$now" = "$prev" ]; then jq -nc --arg i "$prev" '{id:$i, state:"READY", phase:"ready"}'
  else jq -nc --arg i "$prev" '{id:$i, state:"ROLLING_BACK", phase:"building"}'; fi
}

# The team's slug, or a personal account's user name: the path of the dashboard pages. Kept with the
# team it belongs to in vercel-slug, so a list asks once and a team change asks again. Empty when unknown.
vercel_slug() {
  local team slug f="$CONFIG_DIR/vercel-slug"
  team="$(vercel_team 2>/dev/null)" || team=""
  if [ -s "$f" ] && [ "$(cut -f1 "$f")" = "$team" ]; then cut -f2 "$f"; return; fi
  if [ -n "$team" ]; then slug="$(vercel_call "/v2/teams/$team" 2>/dev/null | jq -r '.slug // empty' 2>/dev/null || true)"
  else slug="$(vercel_call "/v2/user" 2>/dev/null | jq -r '.user.username // empty' 2>/dev/null || true)"; fi
  case "$slug" in ""|*[!A-Za-z0-9._-]*) return 0 ;; esac
  printf '%s\t%s\n' "$team" "$slug" > "$f" 2>/dev/null || true
  echo "$slug"
}

# The site, or with --dashboard the project's page at Vercel.
vercel_url() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  local p="$1" slug
  valid_project "$p" || die "Vercel: \"$p\" is not a project name"
  if [ "${2:-}" = "--dashboard" ]; then
    slug="$(vercel_slug)"
    [ -n "$slug" ] || die "Could not read the Vercel team or user name for the dashboard address"
    echo "https://vercel.com/$slug/$p"
  else
    vercel_call "/v9/projects/$p" | jq -r '((.targets.production.alias // []) | map(select(endswith(".vercel.app")|not)) | .[0]) // (.targets.production.alias[0] // empty) | "https://\(.)"'
  fi
}

# A token from vercel.com/account/settings/tokens (scope: the team, with an expiry), read from stdin.
# Tried first, saved only when Vercel takes it: a typo must not replace a working token.
vercel_set_key() {
  local key
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys vercel set-key"
  key_shape_ok "$key" || die "That does not look like a Vercel token"
  ( VERCEL_TOKEN="$key" vercel_run whoami </dev/null >/dev/null 2>&1 ) || die "Vercel did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$VERCEL_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  # The remembered team belongs to the old token's account: it is looked up again on the next call.
  rm -f "$CONFIG_DIR/vercel-team" "$CONFIG_DIR/vercel-slug" "$CONFIG_DIR/vercel-teams" "$CONFIG_DIR/vercel-project-teams.json"
  echo "Saved. Vercel commands now use this token instead of the CLI login."
}

# Written with printf, not jq: doctor has to work when jq is missing.
vercel_doctor() {
  local cli=false vapi=false vlogin=false e="" why=""
  # Each vercel run is a Node start of a second or so: without the CLI, none.
  if type -P vercel >/dev/null 2>&1; then
    cli=true
    # vercel_run: with the CLI time limit, so a hanging CLI cannot block doctor.
    # Both at once: two Node starts side by side take the time of one.
    local af; af="$(mktemp)"
    ( vercel_run api --help </dev/null >/dev/null 2>&1 && echo ok > "$af" ) &
    if e="$(vercel_run whoami </dev/null 2>&1 >/dev/null)"; then vlogin=true; else why=",\"vercelError\":\"$(printf '%s' "$e" | sed '/^Vercel CLI /d' | tail -n 1 | tr -d '"\\\001-\037' | cut -c1-200)\""; fi
    wait
    [ ! -s "$af" ] || vapi=true
    rm -f "$af"
  fi
  printf '{"vercelCli":%s,"vercelApi":%s,"vercelLoggedIn":%s%s}\n' "$cli" "$vapi" "$vlogin" "$why"
}

# Lines for `deploys where`.
vercel_where() {
  local vu ef e; ef="$(mktemp)"
  vu="$(vercel_run whoami </dev/null 2>"$ef" | tail -n 1 || true)"
  if [ -z "$vu" ]; then
    # Offline is not logged out: only a login problem must send people to `vercel login`.
    e="$(sed '/^Vercel CLI /d;/^[[:space:]]*$/d' "$ef" | tail -n 1 | cut -c1-120)"
    case "$e" in ""|*[Ll]ogin*|*"logged in"*|*[Cc]redentials*|*[Tt]oken*|*401*|*403*) vu="not logged in" ;; *) vu="unknown, Vercel could not be asked ($e)" ;; esac
  fi
  rm -f "$ef"
  printf '%-13s%s\n' "vercel team" "$(cat "$CONFIG_DIR/vercel-team" 2>/dev/null || echo "not chosen yet")" "vercel user" "$vu"
}

# The last n deploys: when, target, state, commit, source, build time.
vercel_history() {
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "${1:-}")}"
  vercel_call "/v6/deployments?app=$(vuri "$1")&limit=$2" | jq -r "$VERCEL_META"'.deployments[]
    | [(if .created then .created/1000 | strftime("%Y-%m-%d %H:%M") else null end), (.target // "preview"), .state,
       (((.meta // {} | vsha) // "")[0:7]), (.source // ""),
       (if .ready and .buildingAt then "\(((.ready - .buildingAt)/1000) | floor)s" else "" end),
       # Who started it: the Vercel user, else the commit author GitHub names (a push deploys as its author).
       ((.creator.username // .meta.githubCommitAuthorLogin // "") | tostring | gsub("[^A-Za-z0-9._@+-]"; ""))]
    # "-" for an empty field: BSD column merges empty fields and would shift the row.
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tTARGET\tSTATE\tCOMMIT\tSOURCE\tBUILD\tBY\n'; cat) | table
}

# Usage lines for the verbs that take more than a project.
vercel_usage() {  # <argc> <verb>
  case "$2" in
    map) usage_if_short "$1" 4 "vercel map <project> <owner/repo> [branch]" ;;
    cancel|status) usage_if_short "$1" 3 "vercel $2 <deployment id>" ;;
  esac
}

# ---------- Commands people type (deploys vercel <verb>), kept as they always were ----------

vercel_cli_list() {
  vercel_all_projects | jq -r '.[] | [.name, (if .link then "AUTO (\(.link | '"$GITHOST_VERCEL_LINK_JQ"'))" else "manual" end)] | @tsv' \
    | table
}

# vercel deploy <project> [--preview] [--sha <commit>] [--wait [--timeout <time, like 90s or 30m>]]
vercel_cli_deploy() {
  local target="$1" pv="" sha="" wait_="" tmo="" out did; shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) pv=1;; --wait) wait_=1;;
      --sha) [[ "${2:-}" =~ ^[0-9a-fA-F]{4,40}$ ]] || die "--sha needs a commit hash (4 to 40 hex characters)"; sha="$2"; shift;;
      --timeout) tmo="$(duration_s "${2:-}")" || die "Usage: deploys vercel deploy <project> --wait --timeout <time, like 90s or 30m>"; shift;;
      *) die "Unknown option $1. Usage: deploys vercel deploy <project> [--preview] [--sha <commit>] [--wait [--timeout <seconds>]]";;
    esac; shift
  done
  out="$(vercel_start "$target" "$pv" "$sha")"
  echo "$out" | jq -r '"Vercel: deploy started -> \(.url) (\(.state))"'
  # Follow exactly this deploy, not "the newest one", until it is live or failed.
  # `watch` follows it, with its give-up after five failed questions in a row (exit 3) and, with
  # --timeout, after that many seconds (exit 4).
  if [ -n "$wait_" ]; then
    did="$(echo "$out" | jq -r .id)"
    exec "$SELF" watch "vercel:$target" "$did" ${pv:+--preview} ${tmo:+--timeout "${tmo}s"}
  fi
}

vercel_cli_status() {
  case "${1:-}" in ''|*[!A-Za-z0-9_-]*) die "Usage: deploys vercel status <deployment id>" ;; esac
  vercel_call "/v13/deployments/${1:?deployment id}" \
    | jq "$VERCEL_PHASE$VERCEL_CHECKS"'{id, url:("https://" + .url), state:vraw, error:((if (.readyState // .status) == "BLOCKED" then .readyStateReason else null end) // .errorMessage // null), checks:(vheld | if . == "" then null else . end)}'
}

vercel_cli_cancel() { vercel_cancel "${2:+$1}" "${2:-${1:?deployment id}}"; }   # "cancel <project> <id>" passes both

# vercel team add|remove <id>: a further team shown side by side with the chosen one.
vercel_cli_team_more() {  # add|remove <id> [check: 1|""]
  local verb="$1" id="${2:-}" f="$CONFIG_DIR/vercel-teams"
  { [ -n "$id" ] && valid_team "$id"; } || die "Usage: deploys vercel team add|remove <team id> [--no-check] (letters, digits, _ and -)"
  if [ "$verb" = add ]; then
    [ "$id" != "$(cat "$CONFIG_DIR/vercel-team" 2>/dev/null)" ] || die "Vercel: $id is the chosen team already"
    ! grep -qxF -- "$id" "$f" 2>/dev/null || { echo "Vercel team $id is shown already"; return 0; }
    if [ -n "${3:-}" ]; then vercel_api_raw "/v2/teams/$id" >/dev/null 2>&1 || die "Vercel does not know team $id here (or could not be asked). Check the id (vercel teams ls), or keep it unchecked: deploys vercel team add $id --no-check"; fi
    [ "$(cat "$f" 2>/dev/null | grep -c .)" -lt 9 ] || die "Vercel: at most 9 extra teams"
    echo "$id" >> "$f"; echo "Vercel team $id is shown too"
  else
    grep -qxF -- "$id" "$f" 2>/dev/null || die "Vercel: $id is not one of the extra teams"
    grep -vxF -- "$id" "$f" > "$f.tmp" || true
    mv "$f.tmp" "$f"; vercel_teams_note '{}' "$id"; echo "Vercel team $id is no longer shown"
  fi
}

# vercel team [<id>] [--no-check]: a new id is asked of Vercel first, so a typo is not kept
# (--no-check keeps it unasked, e.g. offline).
vercel_cli_team() {
  local id="" chk=1 a sub="" t
  for a in "$@"; do case "$a" in --no-check) chk="" ;; add|remove) if [ -z "$sub$id" ]; then sub="$a"; else id="$a"; fi ;; *) id="$a" ;; esac; done
  [ -z "$sub" ] || { vercel_cli_team_more "$sub" "$id" "$chk"; return; }
  if [ -n "$id" ]; then
    valid_team "$id" || die "A team id has letters, digits, _ and - only"
    if [ -n "$chk" ]; then vercel_api_raw "/v2/teams/$id" >/dev/null 2>&1 || die "Vercel does not know team $id here (or could not be asked). Check the id (vercel teams ls), or keep it unchecked: deploys vercel team $id --no-check"; fi
    printf '%s' "$id" > "$CONFIG_DIR/vercel-team"; echo "Vercel team set to $id"
  else
    vercel_team; echo
    for t in $(vercel_extra_teams); do echo "also: $t"; done
  fi
}

# Say by hand where a project deploys from, for one disconnected before this tool knew it.
# vercel map <p> <owner/repo> [<branch>] [--no-check]: the project is asked of Vercel first.
vercel_cli_map() {
  local chk=1 a rest=()
  for a in "$@"; do case "$a" in --no-check) chk="" ;; *) rest+=("$a") ;; esac; done
  set -- ${rest[@]+"${rest[@]}"}
  local p="${1:?project}" r="${2:?owner/repo}" ref="${3:-main}" rid=""
  vercel_project_ok "$p"
  local DEPLOYS_VERCEL_TEAM="${DEPLOYS_VERCEL_TEAM:-$(vercel_team_of "$p")}"
  if [ -n "$chk" ]; then vercel_call "/v9/projects/$p" >/dev/null 2>&1 || die "Vercel has no project $p in this team (or could not be asked). Check the name (deploys vercel list), or keep it unchecked: deploys vercel map $p $r $ref --no-check"; fi
  case "$r" in */*) ;; *) die "Give the repo as owner/name";; esac
  if [ "$(githost_of "$r")" = gitlab ]; then
    # GitLab: host/group/name (or its URL). Vercel deploys it by project id.
    local glh glp pid
    read -r glh glp < <(githost_split "$r"); r="$glh/$glp"
    pid="$(gitlab_project_id "$r" || true)"; [ -n "$pid" ] || die "GitLab project $r not found (is glab logged in, or GITLAB_TOKEN set?)"
    vercel_repos_edit --arg p "$p" --arg r "$r" --arg ref "$ref" --argjson pid "$pid" \
      '.[$p] = ({type:"gitlab", repo:$r, projectId:$pid, ref:$ref} + (if .[$p].offAt then {offAt:.[$p].offAt} else {} end))' \
      || die "Vercel: could not write $REPOS; nothing was changed"
    echo "Vercel: $p deploys from $r ($ref)"; return 0
  fi
  type -P gh >/dev/null 2>&1 && rid="$(gh api "repos/$r" --jq .id 2>/dev/null || true)"
  # The whole entry is replaced: an old repoId would win over the new repo name.
  vercel_repos_edit --arg p "$p" --arg o "${r%%/*}" --arg n "${r#*/}" --arg ref "$ref" --arg rid "$rid" \
    '.[$p] = ({org:$o, repo:$n, ref:$ref} + (if .[$p].offAt then {offAt:.[$p].offAt} else {} end)
              + (if $rid != "" then {repoId:($rid|tonumber)} else {} end))' \
    || die "Vercel: could not write $REPOS; nothing was changed"
  echo "Vercel: $p deploys from $r ($ref)"
}
