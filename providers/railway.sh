#!/bin/bash
# shellcheck disable=SC2016  # the $ in GraphQL queries and jq programs is theirs, never shell
# providers/railway.sh — the Railway provider for `deploys` (opt-in: deploys providers enable railway).
#
# Railway has one GraphQL endpoint. A "project" there holds services; one service in one
# environment (RAILWAY_ENVIRONMENT, else production, else the first) is one item here, and its id is
# "<service id>:<environment id>". A deploy builds a commit of the service's repository (the given one, else
# the branch's newest); without a repository it is a "redeploy" of the newest deployment. It is not a preview.
#
# autodeploy-off deletes the service's deployment trigger (the branch whose pushes Railway builds) after noting
# it in railway-triggers.json; autodeploy-on makes it again from there. Deploys from here name the commit
# themselves, so they need no trigger.
#
# Contract (docs/PROVIDERS.md): railway_meta, _ready, _json, _has, _off, _on, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: RAILWAY_API_TOKEN (an account or workspace token; a project token cannot list projects),
# else the keychain item deploy-center-railway. It goes to curl on stdin, never as an argument.
# Queries and mutations are made here; variables go in the JSON body, never into the query text.

RAILWAY_KEYCHAIN="deploy-center-railway${KC_SUFFIX:-}"
RAILWAY_API="${RAILWAY_API:-https://backboard.railway.com/graphql/v2}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$RAILWAY_API" in https://*) ;; *) echo "Railway: RAILWAY_API must be an https:// address; it is not used" >&2; RAILWAY_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F curl_cfg_quote >/dev/null || { _ra_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_ra_h" ] || . "$_ra_h"; unset _ra_h; }

railway_key() {
  local k=""
  # Read once per list (railway_json): its parallel reads must not each ask the keychain.
  if [ -n "${_RAILWAY_KEY:-}" ]; then printf '%s' "$_RAILWAY_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of railway)" || k=""
  elif [ -n "${RAILWAY_API_TOKEN:-}" ]; then k="$RAILWAY_API_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$RAILWAY_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Railway token. Create one at railway.com/account/tokens (an account or workspace token), then: pbpaste | deploys railway set-key (or set RAILWAY_API_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# railway_gql <query> [<variables as JSON>]: the "data" object on stdout. Every call is a POST. A
# mutation is never repeated (one that timed out may have started a redeploy); a query only reads and
# is asked again after a 429, a 5xx or no answer. This is curl on its own, not
# http_call, which asks again after a 429. The token goes to curl on stdin. A GraphQL error comes
# with HTTP 200, so it is checked here: the first message goes to stderr and the rc is 1.
railway_gql() {
  local q="$1" v="${2:-}" k qk body bf err hdr out code hint="" fix="pbpaste | deploys railway set-key"
  k="$(railway_key)" || return 1
  # Escaped for curl's config line; a control character is refused without a call (see heroku_call).
  qk="$(curl_cfg_quote "$k")" || { echo "Railway: the token has a line break or control character in it (a paste mistake?): set it again without" >&2; return 1; }
  [ -n "$v" ] || v='{}'
  [ -z "${RAILWAY_API_TOKEN:-}" ] || fix="check RAILWAY_API_TOKEN in the environment"
  body="$(jq -nc --arg q "$q" --argjson v "$v" '{query:$q, variables:$v}')" || return 1
  bf="$(mktemp)"; err="$(mktemp)"; hdr="$(mktemp)"; printf '%s' "$body" > "$bf"
  local try wait
  # Ctrl-C or kill: the temp files (a body can hold an environment value) go too, then the signal's exit status.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  # (single quotes: the handler runs inside this function, where the locals are still set)
  trap 'rm -f "$bf" "$err" "$hdr"; exit 130' INT
  trap 'rm -f "$bf" "$err" "$hdr"; exit 143' TERM
  for try in 1 2 3; do
    : > "$hdr"
    out="$(printf 'header = "Authorization: Bearer %s"\n' "$qk" | curl -sS --compressed -A "deploy-center-cli" --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 -X POST \
      -H "Content-Type: application/json" -H "Accept: application/json" -D "$hdr" -K - --data-binary "@$bf" -w '\n%{http_code}' "$RAILWAY_API" 2>"$err")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    [ "$code" != 000 ] || out="$(tail -n 1 "$err")"
    # Retry-After as http_call reads it: up to 60 s is waited out, more is reported at once.
    case "$q:$code" in
      query*:429) wait="$(declare -F http_retry_after >/dev/null && http_retry_after "$hdr" 2>/dev/null)"
        if [ -n "$wait" ] && [ "$wait" -gt 60 ]; then break; fi
        [ "$try" -lt 3 ] && { sleep "${wait:-$((try * 2 + RANDOM % 3))}"; continue; } ;;
      query*:5*|query*:000) [ "$try" -lt 3 ] && { sleep $((try * 2 + RANDOM % 3)); continue; } ;;
    esac
    break
  done
  rm -f "$bf" "$err" "$hdr"
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  if [[ "$code" != 2* ]]; then
    case "$code" in
      000) hint=" (no answer: network or timeout)" ;;
      401|403) hint=" (the token is wrong or expired: $fix)" ;;
      429) hint=" (rate limit: try again in a minute)" ;;
      5*) hint=" (Railway had a problem: try again later)" ;;
    esac
    echo "Railway POST -> HTTP $code$hint: $(printf '%s' "$out" | tr '\r\n\t' '   ' | cut -c1-200)" >&2; return 1
  fi
  printf '%s' "$out" | jq -e 'type == "object"' >/dev/null 2>&1 || { echo "Railway answered without JSON: $(printf '%s' "$out" | tr '\r\n\t' '   ' | cut -c1-120)" >&2; return 1; }
  if printf '%s' "$out" | jq -e '(.errors // []) | length > 0' >/dev/null 2>&1; then
    echo "Railway: $(printf '%s' "$out" | jq -r '.errors[0].message // "an error"' | tr '\r\n\t' '   ' | cut -c1-200)" >&2; return 1
  fi
  printf '%s' "$out" | jq -ce '.data | select(type == "object")' || { echo "Railway answered without data" >&2; return 1; }
}

