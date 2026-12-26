#!/bin/bash
# providers/clevercloud.sh — the Clever Cloud provider for `deploys` (opt-in: deploys providers enable clevercloud).
#
# Clever Cloud builds what is pushed to the application's git remote (or a linked GitHub repository). From here the
# API can read applications and their deployments, start a deployment of the commit the platform has (or of another
# one, --sha), and cancel one that is running. There is no switch for deploys on push and no rollback call.
#
# The API is reached through Clever Cloud's API Bridge (api-bridge.clever-cloud.com), which takes an API token as
# "Authorization: Bearer" (`clever tokens create`); the main API would want OAuth 1.0 signatures. Paths and fields
# are those of Clever Cloud's own clients (@clevercloud/client, clever-tools).
#
# Contract (docs/PROVIDERS.md): clevercloud_meta, _ready, _json, _has, _off, _deploy_json, _status, _latest,
# _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: CC_API_TOKEN, else the keychain item deploy-center-clevercloud. It goes to curl on stdin (lib/http.sh),
# never as an argument.

CLEVERCLOUD_KEYCHAIN="deploy-center-clevercloud${KC_SUFFIX:-}"
CLEVERCLOUD_API="${CLEVERCLOUD_API:-https://api-bridge.clever-cloud.com/v2}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$CLEVERCLOUD_API" in https://*) ;; *) echo "Clever Cloud: CLEVERCLOUD_API must be an https:// address; it is not used" >&2; CLEVERCLOUD_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _clevercloud_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_clevercloud_h" ] || . "$_clevercloud_h"; unset _clevercloud_h; }

