#!/bin/bash
# providers/sevalla.sh — Sevalla Application Hosting (formerly Kinsta's) for `deploys`
# (opt-in: deploys providers enable sevalla).
#
# The API (api.sevalla.com/v3, the one Sevalla's own @sevalla/cli calls) lists applications, their repository,
# domains, deployments and build logs, starts a deployment (also of a given commit), cancels one and rolls back.
# It has no field for the "Automatic deployment" switch: that stays in Sevalla's app settings.
# Contract (docs/PROVIDERS.md): sevalla_meta, _ready, _json, _has, _off, _deploy_json, _status, _latest,
# _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: SEVALLA_API_KEY (or SEVALLA_API_TOKEN), else the keychain item deploy-center-sevalla. It goes to curl
# on stdin (lib/http.sh), never as an argument.

SEVALLA_KEYCHAIN="deploy-center-sevalla${KC_SUFFIX:-}"
SEVALLA_API="${SEVALLA_API:-https://api.sevalla.com/v3}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$SEVALLA_API" in https://*) ;; *) echo "Sevalla: SEVALLA_API must be an https:// address; it is not used" >&2; SEVALLA_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _sv_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_sv_h" ] || . "$_sv_h"; unset _sv_h; }

sevalla_key() {
  local k=""
  # Read once per list (sevalla_json): its parallel reads must not each ask the keychain.
  if [ -n "${_SEVALLA_KEY:-}" ]; then printf '%s' "$_SEVALLA_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of sevalla)" || k=""
  elif [ -n "${SEVALLA_API_KEY:-${SEVALLA_API_TOKEN:-}}" ]; then k="${SEVALLA_API_KEY:-$SEVALLA_API_TOKEN}"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$SEVALLA_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Sevalla token. Create an API key in Sevalla, then: pbpaste | deploys sevalla set-key (or set SEVALLA_API_KEY)" >&2; return 1; }
  printf '%s' "$k"
}

