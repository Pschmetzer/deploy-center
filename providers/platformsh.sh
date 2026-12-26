#!/bin/bash
# providers/platformsh.sh — the Platform.sh (now Upsun) provider for `deploys` (opt-in: deploys providers enable platformsh).
#
# Platform.sh builds what is pushed to a project's git repository. From here the API can read projects, their
# production environment (the default branch) and its activities, redeploy that environment with the code it has,
# cancel an activity and read its log. It never builds another commit: there is no --sha.
#
# Auth: a long-lived API token is exchanged for a short-lived access token (POST /oauth2/token, grant_type
# api_token, as the public client platform-api-user, like Upsun's own SDK). Both go to curl on stdin only, the
# access token is kept in a shell variable for one command and never written anywhere.
# Paths and fields are those of Platform.sh's and Upsun's own clients (platformsh-client-php, upsun-sdk-php).
#
# Contract (docs/PROVIDERS.md): platformsh_meta, _ready, _json, _has, _off, _deploy_json, _status, _latest,
# _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: PLATFORMSH_CLI_TOKEN or UPSUN_CLI_TOKEN, else the keychain item deploy-center-platformsh.

PLATFORMSH_KEYCHAIN="deploy-center-platformsh${KC_SUFFIX:-}"
PLATFORMSH_API="${PLATFORMSH_API:-https://api.upsun.com}"
PLATFORMSH_AUTH="${PLATFORMSH_AUTH:-https://auth.upsun.com}"
# The addresses the tokens go to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending a token in the clear.
case "$PLATFORMSH_API" in https://*) ;; *) echo "Platform.sh: PLATFORMSH_API must be an https:// address; it is not used" >&2; PLATFORMSH_API="https://refused.invalid" ;; esac
case "$PLATFORMSH_AUTH" in https://*) ;; *) echo "Platform.sh: PLATFORMSH_AUTH must be an https:// address; it is not used" >&2; PLATFORMSH_AUTH="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _platformsh_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_platformsh_h" ] || . "$_platformsh_h"; unset _platformsh_h; }

platformsh_key() {
  local k=""
  if declare -F key_of >/dev/null; then k="$(key_of platformsh)" || k=""
  elif [ -n "${PLATFORMSH_CLI_TOKEN:-}" ]; then k="$PLATFORMSH_CLI_TOKEN"
  elif [ -n "${UPSUN_CLI_TOKEN:-}" ]; then k="$UPSUN_CLI_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$PLATFORMSH_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Platform.sh token. Create an API token in the Console (My profile, API tokens), then: pbpaste | deploys platformsh set-key (or set PLATFORMSH_CLI_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# platformsh_exchange: the access token for one command, on stdout; on failure the reason on stderr, rc 1.
# The API token goes to curl in its config on stdin. The answer holds the access token: it is never printed
# as an error text.
platformsh_exchange() {
  local k q out code rc=0 xt="" err why=""
  case $- in *x*) xt=1; set +x ;; esac
  k="$(platformsh_key)" || return 1
  declare -F curl_cfg_quote >/dev/null || { echo "Platform.sh: lib/http.sh is missing" >&2; return 1; }
  q="$(curl_cfg_quote "$k")" || { echo "Platform.sh: the token has a line break or control character in it: set it again without" >&2; return 1; }
  err="$(umask 077; mktemp)"
  out="$(printf 'user = "platform-api-user:"\ndata-urlencode = "grant_type=api_token"\ndata-urlencode = "client_id=platform-api-user"\ndata-urlencode = "api_token=%s"\n' "$q" \
    | curl -sS -A "deploy-center-cli" --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 30 -X POST \
      -H "Accept: application/json" -K - -w '\n%{http_code}' "$PLATFORMSH_AUTH/oauth2/token" 2>"$err")" || { rc=$?; out=$'\n000'; }
  code="${out##*$'\n'}"; out="${out%$'\n'*}"
  [ -z "$xt" ] || set -x  # secrets-ok: restores a trace the caller had on
  if [[ "$code" != 2* ]]; then
    case "$code" in
      000) why="no answer: $(tail -n 1 "$err")" ;;
      400|401|403) why="the token is wrong or revoked: pbpaste | deploys platformsh set-key" ;;
      429) why="rate limit: try again in a minute" ;;
      *) why="could not log in" ;;
    esac
    rm -f "$err"
    echo "Platform.sh POST /oauth2/token -> HTTP $code ($why)" >&2; return 1
  fi
  rm -f "$err"
  printf '%s' "$out" | jq -er '.access_token | strings | select(test("^[A-Za-z0-9._~+/=-]+$"))' 2>/dev/null \
    || { echo "Platform.sh answered without an access token" >&2; return 1; }
}

