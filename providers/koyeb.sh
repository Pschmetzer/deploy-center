#!/bin/bash
# providers/koyeb.sh — the Koyeb provider for `deploys` (opt-in: deploys providers enable koyeb).
#
# Koyeb builds from its Git integration (or a registry image). From here the API
# (app.koyeb.com/v1) can read services and their deployments and redeploy a service: "deploy"
# here means "redeploy the service with its current definition" (docs/providers/koyeb.md); it
# never builds another commit.
#
# Contract (docs/PROVIDERS.md): koyeb_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: KOYEB_TOKEN (an API token), else the keychain item deploy-center-koyeb. It goes to curl
# on stdin (lib/http.sh), never as an argument.

KOYEB_KEYCHAIN="deploy-center-koyeb${KC_SUFFIX:-}"
KOYEB_API="${KOYEB_API:-https://app.koyeb.com/v1}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$KOYEB_API" in https://*) ;; *) echo "Koyeb: KOYEB_API must be an https:// address; it is not used" >&2; KOYEB_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _koyeb_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_koyeb_h" ] || . "$_koyeb_h"; unset _koyeb_h; }

koyeb_key() {
  local k=""
  # Read once per list (koyeb_json): its parallel reads must not each ask the keychain.
  if [ -n "${_KOYEB_KEY:-}" ]; then printf '%s' "$_KOYEB_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of koyeb)" || k=""
  elif [ -n "${KOYEB_TOKEN:-}" ]; then k="$KOYEB_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$KOYEB_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Koyeb token. Create an API token in the Koyeb console (Organization settings), then: pbpaste | deploys koyeb set-key (or set KOYEB_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# koyeb_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
koyeb_call() {
  local k e rc=0 fix="pbpaste | deploys koyeb set-key"
  declare -F http_call >/dev/null || { echo "Koyeb: lib/http.sh is missing" >&2; return 1; }
  k="$(koyeb_key)" || return 1
  [ -z "${KOYEB_TOKEN:-}" ] || fix="check KOYEB_TOKEN in the environment"
  e="$(mktemp)"
  # HTTP_AUTH and HTTP_FIX are read by http_call. local, not a prefix assignment: a prefix would
  # export the token into the environment of curl and jq.
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Koyeb" "$1" "$KOYEB_API$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# Service ids and deployment ids are UUIDs (letters, digits, dashes).
koyeb_valid() { case "$1" in ''|-*|*[!A-Za-z0-9-]*) return 1 ;; esac; }

KOYEB_JQ='
  '"${JQ_T-}${JQ_REPO-}"'
  def phase: if . == null then null
    elif test("^(PENDING|PROVISIONING|SCHEDULED|ALLOCATING|STARTING|HEALTHY_PENDING|RESUMING)$") then "building"
    elif . == "ERRORING" or . == "ERROR" or . == "UNHEALTHY" or . == "DEGRADED" then "failed"
    elif . == "CANCELED" or . == "CANCELING" or . == "STOPPED" or . == "STOPPING" or . == "ERASED" or . == "ERASING" or . == "DELETING" or . == "DELETED" or . == "STASHED" then "canceled"
    elif . == "HEALTHY" or . == "RUNNING" or . == "SLEEPING" then "ready"
    else null end;
'

koyeb_meta() {
  printf '{"id":"koyeb","label":"Koyeb","noun":"service","deployMeans":"rebuild","defaultOn":false,"keyEnv":["KOYEB_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":true,"rollback":false,"logs":true,"preview":false},"runtimeLogs":true}\n' "$KOYEB_KEYCHAIN"
}

koyeb_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && koyeb_key >/dev/null 2>&1; }