RAILWAY_LIST_Q='query($a: String) { projects(first: 50, after: $a) { pageInfo { hasNextPage endCursor } edges { node { id name environments { pageInfo { hasNextPage } edges { node { id name } } } services { pageInfo { hasNextPage endCursor } edges { node { id name serviceInstances { pageInfo { hasNextPage } edges { node { environmentId latestDeployment { id status createdAt staticUrl meta } } } } } } } } } } }'
# The services after the first page of one project (the list query reads 50 or so per project).
RAILWAY_SERVICES_Q='query($p: String!, $a: String) { project(id: $p) { services(first: 50, after: $a) { pageInfo { hasNextPage endCursor } edges { node { id name serviceInstances { pageInfo { hasNextPage } edges { node { environmentId latestDeployment { id status createdAt staticUrl meta } } } } } } } } }'
RAILWAY_DEPLOYS_Q='query($s: String!, $e: String!) { deployments(first: 20, input: {serviceId: $s, environmentId: $e}) { edges { node { id status createdAt staticUrl meta canRollback } } } }'

# jq helpers. The timestamps end in Z (with or without fractions).
RAILWAY_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif test("^(INITIALIZING|QUEUED|WAITING|NEEDS_APPROVAL)$") then "queued"
    elif test("^(BUILDING|DEPLOYING)$") then "building"
    elif . == "SUCCESS" or . == "SLEEPING" then "ready"
    elif test("^(FAILED|CRASHED)$") then "failed"
    elif test("^(REMOVED|REMOVING|SKIPPED)$") then "canceled"
    else null end;
  def host($d): ($d.staticUrl // null) | if . then sub("^https?://";"") else null end;
  def dep_line: if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase // "")\t\(.status)" end;
'

railway_meta() {
  printf '{"id":"railway","label":"Railway","noun":"service","deployMeans":"build","defaultOn":false,"keyEnv":["RAILWAY_API_TOKEN"],"keychain":"%s","onDryRun":true,"caps":{"off":true,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":false}}\n' "$RAILWAY_KEYCHAIN"
}

railway_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && railway_key >/dev/null 2>&1; }

# <service id>:<environment id>, letters, digits and dashes (UUIDs).
railway_ids() {  # railway_ids <id>: sets RW_S and RW_E, rc 1 when it is not one
  case "$1" in *:*) ;; *) return 1 ;; esac
  RW_S="${1%%:*}"; RW_E="${1#*:}"
  case "$RW_S$RW_E" in ''|*[!A-Za-z0-9:-]*|*:*) return 1 ;; esac
  [ -n "$RW_S" ] && [ -n "$RW_E" ]
}