# platformsh_login: fill PSH_ACCESS (a local of the calling function) once.
platformsh_login() {
  [ -n "${PSH_ACCESS:-}" ] || PSH_ACCESS="$(platformsh_exchange)"
  [ -n "$PSH_ACCESS" ]
}

# platformsh_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
platformsh_call() {
  local e rc=0 PSH_ACCESS="${PSH_ACCESS:-}"
  declare -F http_call >/dev/null || { echo "Platform.sh: lib/http.sh is missing" >&2; return 1; }
  platformsh_login || return 1
  e="$(mktemp)"
  # local, not a prefix assignment: a prefix would export the token into the environment of curl and jq.
  local HTTP_AUTH="Authorization: Bearer $PSH_ACCESS" HTTP_FIX="pbpaste | deploys platformsh set-key"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Platform.sh" "$1" "$PLATFORMSH_API$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# Project ids and activity ids are letters and digits.
platformsh_valid() { case "$1" in ''|-*|*[!A-Za-z0-9-]*) return 1 ;; esac; }

# platformsh_path <href>: the path and query of a link the API gave, to be asked on PLATFORMSH_API. The host of a
# link is never used, so the access token only goes to the address set here.
platformsh_path() {
  local h="$1"
  case "$h" in
    https://*) h="${h#https://}"; case "$h" in */*) h="/${h#*/}" ;; *) return 1 ;; esac ;;
    /*) ;;
    *) return 1 ;;
  esac
  # curl reads [] and {} in a URL as patterns.
  h="${h//\[/%5B}"; h="${h//\]/%5D}"; h="${h//\{/%7B}"; h="${h//\}/%7D}"
  case "$h" in *[[:space:][:cntrl:]]*|*/../*|*/..) return 1 ;; esac
  printf '%s' "$h"
}