# koyeb_services: every service as {"services":[...]}, 100 per page (limit/offset). A page that starts like
# the one before (a host that ignores the offset) ends the read with a reason.
koyeb_services() {
  local out pages="" off=0 n q first prev=""
  while :; do
    q="limit=100"; [ "$off" = 0 ] || q="$q&offset=$off"
    out="$(koyeb_call GET "/services?$q")" || return 1
    printf '%s' "$out" | jq -e '.services | type == "array"' >/dev/null 2>&1 || { echo "Koyeb answered without a service list" >&2; return 1; }
    n="$(printf '%s' "$out" | jq '.services | length')"
    first="$(printf '%s' "$out" | jq -r '.services[0].id // ""')"
    [ -z "$prev" ] || [ "$first" != "$prev" ] || { echo "Koyeb: the service list repeats a page; not all services were read" >&2; return 1; }
    prev="$first"
    # Pages are joined through stdin (jq -s), never as an --argjson argument: that is capped near 128 KiB.
    pages="$pages$(printf '%s' "$out" | jq -c '.services')"$'\n'
    [ "$n" -ge 100 ] || break
    off=$((off + n))
  done
  printf '%s' "$pages" | jq -cs '{services: (add // [])}'
}

# koyeb_apps: every app as a JSON list [{id, domains}], 100 per page. A service belongs to an app, and the public
# domains hang on the app (GET /v1/apps: apps[].domains[].{name,type,status}, has_next; koyeb-api-client-go).
koyeb_apps() {
  local out pages="" off=0 n q
  while :; do
    q="limit=100"; [ "$off" = 0 ] || q="$q&offset=$off"
    out="$(koyeb_call GET "/apps?$q")" || return 1
    printf '%s' "$out" | jq -e '.apps | type == "array"' >/dev/null 2>&1 || return 1
    n="$(printf '%s' "$out" | jq '.apps | length')"
    pages="$pages$(printf '%s' "$out" | jq -c '.apps[] | {id, domains}')"$'\n'
    [ "$n" -gt 0 ] && [ "$(printf '%s' "$out" | jq '.has_next == true')" = true ] || break
    off=$((off + n))
    [ "$off" -le 2000 ] || return 1
  done
  printf '%s' "$pages" | jq -cs '.'
}

koyeb_has() {
  local l id
  case "$1" in ''|*[!A-Za-z0-9._-]*) return 1 ;; esac
  l="$(koyeb_services)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.services[] | select(.name == $n or .id == $n) | .id')"
  [ -n "$id" ] || return 1
  # Two services of one name (in two apps): never pick one at random.
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Koyeb services are named \"$1\"; use the service id: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}

