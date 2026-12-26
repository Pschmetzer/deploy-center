#!/bin/bash
# providers/scalingo.sh — the Scalingo provider for `deploys` (opt-in: deploys providers enable scalingo).
#
# What the API (Scalingo/go-scalingo) gives from here: the apps, their deployments and their link to a Git repository.
# "deploy" is a manual deployment of the linked branch; an app without a linked repository is deployed with git push
# and cannot be started from here. There is no rollback, no cancel and no preview.
#
# Contract (docs/PROVIDERS.md): scalingo_meta, _ready, _json, _has, _off, _deploy_json, _status, _latest, _cancel,
# _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: SCALINGO_API_TOKEN, else the keychain item deploy-center-scalingo. It is exchanged at auth.scalingo.com
# for a short-lived bearer token; both go to curl on stdin (lib/http.sh), never as an argument.
# Region: SCALINGO_REGION (default osc-fr1).

SCALINGO_KEYCHAIN="deploy-center-scalingo${KC_SUFFIX:-}"
SCALINGO_REGION="${SCALINGO_REGION:-osc-fr1}"
# The region becomes part of the host name the token goes to.
case "$SCALINGO_REGION" in ''|*[!a-z0-9-]*) echo "Scalingo: SCALINGO_REGION is not a region name; osc-fr1 is used" >&2; SCALINGO_REGION="osc-fr1" ;; esac
SCALINGO_API="${SCALINGO_API:-https://api.$SCALINGO_REGION.scalingo.com/v1}"
SCALINGO_AUTH="${SCALINGO_AUTH:-https://auth.scalingo.com/v1}"
# The addresses the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$SCALINGO_API" in https://*) ;; *) echo "Scalingo: SCALINGO_API must be an https:// address; it is not used" >&2; SCALINGO_API="https://refused.invalid" ;; esac
case "$SCALINGO_AUTH" in https://*) ;; *) echo "Scalingo: SCALINGO_AUTH must be an https:// address; it is not used" >&2; SCALINGO_AUTH="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _scalingo_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_scalingo_h" ] || . "$_scalingo_h"; unset _scalingo_h; }

scalingo_key() {
  local k=""
  if declare -F key_of >/dev/null; then k="$(key_of scalingo)" || k=""
  elif [ -n "${SCALINGO_API_TOKEN:-}" ]; then k="$SCALINGO_API_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$SCALINGO_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Scalingo token. $(scalingo_setup_hint)" >&2; return 1; }
  printf '%s' "$k"
}

# scalingo_send <header> METHOD URL [BODY]: one http_call; the answer on stdout, the reason on stderr.
scalingo_send() {
  local e rc=0 fix="pbpaste | deploys scalingo set-key"
  declare -F http_call >/dev/null || { echo "Scalingo: lib/http.sh is missing" >&2; return 1; }
  [ -z "${SCALINGO_API_TOKEN:-}" ] || fix="check SCALINGO_API_TOKEN in the environment"
  e="$(mktemp)"
  # local, not a prefix assignment: a prefix would export the token into the environment of curl and jq.
  local HTTP_AUTH="$1" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Scalingo" "$2" "$3" "${4:-}" ) 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# scalingo_login: the caller declares `local _SCALINGO_BEARER=""`; this fills it (the API token, exchanged once per command).
scalingo_login() {
  [ -z "${_SCALINGO_BEARER:-}" ] || return 0
  local k b out DEPLOYS_RETRIES=0   # the exchange is a POST: it is asked once
  : "$DEPLOYS_RETRIES"
  k="$(scalingo_key)" || return 1
  b="$(printf ':%s' "$k" | base64 | tr -d '\n')"
  out="$(scalingo_send "Authorization: Basic $b" POST "$SCALINGO_AUTH/tokens/exchange" '{}')" || return 1
  b="$(printf '%s' "$out" | jq -r '.token // empty' 2>/dev/null)" || b=""
  [[ "$b" =~ ^[A-Za-z0-9._~+/=-]+$ ]] || { echo "Scalingo answered the token exchange without a token" >&2; return 1; }
  _SCALINGO_BEARER="$b"
}

# scalingo_call METHOD PATH-or-URL [BODY] (a path is under the region's API): needs scalingo_login.
scalingo_call() {
  local u="$2"
  local _SCALINGO_BEARER="${_SCALINGO_BEARER:-}"
  scalingo_login || return 1
  case "$u" in https://*) ;; *) u="$SCALINGO_API$u" ;; esac
  scalingo_send "Authorization: Bearer $_SCALINGO_BEARER" "$1" "$u" "${3:-}"
}

# App names and deployment ids go into API paths: letters, digits and dashes only.
scalingo_valid() { case "$1" in ''|-*|*[!A-Za-z0-9-]*) return 1 ;; esac; }