# Activity states: pending, scheduled, staged, in_progress, complete, cancelled; a complete one has a result.
PLATFORMSH_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif .state == "pending" or .state == "scheduled" or .state == "staged" then "queued"
    elif .state == "in_progress" then "building"
    elif .state == "cancelled" then "canceled"
    elif .state == "complete" then (if .result == "success" then "ready" elif .result == "failure" then "failed" else null end)
    else null end;
  def raw: if .state == "complete" then (.result // "complete") else (.state // "unknown") end;
  # What puts code or settings live. Crons, backups and the like are not deploys.
  def is_deploy: (.type // "") | test("^environment[.](push|redeploy|deploy|merge|activate|synchronize|initialize)$");
  def routes: [(._links["pf:routes"] // [])[] | .href // empty | select(test("^https://[A-Za-z0-9.-]+(/[A-Za-z0-9._~/-]*)?$"))];
  # A domain of your own before the addresses the platform makes up.
  def site: routes | (map(select(test("^https://[A-Za-z0-9.-]*[.](platformsh[.]site|upsun[.]app|upsunapp[.]com|tst[.]site)(/|$)") | not)) + .) | .[0] // null;
'
# Named in the query, so crons and backups do not push the deploys out of the newest <count> activities.
PLATFORMSH_TYPES='type=environment.push&type=environment.redeploy&type=environment.deploy&type=environment.merge&type=environment.activate&type=environment.synchronize&type=environment.initialize'

platformsh_meta() {
  printf '{"id":"platformsh","label":"Platform.sh","noun":"project","deployMeans":"restart","defaultOn":false,"keyEnv":["PLATFORMSH_CLI_TOKEN","UPSUN_CLI_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":true,"rollback":false,"logs":true,"preview":false}}\n' "$PLATFORMSH_KEYCHAIN"
}

platformsh_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && platformsh_key >/dev/null 2>&1; }

# platformsh_projects: every project the user can access as [{id, title}]. GET /users/me, then the user's
# extended access, page by page (at most 20). The titles come from the "ref:projects" links of each page.
platformsh_projects() {
  local PSH_ACCESS="${PSH_ACCESS:-}" uid path out refs r rp ids="" names="" n=0 seen=""
  platformsh_login || return 1
  out="$(platformsh_call GET "/users/me")" || return 1
  uid="$(printf '%s' "$out" | jq -r '.id // empty')"
  platformsh_valid "$uid" || { echo "Platform.sh answered without a user" >&2; return 1; }
  path="/users/$uid/extended-access?filter%5Bresource_type%5D=project"
  while [ -n "$path" ]; do
    n=$((n + 1))
    [ "$n" -le 20 ] || { echo "Platform.sh: more than 20 pages of projects; not all were read" >&2; return 1; }
    case "$seen" in *"|$path|"*) echo "Platform.sh: the project list repeats a page; not all projects were read" >&2; return 1 ;; esac
    seen="$seen|$path|"
    out="$(platformsh_call GET "$path")" || return 1
    printf '%s' "$out" | jq -e '.items | type == "array"' >/dev/null 2>&1 || { echo "Platform.sh answered without a project list" >&2; return 1; }
    ids="$ids$(printf '%s' "$out" | jq -c '.items[] | select(.resource_type == "project") | {id:.resource_id}')"$'\n'
    refs="$(printf '%s' "$out" | jq -r '(._links // {}) | to_entries[] | select(.key | startswith("ref:projects:")) | .value.href // empty')"
    while IFS= read -r r; do
      [ -n "$r" ] || continue
      rp="$(platformsh_path "$r")" || continue
      # A title that cannot be read leaves the project in the list, under its id.
      r="$(platformsh_call GET "$rp" 2>/dev/null)" || continue
      names="$names$(printf '%s' "$r" | jq -c 'objects | to_entries[] | select(.value | type == "object") | {id:.key, title:.value.title}' 2>/dev/null)"$'\n'
    done <<<"$refs"
    r="$(printf '%s' "$out" | jq -r '._links.next.href // empty')"
    path=""
    [ -z "$r" ] || path="$(platformsh_path "$r")" || { echo "Platform.sh: odd next page link; not all projects were read" >&2; return 1; }
  done
  printf '%s\n%s' "$ids" "$names" | jq -cs '(map(select(.title)) | map({(.id): .title}) | add // {}) as $t
    | map(select(has("title") | not) | .id) | unique | map({id:., title:($t[.] // .)})'
}

platformsh_has() {
  local l id
  [ -n "$1" ] || return 1
  l="$(platformsh_projects)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select(.title == $n or .id == $n) | .id')"
  [ -n "$id" ] || return 1
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Platform.sh projects are named \"$1\"; use the project id: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}

# platformsh_project <id>: the project's own document.
platformsh_project() {
  local out
  out="$(platformsh_call GET "/projects/$1")" || return 1
  printf '%s' "$out" | jq -e '.default_branch | type == "string" and length > 0' >/dev/null 2>&1 \
    || { echo "Platform.sh answered without a project for $1" >&2; return 1; }
  printf '%s' "$out"
}

# platformsh_env_path <project id> [project document]: /projects/<id>/environments/<default branch>
platformsh_env_path() {
  local p="${2:-}" b
  [ -n "$p" ] || p="$(platformsh_project "$1")" || return 1
  b="$(printf '%s' "$p" | jq -r '.default_branch | @uri')"
  case "$b" in ''|.|..) echo "Platform.sh: odd default branch" >&2; return 1 ;; esac
  printf '/projects/%s/environments/%s' "$1" "$b"
}

# platformsh_activities <environment path> <n>: the newest deploy activities, newest first.
platformsh_activities() {
  local out
  out="$(platformsh_call GET "$1/activities?$PLATFORMSH_TYPES&count=$2")" || return 1
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Platform.sh answered without an activity list" >&2; return 1; }
  printf '%s' "$out" | jq -c "$PLATFORMSH_JQ"'[.[] | select(is_deploy)] | sort_by(.created_at) | reverse'
}

# platformsh_row <project id>: one JSON line for the list, {id, project, env, acts} or {id, err}.
platformsh_row() {
  local p ep env acts
  p="$(platformsh_project "$1")" && ep="$(platformsh_env_path "$1" "$p")" && env="$(platformsh_call GET "$ep")" \
    && printf '%s' "$env" | jq -e '.id | type == "string"' >/dev/null && acts="$(platformsh_activities "$ep" 10)" || return 1
  printf '%s\n%s\n%s\n' "$p" "$env" "$acts" | jq -cs --arg i "$1" '{id:$i, project:.[0], env:.[1], acts:.[2]}'
}

platformsh_json() {
  local PSH_ACCESS="" l id rows="" tmpd lim=4 n=0 pids=() d
  platformsh_login || die "Could not list Platform.sh projects"
  l="$(platformsh_projects)" || die "Could not list Platform.sh projects"
  # Three reads per project, four projects at a time (DEPLOYS_PARALLEL).
  tmpd="$(mktemp -d)"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    n=$((n + 1))
    platformsh_valid "$id" || { jq -nc --arg i "$id" '{id:$i, err:"odd project id; not asked"}' > "$tmpd/$n"; continue; }
    (
      if d="$(platformsh_row "$id" 2>"$tmpd/$n.err")"; then printf '%s\n' "$d"
      else jq -nc --arg i "$id" --arg e "$(tail -n 1 "$tmpd/$n.err")" '{id:$i, err:(if $e == "" then "could not read the project" else $e end)}'; fi > "$tmpd/$n"
      rm -f "$tmpd/$n.err"
    ) &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$l" | jq -r '.[].id')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$l" | jq --slurpfile rows <(printf '%s' "$rows") "$PLATFORMSH_JQ"'
    ($rows | map({(.id): .}) | add // {}) as $by
    | [.[] | . as $s | ($by[$s.id] // {err:"could not read the project"}) as $x
      | ($x.project // {}) as $p | ($x.env // {}) as $e | ($x.acts[0]? // null) as $a
      | ($e | site) as $url
      | {name:($p.title // $s.title), id:$s.id, auto:null,
         deployable:(($e._links["#redeploy"].href // null) != null),
         paused:($e.status == "paused"),
         repo:null, ref:($p.default_branch // null),
         domain:(if $url then ($url | ltrimstr("https://") | split("/")[0]) else null end), url:$url,
         dashboardUrl:(($p._links["#ui"].href // $p.uri // "https://console.upsun.com") | if test("^https://") then . else null end),
         lastAt:(($a.created_at // null) | t), lastState:(if $a then ($a | raw) else null end),
         # The head commit of the environment is what is live only when the newest deploy succeeded.
         lastSha:(if ($a != null and ($a | phase) == "ready") then ($e.head_commit // null) else null end), lastMsg:null,
         fetchError:($x.err // null),
         phase:(if $x.err then null else ($a | phase) end),
         latestId:($a.id // null)}]
    | sort_by(.name | ascii_downcase)'
}

platformsh_off() { die "Platform.sh cannot turn deploys on push off from here: change the integration or stop pushing to the project"; }
platformsh_rollback() { die "Platform.sh cannot roll back from here: revert the commit and push, or restore a backup in the Console"; }

# platformsh_activity <project id> <activity id>
platformsh_activity() {
  local out
  platformsh_valid "${1:-}" && platformsh_valid "${2:-}" || die "Usage: status <project id> <activity id>"
  out="$(platformsh_call GET "/projects/$1/activities/$2")" || die "Platform.sh: could not read activity $2"
  printf '%s' "$out" | jq -e 'type == "object" and has("id") and has("state")' >/dev/null 2>&1 || die "Platform.sh answered without an activity for $2"
  printf '%s' "$out"
}

# platformsh_cancel <project id> <activity id>: only an activity that offers a cancel link.
platformsh_cancel() {
  local p="${1:-}" a="${2:-}" PSH_ACCESS="" cur href
  platformsh_valid "$p" || die "Platform.sh: \"$p\" is not a project id"
  platformsh_valid "$a" || die "Platform.sh: \"$a\" is not an activity id"
  platformsh_login || die "Platform.sh: could not log in"
  cur="$(platformsh_activity "$p" "$a")" || exit 1
  href="$(printf '%s' "$cur" | jq -r '._links["#cancel"].href // empty')"
  [ -n "$href" ] || die "Platform.sh: activity $a is $(printf '%s' "$cur" | jq -r '.state') and offers no cancel"
  href="$(platformsh_path "$href")" || die "Platform.sh: odd cancel link for $a"
  platformsh_call POST "$href" >/dev/null || die "Platform.sh: could not cancel activity $a"
  jq -nc --arg i "$a" '{id:$i, state:"cancelled", phase:"canceled", message:"Platform.sh is cancelling \($i)"}'
}

# platformsh_logs <project id> [lines] [activity id]: the end of an activity's log (the newest deploy by default).
platformsh_logs() {
  local p="${1:-}" n="${2:-200}" a="${3:-}" PSH_ACCESS="" ep acts cur href out
  platformsh_valid "$p" || die "Platform.sh: \"$p\" is not a project id"
  [ -z "$a" ] || platformsh_valid "$a" || die "Platform.sh: \"$a\" is not an activity id"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  platformsh_login || die "Platform.sh: could not log in"
  if [ -z "$a" ]; then
    ep="$(platformsh_env_path "$p")" || die "Platform.sh: could not read project $p"
    acts="$(platformsh_activities "$ep" 1)" || die "Platform.sh: could not read the activities of $p"
    a="$(printf '%s' "$acts" | jq -r '.[0].id // empty')"
    [ -n "$a" ] || die "Platform.sh: $p has no deploys yet"
    platformsh_valid "$a" || die "Platform.sh: \"$a\" is not an activity id"
  fi
  cur="$(platformsh_activity "$p" "$a")" || exit 1
  href="$(printf '%s' "$cur" | jq -r '._links.log.href // empty')"
  [ -n "$href" ] || die "Platform.sh: activity $a has no log"
  href="$(platformsh_path "$href")" || die "Platform.sh: odd log link for $a"
  case "$href" in *\?*) href="$href&" ;; *) href="$href?" ;; esac
  # The log of a running activity stays open: one try of 30 s, not three of 60.
  out="$(HTTP_MAX_TIME=30 DEPLOYS_RETRIES=0 platformsh_call GET "${href}start_at=0&max_items=0&max_delay=-1")" \
    || die "Platform.sh: could not read the log of $a (a running one can take too long: try again when it has ended)"
  # One JSON object per line, {"data":{"timestamp","message"}}. No control characters reach the terminal.
  printf '%s\n' "$out" | jq -Rr 'fromjson? | .data.message? // empty | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "") | rtrimstr("\n")' | tail -n "$n"
}

# platformsh_deploy_json <project id>: redeploy the production environment with the code it has.
platformsh_deploy_json() {
  local id="${1:-}" PSH_ACCESS="" lock="" ep env href out
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Platform.sh cannot deploy a preview from here" ;;
      --sha) die "Platform.sh cannot deploy a given commit from here: push it to the project" ;;
      --no-cache) die "Platform.sh cannot build without a cache from here" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <project id>" ;;
    esac; shift
  done
  platformsh_valid "$id" || die "Platform.sh: \"$id\" is not a project id"
  # The lock comes before the login: a second start right after this one sends nothing at all.
  if declare -F start_lock >/dev/null; then lock="$(start_lock "platformsh-$id")" || exit 1; fi
  platformsh_login || { rm -f "$lock"; die "Platform.sh: could not log in"; }
  # Read the environment first: a missing project or a rate limit ends here, before anything is started.
  ep="$(platformsh_env_path "$id")" || { rm -f "$lock"; die "Platform.sh: could not read project $id"; }
  env="$(platformsh_call GET "$ep")" || { rm -f "$lock"; die "Platform.sh: could not read the environment of $id"; }
  href="$(printf '%s' "$env" | jq -r '._links["#redeploy"].href // empty' 2>/dev/null)"
  [ -n "$href" ] || { rm -f "$lock"; die "Platform.sh: the production environment of $id cannot be redeployed (not active, or no permission)"; }
  href="$(platformsh_path "$href")" || { rm -f "$lock"; die "Platform.sh: odd redeploy link for $id"; }
  echo "Note: Platform.sh redeploys what is already there and builds nothing: your newest commit does not go live." >&2
  if ! out="$(start_post platformsh_call POST "$href" 2>&1)"; then
    start_unlock "$lock"; die "Platform.sh: redeploying $id failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -e '._embedded.activities[0].id | type == "string"' >/dev/null 2>&1 || die "Platform.sh answered without an activity for the redeploy of $id"
  printf '%s' "$out" | jq -c "$PLATFORMSH_JQ"'._embedded.activities[0] | (.state //= "pending") | {id:.id, url:null, state:raw, phase:phase}'
}

# One TSV line from an activity: <id> <phase> <state>.
platformsh_tsv() { jq -r "$PLATFORMSH_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(phase)\t\(raw)" end'; }

platformsh_status() { local m; m="$(platformsh_activity "${1:-}" "${2:-}")" || exit 1; printf '%s' "$m" | platformsh_tsv; }
platformsh_cli_status() { platformsh_activity "${1:-}" "${2:-}"; }

# platformsh_recent <project id> <n>: the newest deploy activities of the production environment.
platformsh_recent() {
  local PSH_ACCESS="" ep
  platformsh_valid "${1:-}" || die "Platform.sh: \"${1:-}\" is not a project id"
  platformsh_login || die "Platform.sh: could not log in"
  ep="$(platformsh_env_path "$1")" || die "Platform.sh: could not read project $1"
  platformsh_activities "$ep" "$2" || die "Platform.sh: could not read the activities of $1"
}
platformsh_latest() { local o; o="$(platformsh_recent "${1:-}" 1)" || exit 1; printf '%s' "$o" | jq -c '.[0] // null' | platformsh_tsv; }
platformsh_cli_latest() { platformsh_recent "${1:-}" 1; }

# platformsh_history <project id> [n]: the last n deploys as a table for `deploys history`. TRIGGER is the
# activity type; the activity list names no commit here, so COMMIT is "-".
platformsh_history() {
  local n="${2:-20}" out
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  out="$(platformsh_recent "${1:-}" "$n")" || exit 1
  printf '%s' "$out" | jq -r "$PLATFORMSH_JQ"'.[] | [(.created_at | t | if . then strftime("%Y-%m-%d %H:%M") else null end), raw, "",
      ((.type // "") | ltrimstr("environment.") | gsub("[^a-z_-]"; "")),
      ((.started_at | t) as $x | (.completed_at | t) as $y | if $x and $y then "\($y - $x)s" else "" end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

platformsh_url() {
  local PSH_ACCESS="" p ep env u=""
  platformsh_valid "${1:-}" || die "Platform.sh: \"${1:-}\" is not a project id"
  platformsh_login || die "Platform.sh: could not log in"
  p="$(platformsh_project "$1")" || die "Platform.sh: could not read project $1"
  if [ "${2:-}" != --dashboard ]; then
    ep="$(platformsh_env_path "$1" "$p")" && env="$(platformsh_call GET "$ep")" || die "Platform.sh: could not read the environment of $1"
    u="$(printf '%s' "$env" | jq -r "$PLATFORMSH_JQ"'site // empty')"
  fi
  [ -n "$u" ] || u="$(printf '%s' "$p" | jq -r '(._links["#ui"].href // .uri // "") | select(test("^https://[^[:space:]]+$"))')"
  echo "${u:-https://console.upsun.com}"
}

platformsh_setup_hint() { echo "create an API token in the Console (My profile, API tokens), then: pbpaste | deploys platformsh set-key   (or set PLATFORMSH_CLI_TOKEN)"; }

platformsh_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys platformsh set-key"
  key_shape_ok "$key" || die "That does not look like a Platform.sh API token"
  ( key_of() { printf '%s' "$key"; }; platformsh_exchange >/dev/null ) || die "Platform.sh did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$PLATFORMSH_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Platform.sh token saved and working."
}

platformsh_doctor() {
  local src="missing" ok=false err="" n=null e
  if [ -n "${PLATFORMSH_CLI_TOKEN:-}${UPSUN_CLI_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${PLATFORMSH_CLI_TOKEN_CMD:-}${UPSUN_CLI_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$PLATFORMSH_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(platformsh_projects 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"platformsh", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      projects:$n, expiresAt:null, rateLimit:null}'
}