clevercloud_key() {
  local k=""
  # Read once per list (clevercloud_json): its parallel reads must not each ask the keychain.
  if [ -n "${_CLEVERCLOUD_KEY:-}" ]; then printf '%s' "$_CLEVERCLOUD_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of clevercloud)" || k=""
  elif [ -n "${CC_API_TOKEN:-}" ]; then k="$CC_API_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$CLEVERCLOUD_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Clever Cloud token. Create an API token (clever tokens create <name>), then: pbpaste | deploys clevercloud set-key (or set CC_API_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# clevercloud_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
clevercloud_call() {
  local k e rc=0 fix="pbpaste | deploys clevercloud set-key"
  declare -F http_call >/dev/null || { echo "Clever Cloud: lib/http.sh is missing" >&2; return 1; }
  k="$(clevercloud_key)" || return 1
  [ -z "${CC_API_TOKEN:-}" ] || fix="check CC_API_TOKEN in the environment"
  e="$(mktemp)"
  # HTTP_AUTH and HTTP_FIX are read by http_call. local, not a prefix assignment: a prefix would
  # export the token into the environment of curl and jq.
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Clever Cloud" "$1" "$CLEVERCLOUD_API$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# Ids are app_<uuid>, orga_<uuid>, user_<uuid>, deployment_<uuid>: letters, digits, _ and -.
clevercloud_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# States of the v2 deployments API: WIP, OK, FAIL, CANCELLED, TASK_RUNNING. `ms` reads the date, which may be
# milliseconds since 1970 or an ISO timestamp.
CLEVERCLOUD_JQ='
  '"${JQ_T-}"'
  def ms: if type == "number" then (if . > 100000000000 then . / 1000 else . end | floor) else t end;
  def phase: if . == "WIP" or . == "TASK_RUNNING" then "building"
      elif . == "OK" then "ready"
    elif . == "FAIL" then "failed"
    elif . == "CANCELLED" then "canceled"
    else null end;
  def fqdn: (.fqdn // "") | split("/")[0] | select(test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$"));
  # A domain of your own before the cleverapps.io one every app has.
  def domain: [(.vhosts // [])[] | fqdn] | (map(select(endswith(".cleverapps.io") | not)) + .) | .[0] // null;
  def console: "https://console.clever-cloud.com/"
    + (if (.ownerId // "") | startswith("orga_") then "organisations/\(.ownerId)" else "users/me" end) + "/applications/\(.id)";
'

clevercloud_meta() {
  printf '{"id":"clevercloud","label":"Clever Cloud","noun":"application","deployMeans":"build","defaultOn":false,"keyEnv":["CC_API_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":true,"cancel":true,"rollback":false,"logs":false,"preview":false}}\n' "$CLEVERCLOUD_KEYCHAIN"
}

clevercloud_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && clevercloud_key >/dev/null 2>&1; }

# clevercloud_apps: every application of the user and of each organisation, as one JSON list. GET /summary names
# the owners (the personal space has the user's own id); at most 100 owners are read. An owner that cannot be read
# fails the list: a part of it would look like the whole.
clevercloud_apps() {
  local out owners o l pages="" n=0
  out="$(clevercloud_call GET "/summary")" || return 1
  printf '%s' "$out" | jq -e '(.user.id | type == "string") and (.organisations | type == "array")' >/dev/null 2>&1 \
    || { echo "Clever Cloud answered without an account summary" >&2; return 1; }
  owners="$(printf '%s' "$out" | jq -r '[.user.id] + [.organisations[].id] | unique | .[]')"
  while IFS= read -r o; do
    [ -n "$o" ] || continue
    clevercloud_valid "$o" || { echo "Clever Cloud: odd organisation id; not all applications were read" >&2; return 1; }
    n=$((n + 1))
    [ "$n" -le 100 ] || { echo "Clever Cloud: more than 100 organisations; not all applications were read" >&2; return 1; }
    l="$(clevercloud_call GET "/organisations/$o/applications")" || return 1
    printf '%s' "$l" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Clever Cloud answered without an application list for $o" >&2; return 1; }
    # Pages are joined through stdin (jq -s), never as an --argjson argument: that is capped near 128 KiB.
    pages="$pages$(printf '%s' "$l" | jq -c --arg o "$o" '.[] | select(.archived != true) | .ownerId //= $o')"$'\n'
  done <<<"$owners"
  printf '%s' "$pages" | jq -cs 'unique_by(.id)'
}

# clevercloud_app <app id>: one application. Its path needs the owner: GET /summary says which one has it (the
# personal applications are listed under the user, the others under their organisation), as Clever Cloud's
# own client resolves it.
clevercloud_app() {
  local out o
  out="$(clevercloud_call GET "/summary")" || return 1
  o="$(printf '%s' "$out" | jq -r --arg a "$1" 'first((.user, (.organisations // [])[]) | select(any((.applications // [])[]; .id == $a)) | .id) // empty' 2>/dev/null)"
  clevercloud_valid "$o" || { echo "Clever Cloud: no application $1 in this account" >&2; return 1; }
  out="$(clevercloud_call GET "/organisations/$o/applications/$1")" || return 1
  printf '%s' "$out" | jq -e '.id | type == "string"' >/dev/null 2>&1 \
    || { echo "Clever Cloud answered without an application for $1" >&2; return 1; }
  printf '%s' "$out" | jq -c --arg o "$o" '.ownerId = $o'
}

# clevercloud_base <app id>: /organisations/<owner>/applications/<app id>
clevercloud_base() {
  local a
  a="$(clevercloud_app "$1")" || return 1
  printf '/organisations/%s/applications/%s' "$(printf '%s' "$a" | jq -r .ownerId)" "$1"
}

clevercloud_has() {
  local l id
  [ -n "$1" ] || return 1
  l="$(clevercloud_apps)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select(.name == $n or .id == $n) | .id')"
  [ -n "$id" ] || return 1
  # Two applications of one name (in two organisations): never pick one at random.
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Clever Cloud applications are named \"$1\"; use the application id: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}

clevercloud_json() {
  local _CLEVERCLOUD_KEY=""; _CLEVERCLOUD_KEY="$(clevercloud_key 2>/dev/null)" || _CLEVERCLOUD_KEY=""
  local apps id owner rows="" tmpd lim=4 n=0 pids=() d
  apps="$(clevercloud_apps)" || die "Could not list Clever Cloud applications"
  # The newest deployments are one call per application, four at a time (DEPLOYS_PARALLEL).
  tmpd="$(mktemp -d)"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS=$'\t' read -r id owner; do
    [ -n "$id" ] || continue
    n=$((n + 1))
    { clevercloud_valid "$id" && clevercloud_valid "$owner"; } || { jq -nc --arg i "$id" '{id:$i, deps:[], err:"odd application id; not asked"}' > "$tmpd/$n"; continue; }
    (
      if d="$(clevercloud_call GET "/organisations/$owner/applications/$id/deployments?limit=10" 2>&1)" \
        && printf '%s' "$d" | jq -e 'type == "array"' >/dev/null 2>&1; then
        printf '%s' "$d" | jq -c --arg i "$id" '{id:$i, deps:[.[] | select(.action == "DEPLOY")]}'
      else jq -nc --arg i "$id" --arg e "$d" '{id:$i, deps:[], err:$e}'; fi > "$tmpd/$n"
    ) &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -r '.[] | select(.id) | [.id, .ownerId] | @tsv')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$apps" | jq --slurpfile rows <(printf '%s' "$rows") "$CLEVERCLOUD_JQ"'
    ($rows | map({(.id): .}) | add // {}) as $by
    | [.[] | . as $a | ($by[$a.id] // {}) as $x
      | ($x.deps[0] // null) as $d
      | (first(($x.deps // [])[] | select(.state == "OK")) // null) as $live
      # A linked GitHub repository shows as the deployment HTTP address.
      | (first(($a.deployment.httpUrl // "") | capture("^https://github[.]com/(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)([.]git)?/?$") | .r) // null) as $repo
      | ($a | domain) as $host
      | {name:($a.name // $a.id), id:$a.id, auto:null,
         # Without a commit the platform has nothing to build.
         deployable:((($a.commitId // "") != "") or ($d != null)),
         paused:($a.state == "SHOULD_BE_DOWN"),
         repo:$repo, ref:(if $repo then ($a.branch // null) else null end), domain:$host,
         url:(if $host then "https://\($host)" else null end),
         dashboardUrl:($a | console),
         lastAt:(($d.date // null) | ms), lastState:($d.state // null),
         lastSha:($live.commit // null), lastMsg:null,
         liveAt:(($live.date // null) | ms),
         fetchError:($x.err // null),
         phase:(if $x.err then null else (($d.state // null) | phase) end),
         latestId:($d.uuid // null), latestSha:($d.commit // null)}]
    | sort_by(.name | ascii_downcase)'
}

clevercloud_off() { die "Clever Cloud cannot turn deploys on push off from here: stop pushing to the Clever Cloud remote, or unlink the GitHub repository in the Console"; }
clevercloud_rollback() { die "Clever Cloud cannot roll back from here: deploy the earlier commit again (deploys clevercloud deploy <app> --sha <commit>)"; }
clevercloud_logs() { die "Clever Cloud cannot read build logs from here: open the application in the Console, or use clever logs$(log_page clevercloud "${1:-}")"; }

# clevercloud_cancel <app id> <deployment id>: stop a deployment that is still running. A finished one is refused
# with the reason, and nothing is sent for it.
clevercloud_cancel() {
  local a="${1:-}" d="${2:-}" base cur st
  clevercloud_valid "$a" || die "Clever Cloud: \"$a\" is not an application id"
  clevercloud_valid "$d" || die "Clever Cloud: \"$d\" is not a deployment id"
  base="$(clevercloud_base "$a")" || die "Clever Cloud: could not read application $a"
  cur="$(clevercloud_call GET "$base/deployments/$d")" || die "Clever Cloud: could not read deployment $d"
  st="$(printf '%s' "$cur" | jq -r '.state // empty')"
  [ -n "$st" ] || die "Clever Cloud answered without a deployment for $d"
  [ "$st" = WIP ] && [ "$(printf '%s' "$cur" | jq -r '.action // empty')" = DEPLOY ] \
    || die "Clever Cloud: deployment $d is $st; only a running deploy can be cancelled"
  clevercloud_call DELETE "$base/deployments/$d/instances" >/dev/null || die "Clever Cloud: could not cancel deployment $d"
  jq -nc --arg i "$d" '{id:$i, state:"CANCELLED", phase:"canceled", message:"Clever Cloud is cancelling \($i)"}'
}

# clevercloud_deploy_json <app id> [--sha <commit>] [--no-cache]: start a deployment. Without --sha the platform
# deploys the last commit it has; --sha must be a full commit id it already has.
clevercloud_deploy_json() {
  local id="${1:-}" sha="" q="" nocache="" lock="" base out
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Clever Cloud cannot deploy a preview from here" ;;
      --sha) sha="${2:-}"; shift
             [[ "$sha" =~ ^[0-9a-fA-F]{40}$ ]] || die "Clever Cloud takes a full commit id (40 hex characters) for --sha" ;;
      --no-cache) nocache=1 ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <application id> [--sha <commit>] [--no-cache]" ;;
    esac; shift
  done
  clevercloud_valid "$id" || die "Clever Cloud: \"$id\" is not an application id"
  [ -z "$sha" ] || q="commit=$sha"
  [ -z "$nocache" ] || q="${q:+$q&}useCache=no"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "clevercloud-$id")" || exit 1; fi
  # Read the application first: a missing id or a rate limit ends here, before anything is sent.
  base="$(clevercloud_base "$id" 2>&1)" || { rm -f "$lock"; die "Clever Cloud: could not read application $id: $base"; }
  if ! out="$(start_post clevercloud_call POST "$base/instances${q:+?$q}" 2>&1)"; then
    start_unlock "$lock"; die "Clever Cloud: deploying $id failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -e '.deploymentId | type == "string"' >/dev/null 2>&1 || die "Clever Cloud answered without a deployment for $id"
  printf '%s' "$out" | jq -c '{id:.deploymentId, url:null, state:"WIP", phase:"queued"}'
}

# One TSV line from a deployment: <id> <phase> <state>.
clevercloud_tsv() { jq -r "$CLEVERCLOUD_JQ"'if . == null then "none\t\tnone" else "\(.uuid)\t\(.state | phase)\t\(.state)" end'; }

clevercloud_get_deployment() {  # <app id> <deployment id>
  local base m
  clevercloud_valid "${1:-}" && clevercloud_valid "${2:-}" || die "Usage: status <application id> <deployment id>"
  base="$(clevercloud_base "$1")" || die "Clever Cloud: could not read application $1"
  m="$(clevercloud_call GET "$base/deployments/$2")" || die "Clever Cloud: could not read deployment $2"
  printf '%s' "$m" | jq -e 'type == "object" and has("uuid") and has("state")' >/dev/null 2>&1 || die "Clever Cloud answered without a deployment for $2"
  printf '%s' "$m"
}
clevercloud_status() { local m; m="$(clevercloud_get_deployment "${1:-}" "${2:-}")" || exit 1; printf '%s' "$m" | clevercloud_tsv; }
clevercloud_cli_status() { clevercloud_get_deployment "${1:-}" "${2:-}"; }

# clevercloud_deployments <app id> <n>: the last n deploys (action DEPLOY), newest first.
clevercloud_deployments() {
  local base out
  clevercloud_valid "${1:-}" || die "Clever Cloud: \"${1:-}\" is not an application id"
  base="$(clevercloud_base "$1")" || die "Clever Cloud: could not read application $1"
  out="$(clevercloud_call GET "$base/deployments?limit=$2&action=DEPLOY")" || die "Clever Cloud: could not read the deployments of $1"
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || die "Clever Cloud answered without a deployment list for $1"
  printf '%s' "$out"
}
clevercloud_latest() { local o; o="$(clevercloud_deployments "${1:-}" 1)" || exit 1; printf '%s' "$o" | jq -c '.[0] // null' | clevercloud_tsv; }
clevercloud_cli_latest() { clevercloud_deployments "${1:-}" 1; }

# clevercloud_history <app id> [n]: the last n deploys as a table for `deploys history`. TRIGGER is the cause
# Clever Cloud records; it says no end time, so TOOK is "-".
clevercloud_history() {
  local n="${2:-20}" out
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  out="$(clevercloud_deployments "${1:-}" "$n")" || exit 1
  printf '%s' "$out" | jq -r "$CLEVERCLOUD_JQ"'.[] | [((.date // null) | ms | if . then strftime("%Y-%m-%d %H:%M") else null end), (.state // "?"),
      ((.commit // "") | tostring | .[0:7]), ((.cause // "") | tostring | gsub("[^A-Za-z0-9 _.-]"; "")), ""]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

clevercloud_url() {
  local a
  clevercloud_valid "${1:-}" || die "Clever Cloud: \"${1:-}\" is not an application id"
  a="$(clevercloud_app "$1")" || die "Clever Cloud: could not read application $1"
  printf '%s' "$a" | jq -r --arg d "${2:-}" "$CLEVERCLOUD_JQ"'if $d != "--dashboard" and (domain != null) then "https://\(domain)" else console end'
}

clevercloud_setup_hint() { echo "create an API token (clever tokens create <name>), then: pbpaste | deploys clevercloud set-key   (or set CC_API_TOKEN)"; }

clevercloud_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys clevercloud set-key"
  key_shape_ok "$key" || die "That does not look like a Clever Cloud API token"
  ( CC_API_TOKEN="$key"; key_of() { printf '%s' "$CC_API_TOKEN"; }; clevercloud_call GET "/summary" >/dev/null ) || die "Clever Cloud did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$CLEVERCLOUD_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Clever Cloud token saved and working."
}

clevercloud_doctor() {
  local src="missing" ok=false err="" n=null e
  if [ -n "${CC_API_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${CC_API_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$CLEVERCLOUD_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(clevercloud_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"clevercloud", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      applications:$n, expiresAt:null, rateLimit:null}'
}