koyeb_json() {
  local _KOYEB_KEY=""; _KOYEB_KEY="$(koyeb_key 2>/dev/null)" || _KOYEB_KEY=""
  local out id act d lv rows="" tmpd lim=4 n=0 pids=() apps
  out="$(koyeb_services)" || die "Could not list Koyeb services"
  # null when they cannot be read: the rows stay, without an address, and say so.
  apps='[]'
  ! printf '%s' "$out" | jq -e 'any(.services[]; .app_id)' >/dev/null || apps="$(koyeb_apps 2>/dev/null)" || apps=null
  # The phase is the newest deployment's, not the service's: a service whose newest redeploy failed stays
  # HEALTHY while the old deployment serves. One call per service, four at a time (DEPLOYS_PARALLEL).
  par_tmp tmpd
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS=$'\t' read -r id act; do
    [ -n "$id" ] || continue
    n=$((n + 1))
    # An odd id is not sent to the API; the row says so instead of looking like a service that was never asked.
    koyeb_valid "$id" || { jq -nc --arg i "$id" '{id:$i, dep:null, err:"odd service id; not asked"}' > "$tmpd/$n"; continue; }
    (
      if d="$(koyeb_call GET "/deployments?service_id=$id&limit=1" 2>&1)" \
        && printf '%s' "$d" | jq -e '.deployments | type == "array"' >/dev/null 2>&1; then
        # What is live is the service's active deployment, not the newest one: a failed redeploy is newest while the old one serves.
        lv=null
        if [ -n "$act" ] && [ "$act" != "$(printf '%s' "$d" | jq -r '.deployments[0].id // ""')" ]; then
          if koyeb_valid "$act" && lv="$(koyeb_call GET "/deployments/$act" 2>/dev/null)" && printf '%s' "$lv" | jq -e '.deployment' >/dev/null 2>&1; then
            lv="$(printf '%s' "$lv" | jq -c '.deployment')"
          else lv='"unreadable"'; fi
        fi
        printf '%s' "$d" | jq -c --arg i "$id" --argjson lv "$lv" '{id:$i, dep:(.deployments[0] // null), live:$lv}'
      else jq -nc --arg i "$id" --arg e "$d" '{id:$i, dep:null, err:$e}'; fi > "$tmpd/$n"
    ) &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$out" | jq -r '.services[] | select(.id) | [.id, (.active_deployment_id // "")] | @tsv')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  printf '%s' "$out" | jq --slurpfile rows <(printf '%s' "$rows") --slurpfile apps <(printf '%s' "$apps") "$KOYEB_JQ"'
    ($apps[0]) as $al
    | (($al // []) | map({(.id // ""): (.domains // [])}) | add // {}) as $dom
    | ($rows | map({(.id): .}) | add // {}) as $by
    | [.services[] | . as $s | ($by[$s.id] // {}) as $x | ($x.dep // null) as $d
      # Public only as a web service with a route; the domain is the app'"'"'s (a custom one first), the path the route'"'"'s.
      | (($x.live | objects | .definition) // $d.definition // {}) as $def
      | (if $def.type == "WEB" then [$def.routes[]?.path | strings | select(test("^/[A-Za-z0-9._~/-]*$"))] else [] end) as $paths
      | (if ($paths | length) == 0 then null else
           [($dom[$s.app_id // ""] // [])[] | select(.status == "ACTIVE" and ((.name // "") | test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$")))]
           | sort_by(if .type == "CUSTOM" then 0 else 1 end) | (.[0].name // null) end) as $host
      # The repository a redeploy builds from. A definition that pins a commit builds that one again, so newer
      # commits would wait for ever: such a service names no repository.
      | (if [($d.definition.git.sha), ($def.git.sha)] | any(. != null and . != "") then null else $def.git end) as $git
      | ($git.repository | repo_slug) as $repo
      # A redeploy repeats a deployment: a service that never had one cannot be deployed from here.
      | {name:$s.name, id:$s.id, auto:null,
         deployable:((($s.latest_deployment_id // $s.active_deployment_id // "") | tostring) != ""),
         paused:(($s.status // "") | test("^(PAUSED|PAUSING)$")),
         repo:$repo, ref:(if $repo then $git.branch // null else null end), domain:$host,
         url:(if $host == null then null else "https://\($host)\(if ($paths | index("/")) then "" else $paths[0] end)" end),
         fetchWarn:(if $al == null then "public domains could not be read" else null end),
         dashboardUrl:("https://app.koyeb.com/services/" + $s.id),
         lastAt:((($d.created_at) // $s.updated_at // $s.created_at) | t), lastState:(($d.status) // $s.status // null),
         lastSha:(($x.live | if type == "object" then . elif . == "unreadable" then {} else $d end) | .metadata.trigger.git.sha // null),
         lastMsg:(($x.live | if type == "object" then . elif . == "unreadable" then {} else $d end) | .metadata.trigger.git.message // null), liveId:($s.active_deployment_id // null),
         fetchError:($x.err // (if $x.live == "unreadable" then "could not read which deployment is live" else null end)),
         phase:(if $x.err then null else ((($d.status) // $s.status // null) | phase) end),
         latestId:(($d.id) // $s.latest_deployment_id // null)}]
    | sort_by(.name | ascii_downcase)'
}

koyeb_off() { die "Koyeb cannot turn auto-deploy off from here: change the Git integration in the console"; }
# koyeb_cancel <service id> <deployment id>: stop a deployment that has not finished. A finished one is no error here
# but a refusal with the reason, so nothing is sent for it.
koyeb_cancel() {
  local s="${1:-}" d="${2:-}" cur st
  koyeb_valid "$s" || die "Koyeb: \"$s\" is not a service id"
  koyeb_valid "$d" || die "Koyeb: \"$d\" is not a deployment id"
  cur="$(koyeb_call GET "/deployments/$d")" || die "Koyeb: could not read deployment $d"
  st="$(printf '%s' "$cur" | jq -r '.deployment.status // empty')"
  [ -n "$st" ] || die "Koyeb answered without a deployment for $d"
  case "$st" in
    PENDING|PROVISIONING|SCHEDULED|ALLOCATING|STARTING|HEALTHY_PENDING|RESUMING) ;;
    *) die "Koyeb: deployment $d is $st; only one that is still being made can be cancelled" ;;
  esac
  koyeb_call POST "/deployments/$d/cancel" '{}' >/dev/null || die "Koyeb: could not cancel deployment $d"
  jq -nc --arg i "$d" "$KOYEB_JQ"'{id:$i, state:"CANCELING", phase:"canceled", message:"Koyeb is cancelling \($i)"}'
}
koyeb_rollback() { die "Koyeb cannot roll back from here: redeploy an earlier deployment in the console"; }

# koyeb_logs <service id> [lines] [deployment id | --runtime]: the end of the build log of a deployment (the newest
# by default), or with --runtime the running service's own log. Plain text.
koyeb_logs() {
  local s="${1:-}" n="${2:-200}" d="${3:-}" kind=build q out
  koyeb_valid "$s" || die "Koyeb: \"$s\" is not a service id"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  [ "$n" -le 1000 ] || n=1000
  if [ "$d" = --runtime ]; then kind=runtime; d=""; fi
  if [ "$kind" = runtime ]; then q="service_id=$s"
  else
    # The log query looks back 15 minutes unless told otherwise (`start`), so an older deployment's build log
    # came back empty: it is asked from the moment the deployment was made.
    # https://api.prod.koyeb.com/public.swagger.json, /v1/streams/logs/query
    local since
    if [ -z "$d" ]; then
      out="$(koyeb_call GET "/deployments?service_id=$s&limit=1")" || die "Koyeb: could not read the deployments of $s"
      d="$(printf '%s' "$out" | jq -r '.deployments[0].id // empty')"
      [ -n "$d" ] || die "Koyeb: $s has no deployments yet"
      since="$(printf '%s' "$out" | jq -r '.deployments[0].created_at // empty | @uri')"
      koyeb_valid "$d" || die "Koyeb: \"$d\" is not a deployment id"
    else
      koyeb_valid "$d" || die "Koyeb: \"$d\" is not a deployment id"
      out="$(koyeb_call GET "/deployments/$d")" || die "Koyeb: could not read deployment $d"
      since="$(printf '%s' "$out" | jq -r '.deployment.created_at // empty | @uri')"
    fi
    q="deployment_id=$d${since:+&start=$since}"
  fi
  out="$(koyeb_call GET "/streams/logs/query?type=$kind&$q&limit=$n&order=desc")" || die "Koyeb: could not read the $kind log"
  printf '%s' "$out" | jq -e '(.data // []) | type == "array"' >/dev/null 2>&1 || die "Koyeb answered without a log"
  [ "$(printf '%s' "$out" | jq '(.data // []) | length')" != 0 ] \
    || echo "Koyeb returned no log lines$([ "$kind" != runtime ] || echo " (the log of the last 15 minutes is read)")" >&2
  # Newest first on the wire; shown oldest first. No control characters from the log reach the terminal.
  printf '%s' "$out" | jq -r '(.data // []) | reverse | .[] | (.msg // .result.msg // "") | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")'
}

# koyeb_deploy_json <service id>: redeploy the service with its current definition.
koyeb_deploy_json() {
  local id="${1:-}" lock="" out
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Koyeb cannot deploy a preview from here" ;;
      --sha) die "Koyeb cannot deploy a given commit from here: it redeploys the service as defined" ;;
      --no-cache) die "Koyeb cannot build without a cache from here" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <service id>" ;;
    esac; shift
  done
  koyeb_valid "$id" || die "Koyeb: \"$id\" is not a service id"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "koyeb-$id")" || exit 1; fi
  # Read the service first: a missing id or a rate limit ends here, before anything is sent.
  out="$(koyeb_call GET "/services/$id" 2>&1)" || { rm -f "$lock"; die "Koyeb: could not read service $id: $out"; }
  printf '%s' "$out" | jq -e '.service.id' >/dev/null 2>&1 || { rm -f "$lock"; die "Koyeb answered without a service for $id"; }
  echo "Koyeb: redeploying the service as it is defined (a pinned commit or image is built again, not your newest code)" >&2
  if ! out="$(start_post koyeb_call POST "/services/$id/redeploy" '{}' 2>&1)"; then
    start_unlock "$lock"; die "Koyeb: redeploying $id failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -e '.deployment.id' >/dev/null 2>&1 || { die "Koyeb answered without a deployment for the redeploy of $id"; }
  printf '%s' "$out" | jq -c "$KOYEB_JQ"'.deployment | {id:.id, url:null, state:(.status // "PENDING"), phase:((.status // "PENDING") | phase)}'
}

# One TSV line from a deployment: <id> <phase> <state>.
koyeb_tsv() { jq -r "$KOYEB_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase)\t\(.status)" end'; }

koyeb_status() {
  local s="$1" d="${2:-}" m
  koyeb_valid "$s" && koyeb_valid "$d" || die "Usage: status <service id> <deployment id>"
  m="$(koyeb_call GET "/deployments/$d")" || die "Koyeb: could not read deployment $d"
  printf '%s' "$m" | jq -e '.deployment | type == "object" and has("id") and has("status")' >/dev/null 2>&1 || die "Koyeb answered without a deployment for $d"
  printf '%s\n' "$m" | jq -c '.deployment' | koyeb_tsv
}
koyeb_cli_status() {
  koyeb_valid "${1:-}" && koyeb_valid "${2:-}" || die "Usage: status <service id> <deployment id>"
  koyeb_call GET "/deployments/$2" || die "Koyeb: could not read deployment $2"
}

koyeb_latest() {
  local out
  koyeb_valid "$1" || die "Koyeb: \"$1\" is not a service id"
  out="$(koyeb_call GET "/deployments?service_id=$1&limit=1")" || die "Koyeb: could not read the deployments of $1"
  printf '%s' "$out" | jq -e '.deployments | type == "array"' >/dev/null 2>&1 || die "Koyeb answered without a deployment list for $1"
  printf '%s' "$out" | jq -c '.deployments[0] // null' | koyeb_tsv
}
koyeb_cli_latest() {
  koyeb_valid "${1:-}" || die "Koyeb: \"${1:-}\" is not a service id"
  koyeb_call GET "/deployments?service_id=$1&limit=1" || die "Koyeb: could not read the deployments of $1"
}

# koyeb_history <service id> [n]: the last n deployments as a table for `deploys history`. COMMIT
# and TRIGGER come from metadata.trigger where Koyeb fills it (a git push); TOOK runs from created
# to succeeded (or terminated).
koyeb_history() {
  local n="${2:-20}" out
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  koyeb_valid "$1" || die "Koyeb: \"$1\" is not a service id"
  out="$(koyeb_call GET "/deployments?service_id=$1&limit=$n")" || die "Koyeb: could not read the deployments of $1"
  printf '%s' "$out" | jq -e '.deployments | type == "array"' >/dev/null 2>&1 || die "Koyeb answered without a deployment list for $1"
  printf '%s' "$out" | jq -r "$KOYEB_JQ"'.deployments[] | [(.created_at | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"),
      ((.metadata.trigger.git.sha // "") | tostring | .[0:7]), ((.metadata.trigger.type // "") | tostring | ascii_downcase | gsub("[^a-z_]"; "")),
      ((.created_at | t) as $x | ((.succeeded_at // .terminated_at) | t) as $y | if $x and $y then "\($y - $x)s" else "" end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

koyeb_url() {
  koyeb_valid "$1" || die "Koyeb: \"$1\" is not a service id"
  echo "https://app.koyeb.com/services/$1"
}

koyeb_setup_hint() { echo "create an API token in the Koyeb console, then: pbpaste | deploys koyeb set-key   (or set KOYEB_TOKEN)"; }

koyeb_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys koyeb set-key"
  key_shape_ok "$key" || die "That does not look like a Koyeb token"
  ( KOYEB_TOKEN="$key"; key_of() { printf '%s' "$KOYEB_TOKEN"; }; koyeb_services >/dev/null ) || die "Koyeb did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$KOYEB_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Koyeb token saved and working."
}

koyeb_doctor() {
  local src="missing" ok=false err="" n=null e
  if [ -n "${KOYEB_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${KOYEB_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$KOYEB_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(koyeb_services 2>"$e" | jq '.services | length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"koyeb", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      services:$n, expiresAt:null, rateLimit:null}'
}