# sevalla_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
sevalla_call() {
  local k e rc=0 fix="pbpaste | deploys sevalla set-key"
  declare -F http_call >/dev/null || { echo "Sevalla: lib/http.sh is missing" >&2; return 1; }
  k="$(sevalla_key)" || return 1
  [ -z "${SEVALLA_API_KEY:-${SEVALLA_API_TOKEN:-}}" ] || fix="check SEVALLA_API_KEY in the environment"
  e="$(mktemp)"
  # local, not a prefix assignment: a prefix would export the token into curl's and jq's environment.
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Sevalla" "$1" "$SEVALLA_API$2" "${3:-}" ) 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

sevalla_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# A list is either [..] or {data:[..], total}.
SEVALLA_JQ='
  '"${JQ_T-}"'
  def items: if type == "array" then . elif (.data | type) == "array" then .data else error("no list") end;
  def phase: if type != "string" then null else ascii_downcase
    | if test("success|succeeded|^deployed$") then "ready"
      elif test("fail|error") then "failed"
      elif test("cancel") then "canceled"
      elif test("progress|building|deploying|running") then "building"
      elif test("waiting|pending|queued|created") then "queued"
      else null end end;
  def at: if type == "number" then (if . > 100000000000 then . / 1000 else . end | floor)
    elif type == "string" then (try (sub("[.][0-9]+";"") | sub("[+]00:00$";"Z") | fromdateiso8601) catch null) else null end;
  def slug: if type != "string" or . == "" then null else
    (if test("^[^/@:]+@[^/:]+:") then sub(":";"/") else . end)
    | sub("^[A-Za-z+]+://";"") | sub("^[^/@]*@";"") | sub("^github[.]com/";"") | sub("/$";"") | sub("[.]git$";"")
    | if test("^[A-Za-z0-9._~-]+(/[A-Za-z0-9._~-]+)+$") then . else null end end;
  def newest_first: sort_by(.created_at // "") | reverse;
'

sevalla_meta() {
  printf '{"id":"sevalla","label":"Sevalla","noun":"application","defaultOn":false,"keyEnv":["SEVALLA_API_KEY","SEVALLA_API_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":false}}\n' "$SEVALLA_KEYCHAIN"
}

sevalla_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && sevalla_key >/dev/null 2>&1; }

# Every application, all pages: [{id, name, …}].
sevalla_apps() {
  local offset=0 out page pages="" n
  while :; do
    out="$(sevalla_call GET "/applications?limit=100&offset=$offset")" || return 1
    page="$(printf '%s' "$out" | jq -ce "$SEVALLA_JQ"'items' 2>/dev/null)" || { echo "Sevalla answered without an application list" >&2; return 1; }
    pages="$pages$page"$'\n'
    n="$(printf '%s' "$page" | jq 'length')"
    [ "$n" -ge 100 ] && [ "$offset" -lt 2000 ] || break
    offset=$((offset + n))
  done
  printf '%s' "$pages" | jq -cs 'add // [] | map(select((.id | type) == "string" and (.id | test("^[A-Za-z0-9_][A-Za-z0-9_-]*$")))) | unique_by(.id)'
}

# sevalla_deployments <application id>: its deployments, newest first.
sevalla_deployments() {
  local out
  out="$(sevalla_call GET "/applications/$1/deployments?limit=10")" || return 1
  printf '%s' "$out" | jq -ce "$SEVALLA_JQ"'items | newest_first' 2>/dev/null || { echo "Sevalla answered without a deployment list for $1" >&2; return 1; }
}

# sevalla_row <application json>: one row of the list. Its repository, domains and deployments are read; what
# cannot be read leaves its fields empty, and the row says why.
sevalla_row() {
  local app="$1" id repo dom deps e err=""
  id="$(printf '%s' "$app" | jq -r .id)"
  e="$(mktemp)"
  repo="$(sevalla_call GET "/applications/$id/repository" 2>"$e" | jq -ce 'select(type == "object") | (.data // .)' 2>/dev/null)" || { repo='{}'; err="$(tail -n 1 "$e")"; }
  dom="$(sevalla_call GET "/applications/$id/domains?limit=100" 2>"$e" | jq -ce "$SEVALLA_JQ"'items' 2>/dev/null)" || dom=null
  deps="$(sevalla_deployments "$id" 2>"$e")" || { deps='[]'; err="${err:-$(tail -n 1 "$e")}"; }
  rm -f "$e"
  printf '%s' "$app" | jq -c --argjson repo "$repo" --slurpfile dom <(printf '%s' "$dom") --slurpfile d <(printf '%s' "$deps") --arg err "$err" "$SEVALLA_JQ"'
    ($d[0]) as $deps | ($deps[0] // {}) as $new
    | ([($dom[0] // [])[] | select(.is_enabled != false and ((.name // "") | test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$")))]
       | sort_by(if .is_primary then 0 elif .type != "SYSTEM" then 1 else 2 end) | (.[0].name // null)) as $host
    | {name:(.display_name // .name // .id), id:.id, auto:null, deployable:(.is_suspended != true), paused:(.is_suspended == true),
       repo:(($repo.repo_url // .repo_url) | slug), ref:($repo.default_branch // .default_branch // null),
       domain:$host, url:(if $host == null then null else "https://\($host)" end),
       fetchWarn:(if $dom[0] == null then "public domains could not be read" else null end),
       dashboardUrl:"https://app.sevalla.com/",
       lastAt:($new.created_at | at), lastState:($new.status // .status // null),
       lastSha:($repo.deployed_commit.sha // null), lastMsg:($repo.deployed_commit.message // null),
       fetchError:(if $err == "" then null else $err end), phase:($new.status | phase), latestId:($new.id // null)}'
}

sevalla_json() {
  local apps tmpd lim=4 n=0 pids=() rows s
  local _SEVALLA_KEY=""; _SEVALLA_KEY="$(sevalla_key 2>/dev/null)" || _SEVALLA_KEY=""
  apps="$(sevalla_apps)" || die "Could not list Sevalla applications"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  par_tmp tmpd
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    n=$((n + 1))
    ( sevalla_row "$s" > "$tmpd/$n" ) &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -c '.[]')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"} || true
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  printf '%s' "$rows" | jq -s -c 'sort_by(.name | ascii_downcase)'
}

# sevalla_find <name or id>: the id on stdout. 1 = no such application, 2 = the list could not be read.
sevalla_find() {
  local l id
  case "$1" in ''|-*) return 1 ;; esac
  l="$(sevalla_apps)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select(.id == $n or .name == $n or .display_name == $n) | .id')"
  [ -n "$id" ] || return 1
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Sevalla applications are named \"$1\"; use the id: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}
sevalla_has() { sevalla_find "$1"; }

sevalla_off() { die "Sevalla cannot turn auto-deploy off from here: its API has no switch for it. Turn off Automatic deployment in the application's settings"; }

# sevalla_deploy_json <application id> [--sha S] [--no-cache]
sevalla_deploy_json() {
  local id="${1:-}" sha="" nocache=false lock="" out body
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Sevalla cannot deploy a preview from here" ;;
      --no-cache|--clear-cache) nocache=true ;;
      --sha) shift; sha="${1:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{40}$ ]] || die "Sevalla: --sha needs the full commit hash (40 hex characters)" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <application> [--sha S] [--no-cache]" ;;
    esac; shift
  done
  sevalla_valid "$id" || die "Sevalla: \"$id\" is not an application id"
  body="$(jq -nc --arg s "$sha" --argjson n "$nocache" '(if $s == "" then {} else {commit_sha:$s} end) + (if $n then {skip_build_cache:true} else {} end)')"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "sevalla-$id")" || exit 1; fi
  # Read first: a wrong key or a suspended application ends here, before anything is started.
  out="$(sevalla_call GET "/applications/$id" 2>&1)" || { rm -f "$lock"; die "Sevalla: could not read the application $id: $out"; }
  printf '%s' "$out" | jq -e '(.data // .) | .id and .is_suspended != true' >/dev/null 2>&1 \
    || { rm -f "$lock"; die "Sevalla: the application $id is suspended or could not be read; nothing was started"; }
  if ! out="$(start_post sevalla_call POST "/applications/$id/deployments" "$body" 2>&1)"; then
    start_unlock "$lock"; die "Sevalla: starting a deployment of $id failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -ce "$SEVALLA_JQ"'(.data // .) | select(.id)
    | {id, url:null, state:(.status // "queued"), phase:((.status // "queued") | phase // "queued")}' 2>/dev/null \
    || die "Sevalla answered without a deployment for $id"
}

# One TSV line from a deployment: <id> <phase> <state>.
sevalla_tsv() { jq -r "$SEVALLA_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase)\t\(.status)" end'; }

sevalla_deployment() {  # sevalla_deployment <application id> <deployment id>
  local out
  out="$(sevalla_call GET "/applications/$1/deployments/$2")" || return 1
  printf '%s' "$out" | jq -ce '(.data // .) | select(.id and .status)' 2>/dev/null || { echo "Sevalla answered without the deployment $2" >&2; return 1; }
}

sevalla_status() {
  local a="${1:-}" d="${2:-}" m
  sevalla_valid "$a" && sevalla_valid "$d" || die "Usage: status <application id> <deployment id>"
  m="$(sevalla_deployment "$a" "$d")" || die "Sevalla: could not read deployment $d"
  printf '%s' "$m" | sevalla_tsv
}

sevalla_latest() {
  sevalla_valid "${1:-}" || die "Sevalla: \"${1:-}\" is not an application id"
  local l
  l="$(sevalla_deployments "$1")" || die "Sevalla: could not read the deployments of $1"
  printf '%s' "$l" | jq -c '.[0] // null' | sevalla_tsv
}

sevalla_cancel() {
  local a="${1:-}" d="${2:-}" m st
  sevalla_valid "$a" && sevalla_valid "$d" || die "Usage: cancel <application id> <deployment id>"
  m="$(sevalla_deployment "$a" "$d")" || die "Sevalla: could not read deployment $d"
  st="$(printf '%s' "$m" | jq -r .status)"
  case "$(jq -nr --arg s "$st" "$SEVALLA_JQ"'$s | phase')" in
    queued|building) ;;
    *) die "Sevalla: deployment $d is $st; only one that is still running can be cancelled" ;;
  esac
  sevalla_call POST "/applications/$a/deployments/$d/cancel" >/dev/null || die "Sevalla: could not cancel deployment $d"
  jq -nc --arg i "$d" '{id:$i, state:"cancelling", phase:"canceled", message:"Sevalla is cancelling \($i)"}'
}

# sevalla_rollback <application id>: Sevalla picks the target itself, the newest successful deployment of another
# commit than the one that is live.
sevalla_rollback() {
  local a="${1:-}" lock="" out
  [ -z "${2:-}" ] || die "Sevalla cannot roll back to a chosen deployment from here: it takes the last successful one of another commit"
  sevalla_valid "$a" || a="$(sevalla_find "$a")" || die "Sevalla application ${1:-} not found"
  # Held until it goes stale: a second click must not roll back again (which would bring the bad commit back).
  if declare -F start_lock >/dev/null; then lock="$(start_lock "sevalla-$a")" || exit 1; fi
  if ! out="$(start_post sevalla_call POST "/applications/$a/deployments/rollback" 2>&1)"; then
    start_unlock "$lock"; die "Sevalla: rolling back failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -ce "$SEVALLA_JQ"'(.data // .) | {id:(.id // null), state:(.status // "queued"), phase:((.status // "queued") | phase // "queued"), message:"Sevalla is rolling back"}' 2>/dev/null \
    || die "Sevalla answered the rollback without a deployment; look at the list"
}

# sevalla_logs <application id> [lines] [deployment id]: the end of a build log (the newest deployment by default).
sevalla_logs() {
  local a="${1:-}" n="${2:-200}" d="${3:-}" l out
  sevalla_valid "$a" || die "Sevalla: \"$a\" is not an application id"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  if [ -z "$d" ]; then
    l="$(sevalla_deployments "$a")" || die "Sevalla: could not read the deployments of $a"
    d="$(printf '%s' "$l" | jq -r '.[0].id // empty')"
    [ -n "$d" ] || die "Sevalla: $a has no deployments yet"
  fi
  sevalla_valid "$d" || die "Sevalla: \"$d\" is not a deployment id"
  out="$(sevalla_call GET "/applications/$a/deployments/$d/logs")" || die "Sevalla: could not read the log of deployment $d"
  # Text, a list of lines or of entries, maybe under data or logs. No control characters reach the terminal.
  printf '%s' "$out" | jq -r --argjson n "$n" 'def unwrap: if type == "object" then (.data // .logs // error("no log")) else . end;
    unwrap | unwrap
    | (if type == "string" then split("\n") elif type == "array" then map(if type == "string" then . else (.message // .log // .text // "") end) else error("no log") end)
    | (if (.[-1] // "x") == "" then .[:-1] else . end) | .[-$n:][] | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")' 2>/dev/null \
    || die "Sevalla answered without a log"
}

sevalla_url() {
  sevalla_valid "${1:-}" || die "Sevalla: \"${1:-}\" is not an application id"
  echo "https://app.sevalla.com/"
}

sevalla_setup_hint() { echo "create an API key in Sevalla, then: pbpaste | deploys sevalla set-key   (or set SEVALLA_API_KEY)"; }

sevalla_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys sevalla set-key"
  key_shape_ok "$key" || die "That does not look like a Sevalla API key"
  ( SEVALLA_API_KEY="$key"; key_of() { printf '%s' "$SEVALLA_API_KEY"; }; sevalla_apps >/dev/null ) || die "Sevalla did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$SEVALLA_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Sevalla token saved and working."
}

sevalla_doctor() {
  local src="missing" ok=false err="" n=null e
  if [ -n "${SEVALLA_API_KEY:-${SEVALLA_API_TOKEN:-}}" ]; then src="env"
  elif [ -n "${SEVALLA_API_KEY_CMD:-${SEVALLA_API_TOKEN_CMD:-}}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$SEVALLA_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(sevalla_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"sevalla", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      applications:$n, expiresAt:null, rateLimit:null}'
}