SCALINGO_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif . == "queued" then "queued"
    elif . == "building" or . == "pushing" or . == "starting" then "building"
    elif . == "success" then "ready"
    elif . == "aborted" then "canceled"
    elif . == "build-error" or . == "crashed-error" or . == "timeout-error" or . == "hook-error" then "failed"
    else null end;
  def commit: (. // "") | if test("^[0-9a-f]{40}$") then . else null end;
  def newestfirst: sort_by(.created_at // "") | reverse;
'

scalingo_meta() {
  printf '{"id":"scalingo","label":"Scalingo","noun":"app","deployMeans":"build","defaultOn":false,"keyEnv":["SCALINGO_API_TOKEN"],"keychain":"%s","caps":{"off":true,"sha":false,"cancel":false,"rollback":false,"logs":true,"preview":false}}\n' "$SCALINGO_KEYCHAIN"
}

scalingo_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && scalingo_key >/dev/null 2>&1; }

# scalingo_apps: {"apps":[...]} of the personal scope and of each organization. The API does not page app lists.
scalingo_apps() {
  local _SCALINGO_BEARER="${_SCALINGO_BEARER:-}" out all orgs o
  scalingo_login || return 1
  out="$(scalingo_call GET "/apps")" || return 1
  all="$(printf '%s' "$out" | jq -ce '.apps | select(type == "array")' 2>/dev/null)" || { echo "Scalingo answered without an app list" >&2; return 1; }
  if orgs="$(scalingo_call GET "$SCALINGO_AUTH/organizations" 2>/dev/null)"; then
    while IFS= read -r o; do
      scalingo_valid "$o" || continue
      out="$(scalingo_call GET "/apps?organization_id=$o")" || return 1
      all="$all"$'\n'"$(printf '%s' "$out" | jq -ce '.apps | select(type == "array")' 2>/dev/null)" || { echo "Scalingo answered without an app list for an organization" >&2; return 1; }
    done < <(printf '%s' "$orgs" | jq -r '.organizations[]?.id // empty' 2>/dev/null)
  else
    echo "Scalingo: the organizations could not be read; only your own apps are listed" >&2
  fi
  printf '%s\n' "$all" | jq -cs '{apps: (add // [] | unique_by(.name))}'
}

scalingo_has() {
  local l
  scalingo_valid "$1" || return 1
  l="$(scalingo_apps)" || return 2
  printf '%s' "$l" | jq -er --arg n "$1" '.apps[] | select(.name == $n or .id == $n) | .name' || return 1
}

# scalingo_link <app>: the app's link to a repository as JSON, "null" when it has none; rc 1 when it cannot be read.
scalingo_link() {
  local out e rc=0
  e="$(mktemp)"
  out="$(scalingo_call GET "/apps/$1/scm_repo_link" 2>"$e")" || rc=$?
  if [ "$rc" != 0 ]; then
    if grep -q 'HTTP 404' "$e"; then rm -f "$e"; echo null; return 0; fi
    cat "$e" >&2; rm -f "$e"; return 1
  fi
  rm -f "$e"
  printf '%s' "$out" | jq -ce '.scm_repo_link | select(type == "object")' 2>/dev/null || { echo "Scalingo answered without a repository link for $1" >&2; return 1; }
}

scalingo_read_one() {  # scalingo_read_one <app>: one JSON object, run in the background by scalingo_json
  local n="$1" dep='null' link='"unreadable"' dom='null' err="" o
  if o="$(scalingo_call GET "/apps/$n/deployments?page=1&per_page=20" 2>&1)" \
    && printf '%s' "$o" | jq -e '.deployments | type == "array"' >/dev/null 2>&1; then
    dep="$(printf '%s' "$o" | jq -c '.deployments')"
  else err="$o"; fi
  if [ -z "$err" ]; then
    o="$(scalingo_link "$n" 2>/dev/null)" && link="$o"
    o="$(scalingo_call GET "/apps/$n/domains" 2>/dev/null)" && dom="$(printf '%s' "$o" | jq -c 'if (.domains | type) == "array" then [.domains[] | {name, canonical}] else null end')"
  fi
  printf '%s\n%s\n%s\n' "$dep" "$link" "${dom:-null}" | jq -cs --arg i "$n" --arg e "$err" \
    '{id:$i, deps:.[0], link:.[1], domains:.[2], err:(if $e == "" then null else $e end)}'
}

scalingo_json() {
  local _SCALINGO_BEARER="" out name rows="" tmpd lim=4 n=0 pids=()
  scalingo_login || die "Could not list Scalingo apps"
  out="$(scalingo_apps)" || die "Could not list Scalingo apps"
  tmpd="$(mktemp -d)"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    scalingo_valid "$name" || { jq -nc --arg i "$name" '{id:$i, err:"odd app name; not asked"}' > "$tmpd/$n"; continue; }
    scalingo_read_one "$name" > "$tmpd/$n" &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$out" | jq -r '.apps[] | .name // empty')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$out" | jq --slurpfile rows <(printf '%s' "$rows") --arg rg "$SCALINGO_REGION" "$SCALINGO_JQ"'
    ($rows | map({(.id): .}) | add // {}) as $by
    | [.apps[] | . as $a | ($by[$a.name // ""] // {err:"not read"}) as $x
      | ($x.deps // [] | newestfirst) as $ds
      | ($ds[0] // null) as $new
      | ([$ds[] | select(.status == "success")][0] // null) as $live
      | (($x.link | objects) // {}) as $l
      | ($l | if (.owner // "") == "" or (.repo // "") == "" then null
          elif .scm_type == "github" then "\(.owner)/\(.repo)"
          elif .scm_type == "gitlab" then "gitlab.com/\(.owner)/\(.repo)"
          else null end) as $repo
      | ([($x.domains // [])[] | select((.name // "") | test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$"))] | sort_by([(.canonical != true), .name]) | (.[0].name // null)) as $custom
      | ($custom // (($a.url // "") | if test("^https://[A-Za-z0-9.-]+/?$") then ltrimstr("https://") | rtrimstr("/") else null end)) as $host
      | {name:$a.name, id:$a.name,
         auto:(if $x.err or $x.link == "unreadable" then null else ($l.auto_deploy_enabled == true) end),
         deployable:(($l.branch // "") != ""),
         paused:($a.status == "stopped"),
         repo:$repo, ref:(if $repo then ($l.branch // null) else null end), domain:$host,
         url:(if $host then "https://\($host)" else null end),
         dashboardUrl:"https://dashboard.scalingo.com/apps/\($rg)/\($a.name)",
         lastAt:(($new.created_at // $a.last_deployed_at) | t), liveAt:($live.created_at | t),
         lastState:($new.status // $a.status // null), lastSha:($live.git_ref | commit), lastMsg:null,
         fetchError:($x.err // null),
         fetchWarn:(if $x.err == null and $x.link == "unreadable" then "the repository link could not be read" else null end),
         phase:(if $x.err then null else ($new.status | phase) end),
         latestId:($new.id // null), latestSha:($new.git_ref | commit)}]
    | sort_by(.name | ascii_downcase)'
}

# scalingo_off <app>|--all: switch off the automatic deploys of the linked repository. git push to Scalingo still deploys.
scalingo_off() {
  local _SCALINGO_BEARER=""
  if [ "${1:-}" = --all ]; then
    local l n bad=0
    scalingo_login || die "Scalingo: could not sign in"
    l="$(scalingo_apps)" || die "Scalingo: could not list the apps"
    while IFS= read -r n; do
      [ -n "$n" ] || continue
      ( scalingo_off_one "$n" --all ) || bad=$((bad + 1))
    done < <(printf '%s' "$l" | jq -r '.apps[] | .name // empty')
    [ "$bad" = 0 ] || die "$bad Scalingo app(s) could not be switched off (see above); the others are done"
    echo "Done. No Scalingo app deploys its linked repository on push any more."
    return 0
  fi
  scalingo_valid "${1:-}" || die "Scalingo: \"${1:-}\" is not an app name"
  scalingo_login || die "Scalingo: could not sign in"
  scalingo_off_one "$1"
}
scalingo_off_one() {
  local p="$1" l out
  scalingo_valid "$p" || die "Scalingo: \"$p\" is not an app name"
  l="$(scalingo_link "$p")" || die "Scalingo: could not read the repository link of $p"
  if [ "$l" = null ]; then
    [ "${2:-}" != --all ] || { echo "Scalingo: $p has no linked repository, skipped"; return 0; }
    die "Scalingo: $p has no linked repository, so there is nothing to switch off"
  fi
  [ "$(printf '%s' "$l" | jq '.auto_deploy_enabled == true')" = true ] || { echo "Scalingo: $p was already manual"; return 0; }
  out="$(scalingo_call PATCH "/apps/$p/scm_repo_link" '{"scm_repo_link":{"auto_deploy_enabled":false}}')" || die "Scalingo: could not switch off auto-deploy for $p"
  [ "$(printf '%s' "$out" | jq '.scm_repo_link.auto_deploy_enabled == false')" = true ] \
    || die "Scalingo: asked to turn off auto-deploy for $p, but it does not show it off"
  echo "Scalingo: $p no longer deploys on push"
}

scalingo_cancel() { die "Scalingo cannot cancel a deployment from here"; }
scalingo_rollback() { die "Scalingo cannot roll back from here: deploy an earlier commit, or use the dashboard"; }

# scalingo_deploy_json <app>: a manual deployment of the linked repository's branch.
scalingo_deploy_json() {
  local id="${1:-}" lock="" out link branch _SCALINGO_BEARER=""
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Scalingo cannot deploy a preview from here" ;;
      --sha) die "Scalingo cannot deploy a given commit from here: it deploys the linked branch" ;;
      --no-cache) die "Scalingo cannot build without a cache from here" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <app>" ;;
    esac; shift
  done
  scalingo_valid "$id" || die "Scalingo: \"$id\" is not an app name"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "scalingo-$id")" || exit 1; fi
  scalingo_login || { rm -f "$lock"; die "Scalingo: could not sign in"; }
  # Read the link first: a missing app or no repository ends here, before anything is started.
  link="$(scalingo_link "$id")" || { rm -f "$lock"; die "Scalingo: could not read the repository link of $id"; }
  branch="$(printf '%s' "$link" | jq -r '.branch // empty')"
  [ -n "$branch" ] || { rm -f "$lock"; die "Scalingo: $id has no linked repository branch: deploy it with git push"; }
  if ! out="$(start_post scalingo_call POST "/apps/$id/scm_repo_link/manual_deploy" "$(jq -nc --arg b "$branch" '{branch:$b}')" 2>&1)"; then
    start_unlock "$lock"; die "Scalingo: deploying $id failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -e '.deployment.id' >/dev/null 2>&1 || die "Scalingo answered without a deployment for $id"
  printf '%s' "$out" | jq -c "$SCALINGO_JQ"'.deployment | {id:.id, url:null, state:(.status // "queued"), phase:((.status // "queued") | phase)}'
}

# One TSV line from a deployment: <id> <phase> <state>.
scalingo_tsv() { jq -r "$SCALINGO_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase // "")\t\(.status)" end'; }

# scalingo_one <app> <deployment id>: {"deployment":{...}}
scalingo_one() {
  local m
  scalingo_valid "${1:-}" && scalingo_valid "${2:-}" || die "Usage: status <app> <deployment id>"
  m="$(scalingo_call GET "/apps/$1/deployments/$2")" || die "Scalingo: could not read deployment $2"
  printf '%s' "$m" | jq -e '.deployment | type == "object" and has("id") and has("status")' >/dev/null 2>&1 || die "Scalingo answered without a deployment for $2"
  printf '%s' "$m"
}
scalingo_status() {
  local m
  m="$(scalingo_one "${1:-}" "${2:-}")" || exit $?
  printf '%s' "$m" | jq -c '.deployment' | scalingo_tsv
}
scalingo_cli_status() { scalingo_one "${1:-}" "${2:-}"; echo; }

scalingo_newest() {  # scalingo_newest <app>: the newest deployment or null
  local out
  scalingo_valid "${1:-}" || die "Scalingo: \"${1:-}\" is not an app name"
  out="$(scalingo_call GET "/apps/$1/deployments?page=1&per_page=20")" || die "Scalingo: could not read the deployments of $1"
  printf '%s' "$out" | jq -e '.deployments | type == "array"' >/dev/null 2>&1 || die "Scalingo answered without a deployment list for $1"
  printf '%s' "$out" | jq -c "$SCALINGO_JQ"'.deployments | newestfirst | .[0]'
}
scalingo_latest() {
  local d
  d="$(scalingo_newest "${1:-}")" || exit $?
  printf '%s' "$d" | scalingo_tsv
}
scalingo_cli_latest() { scalingo_newest "${1:-}"; }

# scalingo_logs <app> [lines] [deployment id]: the end of a deployment's output (the newest by default).
scalingo_logs() {
  local s="${1:-}" n="${2:-200}" d="${3:-}" m u host out e rc=0 _SCALINGO_BEARER=""
  scalingo_valid "$s" || die "Scalingo: \"$s\" is not an app name"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  [ -z "$d" ] || scalingo_valid "$d" || die "Scalingo: \"$d\" is not a deployment id"
  scalingo_login || die "Scalingo: could not sign in"
  if [ -z "$d" ]; then
    d="$(scalingo_newest "$s" | jq -r '.id // empty')"
    [ -n "$d" ] || die "Scalingo: $s has no deployments yet"
    scalingo_valid "$d" || die "Scalingo: \"$d\" is not a deployment id"
  fi
  m="$(scalingo_one "$s" "$d")" || exit $?
  u="$(printf '%s' "$m" | jq -r '.deployment.links.output // empty')"
  [ -n "$u" ] || die "Scalingo: deployment $d has no log"
  # The bearer token goes to this address too: only an https address at scalingo.com.
  host="${u#https://}"; host="${host%%[/?#]*}"
  case "$u" in https://*) ;; *) host="" ;; esac
  case "$host" in *@*) host="" ;; esac
  case "$host" in *.scalingo.com) ;; *) die "Scalingo: the log address of $d is not at scalingo.com; it is not asked" ;; esac
  e="$(mktemp)"
  out="$(scalingo_call GET "$u" 2>"$e")" || rc=$?
  if [ "$rc" != 0 ]; then
    if grep -q 'HTTP 404' "$e"; then rm -f "$e"; echo "Scalingo has no log for deployment $d" >&2; return 0; fi
    cat "$e" >&2; rm -f "$e"; die "Scalingo: could not read the log of $d"
  fi
  rm -f "$e"
  [ -n "$out" ] || { echo "Scalingo returned no log lines" >&2; return 0; }
  # No control characters from the log reach the terminal.
  printf '%s\n' "$out" | tail -n "$n" | tr -d '\000-\010\013-\037\177'
}

# scalingo_history <app> [n]: the last n deployments as a table for `deploys history`.
scalingo_history() {
  local n="${2:-20}" out
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  scalingo_valid "${1:-}" || die "Scalingo: \"${1:-}\" is not an app name"
  out="$(scalingo_call GET "/apps/$1/deployments?page=1&per_page=$n")" || die "Scalingo: could not read the deployments of $1"
  printf '%s' "$out" | jq -e '.deployments | type == "array"' >/dev/null 2>&1 || die "Scalingo answered without a deployment list for $1"
  printf '%s' "$out" | jq -r "$SCALINGO_JQ"'.deployments | newestfirst | .[] | [(.created_at | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"),
      ((.git_ref // "") | .[0:7] | gsub("[^A-Za-z0-9._/-]"; "")), "",
      (if (.duration // 0) > 0 then "\(.duration)s" else "" end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

# scalingo_url <app> [--dashboard]
scalingo_url() {
  scalingo_valid "${1:-}" || die "Scalingo: \"${1:-}\" is not an app name"
  if [ "${2:-}" = --dashboard ]; then echo "https://dashboard.scalingo.com/apps/$SCALINGO_REGION/$1"
  else echo "https://$1.$SCALINGO_REGION.scalingo.io"; fi
}

scalingo_setup_hint() { echo "create an API token in the Scalingo dashboard (Account, Tokens), then: pbpaste | deploys scalingo set-key   (or set SCALINGO_API_TOKEN)"; }

scalingo_set_key() {
  local key="" _SCALINGO_BEARER=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys scalingo set-key"
  key_shape_ok "$key" || die "That does not look like a Scalingo token"
  ( scalingo_key() { printf '%s' "$key"; }; scalingo_login ) || die "Scalingo did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$SCALINGO_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Scalingo token saved and working."
}

scalingo_doctor() {
  local src="missing" ok=false err="" n=null e _SCALINGO_BEARER=""
  if [ -n "${SCALINGO_API_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${SCALINGO_API_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$SCALINGO_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(scalingo_apps 2>"$e" | jq '.apps | length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"scalingo", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      apps:$n, expiresAt:null, rateLimit:null}'
}