# The services of every project as one flat list: {project, projectId, sname, sid, eid, dep}.
railway_items() {
  local d all='{"projects":{"edges":[]}}' after="" more
  # Projects come 50 at a time; pageInfo says whether another page follows (the same cursor twice ends it).
  while :; do
    d="$(railway_gql "$RAILWAY_LIST_Q" "$(jq -nc --arg a "$after" 'if $a == "" then {} else {a:$a} end')")" || return 1
    # Both documents go in through stdin: --argjson is capped near 128 KiB, a 50-project page is not.
    all="$(printf '%s\n%s\n' "$all" "$d" | jq -sc '.[0] as $a | .[1] as $b | $a | .projects.edges += ($b.projects.edges // [])' 2>/dev/null)" \
      || { echo "Railway answered without a project list" >&2; return 1; }
    more="$(printf '%s' "$d" | jq -r 'if .projects.pageInfo.hasNextPage == true then (.projects.pageInfo.endCursor // "") else "" end' 2>/dev/null)"
    [ -n "$more" ] && [ "$more" != "$after" ] || break
    after="$more"
  done
  # A project with more services than the first page: the rest page by page (the same cursor twice ends it).
  local pid cur pd
  for pid in $(printf '%s' "$all" | jq -r '(.projects.edges // [])[].node | select(.services.pageInfo.hasNextPage == true and (.services.pageInfo.endCursor // "") != "") | .id' 2>/dev/null); do
    case "$pid" in ''|*[!A-Za-z0-9-]*) continue ;; esac
    cur="$(printf '%s' "$all" | jq -r --arg p "$pid" '(.projects.edges // [])[].node | select(.id == $p) | .services.pageInfo.endCursor')"
    while [ -n "$cur" ]; do
      pd="$(railway_gql "$RAILWAY_SERVICES_Q" "$(jq -nc --arg p "$pid" --arg a "$cur" '{p:$p, a:$a}')")" || break
      all="$(printf '%s\n%s\n' "$all" "$pd" | jq -sc --arg p "$pid" '.[0] as $a | .[1] as $b | $a | .projects.edges |= map(if .node.id == $p then
          .node.services.edges += ($b.project.services.edges // []) | .node.services.pageInfo = ($b.project.services.pageInfo // {hasNextPage:false}) else . end)' 2>/dev/null)" || break
      more="$(printf '%s' "$pd" | jq -r 'if .project.services.pageInfo.hasNextPage == true then (.project.services.pageInfo.endCursor // "") else "" end' 2>/dev/null)"
      [ "$more" != "$cur" ] || break
      cur="$more"
    done
  done
  # Environments and service instances: only the first page is read; say so when a project has more.
  local cut; cut="$(printf '%s' "$all" | jq -r '[(.projects.edges // [])[].node | select(.environments.pageInfo.hasNextPage == true or .services.pageInfo.hasNextPage == true
      or any((.services.edges // [])[]; .node.serviceInstances.pageInfo.hasNextPage == true)) | .name] | join(", ")' 2>/dev/null)" || cut=""
  [ -z "$cut" ] || echo "Railway: the services or environments of $cut are not listed completely" >&2
  if [ -n "${RAILWAY_ENVIRONMENT:-}" ] && printf '%s' "$all" | jq -e --arg want "$RAILWAY_ENVIRONMENT" \
      '(.projects.edges // []) | length > 0 and all(.[]; [.node.environments.edges[].node.name] | index($want) == null)' >/dev/null 2>&1; then
    echo "Railway: no project has an environment \"$RAILWAY_ENVIRONMENT\" (RAILWAY_ENVIRONMENT)" >&2; return 1
  fi
  local skip; skip="$(printf '%s' "$all" | jq -r --arg want "${RAILWAY_ENVIRONMENT:-production}" --arg strict "${RAILWAY_ENVIRONMENT:-}" '
    [ (.projects.edges // [])[].node | [.environments.edges[].node.name] as $n
      | select(($n | index($want)) == null and ($strict != "" or ($n | length) > 1)) | .name ] | join(", ")' 2>/dev/null)" || skip=""
  [ -z "$skip" ] || echo "Railway: no environment \"${RAILWAY_ENVIRONMENT:-production}\" in $skip, so it is left out (RAILWAY_ENVIRONMENT picks another)" >&2
  printf '%s' "$all" | jq -c --arg want "${RAILWAY_ENVIRONMENT:-production}" --arg strict "${RAILWAY_ENVIRONMENT:-}" '
    [ (.projects.edges // [])[].node as $p
      | ($p.environments.edges | map(.node)) as $envs
      # Another environment only when none was asked for and the project has just one.
      | (($envs | map(select(.name == $want)) | .[0]) // (if $strict == "" and ($envs | length) == 1 then $envs[0] else null end)) as $env
      | select($env != null)
      | $p.services.edges[].node as $s
      | {project:$p.name, projectId:$p.id, sname:$s.name, sid:$s.id, eid:$env.id, env:$env.name,
         dep:(($s.serviceInstances.edges | map(.node) | map(select(.environmentId == $env.id)) | .[0].latestDeployment) // null)} ]' 2>/dev/null \
    || { echo "Railway answered without a project list" >&2; return 1; }
}

# A service by name ("web", or "project/web" where two share a name) or by id.
railway_has() {
  local items id
  items="$(railway_items)" || return 2
  id="$(printf '%s' "$items" | jq -r --arg n "$1" '
    (map(.sname) | group_by(.) | map({(.[0]): length}) | add // {}) as $c
    | .[] | select((if $c[.sname] > 1 then .project + "/" + .sname else .sname end) == $n or (.sid + ":" + .eid) == $n or ($c[$n] > 1 and .sname == $n)) | (.sid + ":" + .eid)')"
  [ -n "$id" ] || return 1
  # Never pick one of several at random.
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Railway services are named \"$1\"; use project/service or the service id: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}

railway_json() {
  local _RAILWAY_KEY=""; _RAILWAY_KEY="$(railway_key 2>/dev/null)" || _RAILWAY_KEY=""
  local items
  items="$(railway_items)" || die "Could not list Railway services"
  # The newest deployment failed or still builds: what is live is the last one that succeeded (one more read each).
  local key live
  for key in $(printf '%s' "$items" | jq -r '.[] | select(.dep != null and .dep.status != "SUCCESS") | "\(.sid):\(.eid)"'); do
    live="$(railway_deploys "$key" 2>/dev/null | jq -c 'map(select(.status == "SUCCESS")) | .[0].meta // empty' 2>/dev/null)" || live=""
    [ -n "$live" ] || continue
    items="$(printf '%s' "$items" | jq -c --arg k "$key" --argjson m "$live" 'map(if "\(.sid):\(.eid)" == $k then .live = $m else . end)')"
  done
  # Switched off from here: whether a trigger is there again is asked (one read each). An answer that cannot be
  # read leaves auto as it was, so "off" is never claimed without one.
  local tr
  for key in $(railway_off_keys); do
    printf '%s' "$items" | jq -e --arg k "$key" 'any(.[]; "\(.sid):\(.eid)" == $k)' >/dev/null || continue
    tr="$(railway_triggers "$key" "$(printf '%s' "$items" | jq -r --arg k "$key" '[.[] | select("\(.sid):\(.eid)" == $k)][0].projectId')" 2>/dev/null)" || continue
    items="$(printf '%s' "$items" | jq -c --arg k "$key" --argjson t "$tr" 'map(if "\(.sid):\(.eid)" == $k then .triggers = ($t | length) else . end)')"
  done
  printf '%s' "$items" | jq "$RAILWAY_JQ"'
    (map(.sname) | group_by(.) | map({(.[0]): length}) | add // {}) as $c
    | map(. as $i | ($i.dep // {}) as $d | ($d.meta // {}) as $m
      | ($d.status | phase) as $ph
      | {name:(if $c[$i.sname] > 1 then $i.project + "/" + $i.sname else $i.sname end),
         id:($i.sid + ":" + $i.eid), auto:(if $i.triggers != null then $i.triggers > 0 else ($m.repo // null) != null end), deployable:($d.id != null), paused:false,
         repo:($m.repo // null), ref:($m.branch // null),
         domain:host($d), url:(host($d) | if . then "https://" + . else null end),
         dashboardUrl:("https://railway.com/project/" + $i.projectId + "/service/" + $i.sid + "?environmentId=" + $i.eid),
         lastAt:($d.createdAt | t), lastState:($d.status // null),
         lastSha:(if $ph == "ready" then ($m.commitHash // null) else ($i.live.commitHash // null) end),
         lastMsg:((if $ph == "ready" then $m.commitMessage else $i.live.commitMessage end) | if . then split("\n")[0] else null end),
         # A redeploy needs a deployment to build again: a service without one is shown, not deployable.
         fetchError:null, phase:$ph, latestId:($d.id // null), environment:$i.env})
    | sort_by(.name | ascii_downcase)'
}

railway_off_file() { echo "${DEPLOYS_CONFIG:-${CONFIG_DIR:-$HOME/.config/deploys}}/railway-triggers.json"; }
railway_off_state() {  # the whole file as an object, {} when there is none or it is not readable
  jq -ce 'select(type == "object")' "$(railway_off_file)" 2>/dev/null || echo '{}'
}
railway_off_keys() { railway_off_state | jq -r 'keys[] | select(test("^[A-Za-z0-9-]+:[A-Za-z0-9-]+$"))'; }
# railway_off_write <jq filter> [jq args...]: the file changed under a lock (0600).
railway_off_write() {
  local f filter="$1" out rc=0; shift
  f="$(railway_off_file)"; mkdir -p "$(dirname "$f")" || return 1
  file_lock "$f" 60 || { echo "Railway: $f is locked by another run" >&2; return 1; }
  out="$(railway_off_state | jq -c "$@" "$filter")" && ( umask 077; printf '%s\n' "$out" > "$f.tmp.$$" ) && mv -f "$f.tmp.$$" "$f" || rc=1
  file_unlock "$f"; return "$rc"
}

RAILWAY_TRIGGERS_Q='query($p: String!, $e: String!, $s: String!) { deploymentTriggers(projectId: $p, environmentId: $e, serviceId: $s, first: 50) { edges { node { id provider repository branch checkSuites } } } }'
# railway_triggers <id> <project id>: the triggers of a service instance, as a JSON array.
railway_triggers() {
  local d
  railway_ids "$1" || { echo "Railway: \"$1\" is not a service id (<service id>:<environment id>)" >&2; return 1; }
  d="$(railway_gql "$RAILWAY_TRIGGERS_Q" "$(jq -nc --arg p "$2" --arg e "$RW_E" --arg s "$RW_S" '{p:$p, e:$e, s:$s}')")" || return 1
  printf '%s' "$d" | jq -ce '.deploymentTriggers.edges | select(type == "array") | map(.node)' || { echo "Railway answered without deployment triggers" >&2; return 1; }
}

# railway_one <name or id>: sets RW_ID, RW_P (project id) and RW_NAME from the list of services.
railway_one() {
  local id items
  case "$1" in *:*) id="$1" ;; *) id="$(railway_has "$1")" || die "Railway service $1 not found" ;; esac
  railway_ids "$id" || die "Railway: \"$id\" is not a service id (<service id>:<environment id>)"
  items="$(railway_items)" || die "Railway: could not list the services"
  RW_ID="$id"
  RW_P="$(printf '%s' "$items" | jq -r --arg k "$id" '[.[] | select("\(.sid):\(.eid)" == $k)][0].projectId // empty')"
  RW_NAME="$(printf '%s' "$items" | jq -r --arg k "$id" '[.[] | select("\(.sid):\(.eid)" == $k)][0] | "\(.project)/\(.sname)" // empty')"
  [ -n "$RW_P" ] || die "Railway service $1 not found"
}

# railway_off <id|name>|--all
railway_off() {
  [ -n "${1:-}" ] || die "Give a name or --all"
  if [ "$1" = --all ]; then
    local ids id bad=0
    ids="$(railway_items)" || die "Railway: could not list the services"
    ids="$(printf '%s' "$ids" | jq -r '.[] | select(.dep.meta.repo != null) | "\(.sid):\(.eid)"')"
    for id in $ids; do ( railway_off_one "$id" ) || bad=$((bad + 1)); done
    [ "$bad" = 0 ] || die "$bad Railway service(s) could not be switched off (see above); the others are done"
    echo "Done. No Railway service with a repository deploys on push any more."
    return 0
  fi
  case "$1" in -*) die "Unknown option $1. Usage: deploys railway autodeploy-off <service>|--all" ;; esac
  railway_off_one "$1"
}
railway_off_one() {
  local t tid left
  railway_one "$1"
  t="$(railway_triggers "$RW_ID" "$RW_P")" || die "Railway: could not read the triggers of $RW_NAME"
  # Noted before anything is deleted; a second run keeps what an earlier one noted.
  railway_off_write '.[$k] = (((.[$k] // []) + $t) | unique_by([.provider, .repository, .branch]))' --arg k "$RW_ID" \
    --argjson t "$(printf '%s' "$t" | jq -c 'map({provider, repository, branch, checkSuites})')" \
    || die "Railway: could not note the triggers of $RW_NAME; nothing was changed"
  if [ "$(printf '%s' "$t" | jq length)" = 0 ]; then echo "Railway: $RW_NAME already does not deploy on push."; return 0; fi
  for tid in $(printf '%s' "$t" | jq -r '.[].id | select(test("^[A-Za-z0-9-]+$"))'); do
    railway_gql 'mutation($id: String!) { deploymentTriggerDelete(id: $id) }' "$(jq -nc --arg id "$tid" '{id:$id}')" \
      | jq -e '.deploymentTriggerDelete == true' >/dev/null || die "Railway did not remove the trigger of $RW_NAME"
  done
  left="$(railway_triggers "$RW_ID" "$RW_P")" || die "Railway: could not read back the triggers of $RW_NAME"
  [ "$(printf '%s' "$left" | jq length)" = 0 ] || die "Railway: $RW_NAME still has a deployment trigger"
  echo "Railway: $RW_NAME does not deploy on push any more (undo: deploys railway autodeploy-on $RW_NAME)."
}

# railway_on <id|name>|--all [--dry-run]
# shellcheck source=../lib/onmany.sh
declare -F on_many >/dev/null || [ ! -f "${BASH_SOURCE[0]%/*}/../lib/onmany.sh" ] || . "${BASH_SOURCE[0]%/*}/../lib/onmany.sh"
railway_on() { on_many railway "Railway" railway_on_one "$(railway_off_keys)" "$@"; }
railway_cli_autodeploy_on() { railway_on "$@"; }
railway_on_one() {
  local saved now body
  railway_one "$1"
  saved="$(railway_off_state | jq -c --arg k "$RW_ID" '.[$k] // empty')"
  [ -n "$saved" ] || { echo "Railway: $RW_NAME was not switched off by this tool; nothing to do."; return 0; }
  now="$(railway_triggers "$RW_ID" "$RW_P")" || die "Railway: could not read the triggers of $RW_NAME"
  railway_ids "$RW_ID"
  # One already there for the same repository and branch (made by hand meanwhile) is not made twice.
  while IFS= read -r body; do
    [ -n "$body" ] || continue
    railway_gql 'mutation($i: DeploymentTriggerCreateInput!) { deploymentTriggerCreate(input: $i) { id } }' "$body" \
      | jq -e '.deploymentTriggerCreate.id | strings' >/dev/null || die "Railway did not make the trigger of $RW_NAME again"
  done < <(printf '%s' "$saved" | jq -c --argjson now "$now" --arg p "$RW_P" --arg e "$RW_E" --arg s "$RW_S" '
    .[] | . as $t | select(any($now[]; .repository == $t.repository and .branch == $t.branch) | not)
    | {i:{projectId:$p, environmentId:$e, serviceId:$s, provider, repository, branch, checkSuites:(.checkSuites // false)}}')
  railway_off_write 'del(.[$k])' --arg k "$RW_ID" || die "Railway: could not update $(railway_off_file)"
  if [ "$(printf '%s' "$saved" | jq length)" = 0 ]; then echo "Railway: $RW_NAME had no trigger before; nothing to make again."
  else echo "Railway: $RW_NAME deploys on push again."; fi
}

# The newest deployments of a service, newest first, as a JSON array of nodes.
railway_deploys() {  # railway_deploys <id>
  local d
  railway_ids "$1" || { echo "Railway: \"$1\" is not a service id (<service id>:<environment id>)" >&2; return 1; }
  d="$(railway_gql "$RAILWAY_DEPLOYS_Q" "$(jq -nc --arg s "$RW_S" --arg e "$RW_E" '{s:$s, e:$e}')")" || return 1
  printf '%s' "$d" | jq -ce '.deployments.edges | map(.node) | select(type == "array")' || { echo "Railway answered without deployments" >&2; return 1; }
}

# railway_history <id> <n>: the newest deployments as a table for `deploys history` (at most 100).
# Newest first, as Railway sends them. Railway names no trigger and no end time in a deployment, so
# TRIGGER is meta.reason where it is set and TOOK stays "-".
railway_history() {
  local n="${2:-20}" d
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  n=$((10#$n))
  [ "$n" -le 100 ] || n=100
  railway_ids "${1:-}" || die "Railway: \"${1:-}\" is not a service id (<service id>:<environment id>)"
  # The query of railway_deploys, asking for n instead of 20 (n is a number: checked above).
  d="$(railway_gql "${RAILWAY_DEPLOYS_Q/first: 20/first: $n}" \
    "$(jq -nc --arg s "$RW_S" --arg e "$RW_E" '{s:$s, e:$e}')")" || die "Railway: could not read the deployments of $1"
  printf '%s' "$d" | jq -e '.deployments.edges | type == "array"' >/dev/null 2>&1 || die "Railway answered without deployments for $1"
  printf '%s' "$d" | jq -r --argjson n "$n" "$RAILWAY_JQ"'.deployments.edges | map(.node) | .[:$n][]
      | (.meta // {}) as $m
      | [(.createdAt | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"),
         (($m.commitHash // "") | tostring | .[0:7]), (($m.reason // "") | tostring | ascii_downcase | gsub("[^a-z_]"; "")), "-"]
      | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

# railway_newer <id> <previous newest>: a new deployment shows up a moment after the mutation; prints the
# newest one once it is not the previous one, nothing when none appears.
railway_newer() {
  local n=0 one max="${DEPLOYS_RAILWAY_POLLS:-5}"
  case "$max" in ''|*[!0-9]*) max=5 ;; esac
  while [ "$n" -lt "$max" ]; do
    one="$(railway_deploys "$1" 2>/dev/null | jq -c --arg p "$2" '.[0] | select(. != null and .id != $p)')" || one=""
    if [ -n "$one" ]; then printf '%s' "$one"; return 0; fi
    n=$((n + 1)); sleep 2
  done
  return 0
}

railway_deploy_json() {
  local id="${1:-}" prev new="" lock="" d sha="" repo branch dep=""
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Railway cannot deploy a preview from here" ;;
      --sha) sha="${2:-}"; [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "Railway needs the full 40-character commit id after --sha"; shift ;;
      --no-cache) die "Railway cannot build without a cache from here" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <service id>" ;;
    esac; shift
  done
  railway_ids "$id" || die "Railway: \"$id\" is not a service id (<service id>:<environment id>)"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "railway-$id")" || exit 1; fi
  d="$(railway_deploys "$id")" || { rm -f "$lock"; die "Railway: could not read the deployments of $id"; }
  prev="$(printf '%s' "$d" | jq -r '.[0].id // ""')"
  # A redeploy builds the same source again, so a newer commit would stay waiting and be paid for again and
  # again: a service from a repository is built from its branch's newest commit (serviceInstanceDeployV2).
  repo="$(printf '%s' "$d" | jq -r '.[0].meta.repo // ""')"; branch="$(printf '%s' "$d" | jq -r '.[0].meta.branch // ""')"
  if [ -z "$sha" ] && [ -n "$repo" ] && [ -n "$branch" ]; then
    sha="$(gh api "repos/$repo/commits/$(jq -rn --arg b "$branch" '$b|@uri')" --jq .sha 2>/dev/null)" || sha=""
    [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { sha=""; echo "Railway: the newest commit of $branch could not be read (gh): building the same source again" >&2; }
  fi
  if [ -n "$sha" ]; then
    dep="$(start_post railway_gql 'mutation($s: String!, $e: String!, $c: String!) { serviceInstanceDeployV2(serviceId: $s, environmentId: $e, commitSha: $c) }' \
      "$(jq -nc --arg s "$RW_S" --arg e "$RW_E" --arg c "$sha" '{s:$s, e:$e, c:$c}')" | jq -er '.serviceInstanceDeployV2 | strings')" \
      || { start_unlock "$lock"; die "Railway did not start the deploy of ${sha:0:7} for $id"; }
  else
    echo "Railway: redeploying the newest deployment of $id (no new commit is built)" >&2
    start_post railway_gql 'mutation($s: String!, $e: String!) { serviceInstanceRedeploy(serviceId: $s, environmentId: $e) }' \
      "$(jq -nc --arg s "$RW_S" --arg e "$RW_E" '{s:$s, e:$e}')" | jq -e '.serviceInstanceRedeploy == true' >/dev/null 2>&1 \
      || { start_unlock "$lock"; die "Railway did not start the redeploy of $id"; }
  fi
  new="$(railway_newer "$id" "$prev")"
  if [ -z "$new" ]; then
    echo "Railway: the deploy is accepted but its deployment is not listed yet; see: deploys railway latest $id" >&2
    jq -nc --arg d "$dep" '{id:(if $d == "" then null else $d end), url:null, state:"QUEUED", phase:"queued"}'
  else
    printf '%s' "$new" | jq -c "$RAILWAY_JQ"'{id, url:(host(.) | if . then "https://" + . else null end), state:.status, phase:(.status | phase)}'
  fi
}

railway_status() {
  local id="$1" dep="${2:-}" d line
  case "$dep" in ''|*[!A-Za-z0-9-]*) die "Usage: status <service id> <deployment id>" ;; esac
  d="$(railway_deploys "$id")" || die "Railway: could not read the deployments of $id"
  line="$(printf '%s' "$d" | jq -r --arg d "$dep" "$RAILWAY_JQ"'(map(select(.id == $d)) | .[0]) // null | dep_line')"
  [ "$line" != "$(printf 'none\t\tnone')" ] || die "Railway: deployment $dep is not among the newest of $id"
  printf '%s\n' "$line"
}
railway_cli_status() {
  local d one
  case "${2:-}" in ''|*[!A-Za-z0-9-]*) die "Usage: status <service id> <deployment id>" ;; esac
  d="$(railway_deploys "${1:-}")" || die "Railway: could not read the deployments of ${1:-}"
  one="$(printf '%s' "$d" | jq --arg d "$2" '[.[] | select(.id == $d)][0] // empty')"
  [ -n "$one" ] || die "Railway: deployment $2 is not among the newest of $1"
  printf '%s\n' "$one"
}

railway_latest() {
  local d
  d="$(railway_deploys "$1")" || die "Railway: could not read the deployments of $1"
  printf '%s' "$d" | jq -r "$RAILWAY_JQ"'.[0] // null | dep_line'
}
railway_cli_latest() {
  local d
  d="$(railway_deploys "${1:-}")" || die "Railway: could not read the deployments of ${1:-}"
  printf '%s' "$d" | jq '.[0] // null'
}

railway_cancel() {
  local dep="${2:-}" d
  case "$dep" in ''|*[!A-Za-z0-9-]*) die "Railway: \"$dep\" is not a deployment id" ;; esac
  # A deployment that already finished (live, failed or canceled) is not cancelled: Railway would stop the running one.
  d="$(railway_deploys "${1:-}")" || die "Railway: could not read the deployments of ${1:-}"
  case "$(printf '%s' "$d" | jq -r --arg d "$dep" "$RAILWAY_JQ"'(map(select(.id == $d)) | .[0]) // null | dep_line' | cut -f2)" in
    ready|failed|canceled) die "Railway: deployment $dep is not running; nothing to cancel" ;;
  esac
  railway_gql 'mutation($d: String!) { deploymentCancel(id: $d) }' "$(jq -nc --arg d "$dep" '{d:$d}')" \
    | jq -e '.deploymentCancel == true' >/dev/null 2>&1 || die "Railway did not cancel deployment $dep"
  jq -nc --arg d "$dep" '{id:$d, state:"canceled", phase:"canceled", message:"Railway: deployment \($d) canceled"}'
}

# railway_rollback_target <id>: the deployment a rollback goes back to (reads only), as
# {id, sha, createdAt, wasLive, liveId}: the newest one after the live one that Railway still lets go back to.
# A REMOVED one was live and replaced; for the others Railway does not say. railway_rollback uses it.
railway_rollback_target() {
  local d t
  d="$(railway_deploys "${1:-}")" || die "Railway: could not read the deployments of ${1:-}"
  t="$(printf '%s' "$d" | jq -c "$RAILWAY_JQ"'(map(.status == "SUCCESS" or .status == "SLEEPING") | index(true)) as $live
    | if $live == null then empty else .[$live] as $l
      # a rollback is a new deployment of an old commit: search behind the oldest one of the live commit
      | ($l.meta.commitHash // null) as $c
      | ([to_entries[] | select(.value.meta.commitHash == $c) | .key] | last) as $f
      # only when another commit lies between: redeploys of one commit are no rollback
      | (if $c != null and any(.[$live:$f][]; .meta.commitHash != $c) then $f else $live end) as $o
      | ([.[($o + 1):][] | select(.canRollback == true)][0] // empty)
      | {id, sha:(.meta.commitHash // null), createdAt:(.createdAt | t), wasLive:(if .status == "REMOVED" then true else null end), liveId:($l.id // null)} end')"
  [ -n "$t" ] || die "Railway: $1 has no earlier deployment to go back to"
  printf '%s\n' "$t"
}

# railway_rollback_lookup <id> <deploy>: the named deploy as {sha, createdAt} for `rollback --dry-run`; nothing when a rollback cannot go there.
railway_rollback_lookup() {
  local d
  d="$(railway_deploys "$1")" || die "Railway: could not read the deployments of $1"
  printf '%s' "$d" | jq -c --arg w "$2" "$RAILWAY_JQ"'[.[] | select(.id == $w)][0] // empty
    | {sha:(.meta.commitHash // null), createdAt:(.createdAt | t)}'
}

railway_rollback() {
  local t target prev new="" lock=""
  if [ -n "${2:-}" ]; then
    case "$2" in -*|*[!A-Za-z0-9-]*) die "Not a deployment id: $2" ;; esac
    target="$2"
  else
    t="$(railway_rollback_target "$1")" || exit 1
    target="$(printf '%s' "$t" | jq -r .id)"
  fi
  prev="$(railway_deploys "$1" 2>/dev/null | jq -r '.[0].id // empty')" || prev=""
  if declare -F start_lock >/dev/null; then lock="$(start_lock "railway-$1")" || exit 1; fi
  start_post railway_gql 'mutation($d: String!) { deploymentRollback(id: $d) }' "$(jq -nc --arg d "$target" '{d:$d}')" \
    | jq -e '.deploymentRollback == true' >/dev/null 2>&1 || { start_unlock "${lock:-}"; die "Railway did not roll $1 back"; }
  # The rollback is a deployment of its own. Never the target's id: that one stays REMOVED, and watching it
  # would report the rollback as canceled. Without a list from before, a new one cannot be told apart.
  [ -z "$prev" ] || new="$(railway_newer "$1" "$prev")"
  jq -nc --arg t "$target" --argjson d "${new:-null}" "$RAILWAY_JQ"'{id:($d.id // null), state:($d.status // "rolling back"),
    phase:(($d.status // null | phase) // "building"), target:$t, message:"Railway: going back to deployment \($t)"}'
}

# railway_logs <id> <lines> [deployment id]: the end of the build log.
railway_logs() {
  local id="$1" lines="${2:-200}" dep="${3:-}" out
  case "$lines" in ''|*[!0-9]*) die "Usage: logs <service id> <lines> [deployment id]" ;; esac
  # jq's .[-0:] is the whole array, and 08 is no number to $((…)): 0 is refused, the rest read in base 10.
  lines=$((10#$lines)); [ "$lines" -gt 0 ] || die "lines must be a number, 1 or more"
  if [ -z "$dep" ]; then
    dep="$(railway_deploys "$id" | jq -r '.[0].id // empty')" || die "Railway: could not read the deployments of $id"
    [ -n "$dep" ] || die "Railway: $id has no deployments yet"
  fi
  case "$dep" in *[!A-Za-z0-9-]*) die "Railway: \"$dep\" is not a deployment id" ;; esac
  out="$(railway_gql 'query($d: String!, $n: Int) { buildLogs(deploymentId: $d, limit: $n) { message } }' \
    "$(jq -nc --arg d "$dep" --argjson n "$lines" '{d:$d, n:$n}')")" || die "Railway: could not read the build log of $dep"
  printf '%s' "$out" | jq -r --argjson n "$lines" '(.buildLogs // []) | map(.message // "") | .[-$n:] | .[]'
}

# The service's address, or its page at Railway (with --dashboard, or when it has no public domain).
railway_url() {
  local items u
  railway_ids "${1:-}" || die "Railway: \"${1:-}\" is not a service id (<service id>:<environment id>)"
  items="$(railway_items)" || die "Could not read Railway services"
  u="$(printf '%s' "$items" | jq -r --arg i "$1" --arg dash "${2:-}" "$RAILWAY_JQ"'
    map(select((.sid + ":" + .eid) == $i)) | .[0] // empty | . as $x
    | ("https://railway.com/project/" + $x.projectId + "/service/" + $x.sid + "?environmentId=" + $x.eid) as $page
    | if $dash == "--dashboard" then $page
      else (host($x.dep // {}) | if . then "https://" + . else $page end) end' | head -n 1)"
  [ -n "$u" ] || die "Railway: no service $1"
  printf '%s\n' "$u"
}

railway_setup_hint() { echo "pbpaste | deploys railway set-key   (an account or workspace token from railway.com/account/tokens, or set RAILWAY_API_TOKEN)"; }

railway_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys railway set-key"
  key_shape_ok "$key" || die "That does not look like a Railway token"
  ( RAILWAY_API_TOKEN="$key"; key_of() { printf '%s' "$RAILWAY_API_TOKEN"; }; railway_items >/dev/null ) || die "Railway did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$RAILWAY_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Railway token saved and working."
}

railway_doctor() {
  local src="missing" ok=false err="" n=null e items
  if [ -n "${RAILWAY_API_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${RAILWAY_API_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$RAILWAY_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if items="$(railway_items 2>"$e")" && n="$(printf '%s' "$items" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"railway", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end), services:$n, expiresAt:null, rateLimit:null}'
}
