#!/bin/bash
# providers/cfworkers.sh — the Cloudflare Workers provider for `deploys` (opt-in: deploys providers enable cfworkers).
# Workers, not Pages (that is providers/cloudflare.sh).
#
# What the API (api.cloudflare.com/client/v4, cloudflare/api-schemas) gives from here: the Worker scripts, their
# deployments (which version serves the traffic) and, where Workers Builds is connected to Git, their builds.
# "deploy" is a Workers Build of the production trigger's branch (or --sha); without such a trigger nothing can
# be started from here (code is uploaded with wrangler). "rollback" is a new deployment of the version that
# served before, at 100 %.
#
# Contract (docs/PROVIDERS.md): cfworkers_meta, _ready, _json, _has, _off, _deploy_json, _status, _latest,
# _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: CFWORKERS_TOKEN or CLOUDFLARE_API_TOKEN (an API token), else the keychain item deploy-center-cfworkers.
# It goes to curl on stdin (lib/http.sh), never as an argument. Account: CLOUDFLARE_ACCOUNT_ID, then accountId in
# cfworkers.json in the config folder (deploys cfworkers account <id>), then the only account the token sees.

CFWORKERS_KEYCHAIN="deploy-center-cfworkers"
CFWORKERS_API="${CFWORKERS_API:-https://api.cloudflare.com/client/v4}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$CFWORKERS_API" in https://*) ;; *) echo "Cloudflare Workers: CFWORKERS_API must be an https:// address; it is not used" >&2; CFWORKERS_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _cfw_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_cfw_h" ] || . "$_cfw_h"; unset _cfw_h; }

cfworkers_key() {
  local k=""
  # Read once per list (cfworkers_json): its parallel reads must not each ask the keychain.
  if [ -n "${_CFW_KEY:-}" ]; then printf '%s' "$_CFW_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of cfworkers)" || k=""
  elif [ -n "${CFWORKERS_TOKEN:-}" ]; then k="$CFWORKERS_TOKEN"
  elif [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then k="$CLOUDFLARE_API_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$CFWORKERS_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Cloudflare API token. $(cfworkers_setup_hint)" >&2; return 1; }
  printf '%s' "$k"
}

# cfworkers_call METHOD PATH [BODY]: the whole answer on stdout; on failure the reason on stderr, rc 1.
# A build carries the environment variables of its trigger: they are dropped here, before anything else sees them.
cfworkers_call() {
  local k e out rc=0 fix="pbpaste | deploys cfworkers set-key"
  declare -F http_call >/dev/null || { echo "Cloudflare Workers: lib/http.sh is missing" >&2; return 1; }
  k="$(cfworkers_key)" || return 1
  [ -z "${CFWORKERS_TOKEN:-}${CLOUDFLARE_API_TOKEN:-}" ] || fix="check CFWORKERS_TOKEN or CLOUDFLARE_API_TOKEN in the environment"
  e="$(mktemp)"
  # local, not a prefix assignment: a prefix would export the token into the environment of curl and jq.
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  out="$( (http_call "Cloudflare" "$1" "$CFWORKERS_API$2" "${3:-}") 2>"$e")" || rc=$?
  if [ "$rc" != 0 ]; then sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; rm -f "$e"; return "$rc"; fi
  [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2
  rm -f "$e"
  # Every good answer is {"success":true,"result":…}; anything else (an empty body, a proxy's page) is an error.
  printf '%s' "$out" | jq -ce 'select(.success == true) | del(.. | objects | .environment_variables)' 2>/dev/null \
    || { echo "Cloudflare $1 ${2%%\?*}: not a successful answer: $(printf '%s' "$out" | jq -r '[.errors[]?.message] | join("; ")' 2>/dev/null | cut -c1-200)" >&2; return 1; }
}

# Worker names and ids go into API paths: letters, digits, "-" and "_" only.
cfworkers_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }
cfworkers_dir() { printf '%s' "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

# cfworkers_accounts: every account the token sees as [{id, name}], 50 per page, at most 10 pages.
cfworkers_accounts() {
  local out all="" page=1 total
  while :; do
    out="$(cfworkers_call GET "/accounts?per_page=50&page=$page")" || return 1
    all="$all$(printf '%s' "$out" | jq -c '.result[]? | {id, name}')"$'\n'
    total="$(printf '%s' "$out" | jq -r '.result_info.total_pages // 1')"
    [[ "$total" =~ ^[0-9]+$ ]] || total=1
    [ "$page" -lt "$total" ] || break
    page=$((page + 1))
    [ "$page" -le 10 ] || { echo "Cloudflare Workers: more than 10 pages of accounts; set CLOUDFLARE_ACCOUNT_ID" >&2; break; }
  done
  printf '%s' "$all" | jq -cs '.'
}

cfworkers_account() {
  local id="" all n f
  if [ -n "${_CFW_ACCOUNT:-}" ]; then printf '%s' "$_CFW_ACCOUNT"; return 0; fi
  f="$(cfworkers_dir)/cfworkers.json"
  if [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then id="$CLOUDFLARE_ACCOUNT_ID"
  elif [ -s "$f" ]; then id="$(jq -r '.accountId // empty' "$f" 2>/dev/null)" || id=""
  fi
  if [ -z "$id" ]; then
    all="$(cfworkers_accounts)" || return 1
    n="$(printf '%s' "$all" | jq 'length')"
    case "$n" in
      1) id="$(printf '%s' "$all" | jq -r '.[0].id')" ;;
      0) echo "Cloudflare Workers: the token sees no account; set CLOUDFLARE_ACCOUNT_ID" >&2; return 1 ;;
      *) printf '%s' "$all" | jq -r '.[] | "  \(.id)  \(.name)"' >&2
         echo "Cloudflare Workers: several accounts. Choose one: deploys cfworkers account <id> (or set CLOUDFLARE_ACCOUNT_ID)" >&2; return 1 ;;
    esac
  fi
  [[ "$id" =~ ^[A-Za-z0-9]+$ ]] || { echo "Cloudflare Workers: \"$id\" is not an account id (letters and digits)" >&2; return 1; }
  printf '%s' "$id"
}
cfworkers_cli_account() {
  local d f
  if [ -z "${1:-}" ]; then cfworkers_account || die "Cloudflare Workers: no account"; echo; return 0; fi
  [[ "$1" =~ ^[A-Za-z0-9]+$ ]] || die "\"$1\" is not a Cloudflare account id (letters and digits, from the dashboard URL)"
  d="$(cfworkers_dir)"; f="$d/cfworkers.json"; mkdir -p "$d"
  ( umask 077; jq -n --arg a "$1" '{accountId:$a}' > "$f.$$" && mv "$f.$$" "$f" ) || die "Could not write $f"
  echo "Cloudflare Workers account set."
}

# cfworkers_get PATH: a GET under the account.
cfworkers_get() { local a; a="$(cfworkers_account)" || return 1; cfworkers_call GET "/accounts/$a$1"; }

# The scripts list has no pagination in the API. {id: the Worker's name, tag: what the builds API takes, …}.
cfworkers_scripts() {
  local out
  out="$(cfworkers_get "/workers/scripts")" || return 1
  printf '%s' "$out" | jq -ce '.result | select(type == "array") | map({id, tag, created_on, modified_on})' 2>/dev/null \
    || { echo "Cloudflare answered without a script list" >&2; return 1; }
}
cfworkers_tag() {  # cfworkers_tag <name>: rc 1 when there is no such Worker
  local l
  l="$(cfworkers_scripts)" || return 2
  printf '%s' "$l" | jq -er --arg n "$1" '.[] | select(.id == $n) | .tag // empty' | grep -E '^[A-Za-z0-9_-]+$'
}

# A build has a status and, once stopped, an outcome. A trigger is a production one when it names exactly one branch
# (the preview trigger of Workers Builds takes "*").
CFW_JQ='
  '"${JQ_T-}"'
  def bphase: if . == null then null
    elif .status == "queued" then "queued"
    elif .status == "initializing" or .status == "running" then "building"
    elif .status == "stopped" then
      (if .build_outcome == "success" then "ready" elif .build_outcome == "fail" or .build_outcome == "terminated" then "failed"
       elif .build_outcome == "cancelled" or .build_outcome == "skipped" then "canceled" else null end)
    else null end;
  def bstate: if .status == "stopped" then (.build_outcome // "stopped") else (.status // "unknown") end;
  def literal: (. // []) | length == 1 and (.[0] | test("[*]") | not);
  def prodbuild: (.trigger.branch_includes // []) | length == 0 or literal;
  def prodbuilds: [(. // [])[] | select(prodbuild)] | sort_by(.created_on // "") | reverse;
  # The build that made a deployment: a successful one whose run holds the moment the deployment was made.
  def madeby($bs): (.created_on | t) as $at
    | if $at == null then null else
        ([$bs[] | select(.build_outcome == "success") | ((.running_on // .created_on) | t) as $from | (.stopped_on | t) as $to
          | select($from != null and $to != null and $from <= $at and $at <= ($to + 60))] | .[0] // null) end;
  # What `watch` and `status` show for a Worker: the newest build when it is newer than the live deployment and has not succeeded.
  def newest($dep; $bs): ($bs[0] // null) as $b
    | if $b != null and ($b | bphase) != "ready" and (($dep == null) or (($b.created_on | t) // 0) > (($dep.created_on | t) // 0))
      then {id:$b.build_uuid, phase:($b | bphase), state:($b | bstate), at:($b.created_on | t), sha:($b.build_trigger_metadata.commit_hash // null)}
      elif $dep != null then {id:$dep.id, phase:"ready", state:"deployed", at:($dep.created_on | t), sha:null}
      else null end;
'

cfworkers_meta() {
  printf '{"id":"cfworkers","label":"Cloudflare Workers","noun":"worker","defaultOn":false,"keyEnv":["CFWORKERS_TOKEN","CLOUDFLARE_API_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":false}}\n' "$CFWORKERS_KEYCHAIN"
}

cfworkers_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && cfworkers_key >/dev/null 2>&1; }

cfworkers_has() {
  local l
  cfworkers_valid "$1" || return 1
  l="$(cfworkers_scripts)" || return 2
  printf '%s' "$l" | jq -er --arg n "$1" '.[] | select(.id == $n) | .id' || return 1
}

# The reads of one Worker, written as one JSON object. Run in the background by cfworkers_json.
cfworkers_read_one() {  # cfworkers_read_one <name> <tag>
  local n="$1" tag="$2" dep='null' err="" b='null' tr='null' sub='null' o
  if o="$(cfworkers_get "/workers/scripts/$n/deployments" 2>&1)" \
    && printf '%s' "$o" | jq -e '.result.deployments | type == "array"' >/dev/null 2>&1; then
    dep="$(printf '%s' "$o" | jq -c '.result.deployments')"
  else err="$o"; fi
  if [ -z "$err" ] && cfworkers_valid "$tag"; then
    # Builds need their own permission (Workers CI Read): without it the row stays and says so.
    o="$(cfworkers_get "/builds/workers/$tag/builds?per_page=20" 2>/dev/null)" && b="$(printf '%s' "$o" | jq -c 'if (.result | type) == "array" then .result else null end')"
    o="$(cfworkers_get "/builds/workers/$tag/triggers" 2>/dev/null)" && tr="$(printf '%s' "$o" | jq -c 'if (.result | type) == "array" then .result else null end')"
  fi
  o="$(cfworkers_get "/workers/scripts/$n/subdomain" 2>/dev/null)" && sub="$(printf '%s' "$o" | jq -c '.result.enabled // false')"
  # Through stdin: a build list can be longer than one argument may be.
  printf '%s\n%s\n%s\n' "$dep" "$b" "$tr" | jq -cs --arg i "$n" --arg e "$err" --argjson sub "${sub:-null}" \
    '{id:$i, dep:.[0], builds:.[1], triggers:.[2], sub:$sub, err:(if $e == "" then null else $e end)}'
}

cfworkers_json() {
  local _CFW_KEY="" _CFW_ACCOUNT=""
  _CFW_KEY="$(cfworkers_key 2>/dev/null)" || _CFW_KEY=""
  _CFW_ACCOUNT="$(cfworkers_account)" || die "Could not list Cloudflare Workers"
  local scripts name tag rows="" tmpd lim=4 n=0 pids=() domains subdomain o
  scripts="$(cfworkers_scripts)" || die "Could not list Cloudflare Workers"
  domains=null; subdomain=""
  if [ "$(printf '%s' "$scripts" | jq 'length')" != 0 ]; then
    o="$(cfworkers_get "/workers/domains" 2>/dev/null)" && domains="$(printf '%s' "$o" | jq -c 'if (.result | type) == "array" then .result else null end')"
    o="$(cfworkers_get "/workers/subdomain" 2>/dev/null)" && subdomain="$(printf '%s' "$o" | jq -r '.result.subdomain // empty')"
    [[ "$subdomain" =~ ^[A-Za-z0-9-]*$ ]] || subdomain=""
  fi
  tmpd="$(mktemp -d)"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS=$'\t' read -r name tag; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    cfworkers_valid "$name" || { jq -nc --arg i "$name" '{id:$i, err:"odd worker name; not asked"}' > "$tmpd/$n"; continue; }
    cfworkers_read_one "$name" "$tag" > "$tmpd/$n" &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$scripts" | jq -r '.[] | select(.id) | [.id, (.tag // "")] | @tsv')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$scripts" | jq --slurpfile rows <(printf '%s' "$rows") --slurpfile dom <(printf '%s' "${domains:-null}") \
    --arg sd "$subdomain" --arg a "$_CFW_ACCOUNT" "$CFW_JQ"'
    ($rows | map({(.id): .}) | add // {}) as $by
    | [.[] | . as $s | ($by[$s.id] // {err:"not read"}) as $x
      | (($x.dep // [])[0] // null) as $live
      | ($x.builds | prodbuilds) as $bs
      | (if $x.err then null else newest($live; $bs) end) as $new
      | (if $live == null then null else ($live | madeby($bs)) end) as $mb
      | [($x.triggers // [])[] | select(.deleted_on == null and (.branch_includes | literal))] as $pt
      | ($mb.build_trigger_metadata // {}) as $m
      | (if ($m.repo_name // "") == "" or ($m.provider_account_name // "") == "" then null
         elif $m.provider_type == "github" then "\($m.provider_account_name)/\($m.repo_name)"
         elif $m.provider_type == "gitlab" then "gitlab.com/\($m.provider_account_name)/\($m.repo_name)"
         else null end) as $repo
      | ([($dom[0] // [])[] | select(.service == $s.id and .enabled != false) | .hostname
          | select(test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$"))] | sort | .[0] // null) as $custom
      | ($custom // (if $x.sub == true and $sd != "" then "\($s.id).\($sd).workers.dev" else null end)) as $host
      | {name:$s.id, id:$s.id,
         auto:(if $x.triggers == null then null else ([$x.triggers[] | select(.deleted_on == null)] | length) > 0 end),
         deployable:(($pt | length) == 1), paused:false,
         repo:$repo, ref:(if $repo then ($m.branch // null) else null end), domain:$host,
         url:(if $host then "https://\($host)" else null end),
         dashboardUrl:"https://dash.cloudflare.com/\($a)/workers/overview",
         lastAt:(if $new then $new.at else ($s.modified_on | t) end), liveAt:($live.created_on | t),
         lastState:($new.state // null),
         lastSha:($m.commit_hash // null), lastMsg:($m.commit_message // null | if . then split("\n")[0] else null end),
         fetchError:($x.err // null),
         fetchWarn:(if $x.err == null and ($x.builds == null or $x.triggers == null) then "Workers Builds could not be read (the token needs Workers CI Read)" else null end),
         phase:($new.phase // null), latestId:($new.id // null), latestSha:($new.sha // null)}]
    | sort_by(.name | ascii_downcase)'
}

cfworkers_off() { die "Cloudflare Workers cannot turn auto-deploy off from here: change the Workers Builds settings in the dashboard"; }

# The newest of the deployments and builds of a Worker as {id, phase, state} or null.
cfworkers_newest() {  # cfworkers_newest <name>
  local o dep b='[]' tag
  o="$(cfworkers_get "/workers/scripts/$1/deployments")" || return 1
  printf '%s' "$o" | jq -e '.result.deployments | type == "array"' >/dev/null 2>&1 || { echo "Cloudflare answered without a deployment list for $1" >&2; return 1; }
  dep="$(printf '%s' "$o" | jq -c '.result.deployments[0] // null')"
  if tag="$(cfworkers_tag "$1" 2>/dev/null)"; then
    o="$(cfworkers_get "/builds/workers/$tag/builds?per_page=20" 2>/dev/null)" && b="$(printf '%s' "$o" | jq -c 'if (.result | type) == "array" then .result else [] end')"
  fi
  printf '%s\n%s\n' "$dep" "$b" | jq -cs "$CFW_JQ"'.[0] as $d | (.[1] | prodbuilds) as $bs | newest($d; $bs)'
}
cfworkers_tsv() { jq -r 'if . == null then "none\t\tnone" else "\(.id)\t\(.phase // "")\t\(.state)" end'; }

# cfworkers_find <name> <id>: a deployment or a build as {id, phase, state}; the reason on stderr and rc 1 otherwise.
cfworkers_find() {
  local o e rc=0
  e="$(mktemp)"
  o="$(cfworkers_get "/workers/scripts/$1/deployments/$2" 2>"$e")" || rc=$?
  if [ "$rc" = 0 ]; then
    rm -f "$e"
    printf '%s' "$o" | jq -ce '.result | select(.id) | {id, phase:"ready", state:"deployed"}' || { echo "Cloudflare answered without a deployment for $2" >&2; return 1; }
    return 0
  fi
  # Not a deployment: the id of a build.
  if ! grep -qE 'HTTP (400|404)' "$e"; then cat "$e" >&2; rm -f "$e"; return 1; fi
  rm -f "$e"
  o="$(cfworkers_get "/builds/builds/$2")" || return 1
  printf '%s' "$o" | jq -ce "$CFW_JQ"'.result | select(.build_uuid) | {id:.build_uuid, phase:bphase, state:bstate}' \
    || { echo "Cloudflare answered without a build for $2" >&2; return 1; }
}

cfworkers_status() {
  local m
  cfworkers_valid "${1:-}" && cfworkers_valid "${2:-}" || die "Usage: status <worker> <deployment or build id>"
  m="$(cfworkers_find "$1" "$2")" || die "Cloudflare Workers: could not read $2"
  printf '%s\n' "$m" | cfworkers_tsv
}
cfworkers_cli_status() {
  cfworkers_valid "${1:-}" && cfworkers_valid "${2:-}" || die "Usage: status <worker> <deployment or build id>"
  cfworkers_find "$1" "$2" || die "Cloudflare Workers: could not read $2"
}
cfworkers_latest() {
  local m
  cfworkers_valid "${1:-}" || die "Cloudflare Workers: \"${1:-}\" is not a worker name"
  m="$(cfworkers_newest "$1")" || die "Cloudflare Workers: could not read the deployments of $1"
  printf '%s\n' "$m" | cfworkers_tsv
}
cfworkers_cli_latest() {
  cfworkers_valid "${1:-}" || die "Cloudflare Workers: \"${1:-}\" is not a worker name"
  cfworkers_newest "$1" || die "Cloudflare Workers: could not read the deployments of $1"
}

# cfworkers_deploy_json <worker> [--sha S]: a Workers Build of the production trigger's branch (or of that commit,
# which Cloudflare builds with the production trigger's commands).
cfworkers_deploy_json() {
  local id="${1:-}" sha="" lock="" acct tag out trig uuid branch body
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --sha) sha="${2:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "Usage: deploy-json <worker> --sha <commit>"; shift ;;
      --preview) die "Cloudflare Workers cannot deploy a preview from here" ;;
      --no-cache) die "Cloudflare Workers cannot build without a cache from here" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <worker> [--sha <commit>]" ;;
    esac; shift
  done
  cfworkers_valid "$id" || die "Cloudflare Workers: \"$id\" is not a worker name"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "cfworkers-$id")" || exit 1; fi
  acct="$(cfworkers_account)" || { rm -f "$lock"; die "Cloudflare Workers: no account"; }
  local _CFW_ACCOUNT="$acct"
  # Read first: a missing worker, trigger or permission ends here, before anything is sent.
  tag="$(cfworkers_tag "$id")" || { rm -f "$lock"; die "Cloudflare Workers: no worker \"$id\", or the list could not be read"; }
  out="$(cfworkers_get "/builds/workers/$tag/triggers")" || { rm -f "$lock"; die "Cloudflare Workers: could not read the Workers Builds triggers of $id"; }
  trig="$(printf '%s' "$out" | jq -c "$CFW_JQ"'[(.result // [])[] | select(.deleted_on == null and (.branch_includes | literal))]')" || trig='[]'
  case "$(printf '%s' "$trig" | jq 'length')" in
    1) ;;
    0) rm -f "$lock"; die "Cloudflare Workers: $id has no Workers Builds trigger for a single branch, so nothing can be started from here (deploy with wrangler, or connect Git in the dashboard)" ;;
    *) rm -f "$lock"; die "Cloudflare Workers: $id has several Workers Builds triggers for single branches; which one is production is not clear" ;;
  esac
  uuid="$(printf '%s' "$trig" | jq -r '.[0].trigger_uuid // empty')"
  branch="$(printf '%s' "$trig" | jq -r '.[0].branch_includes[0]')"
  cfworkers_valid "$uuid" || { rm -f "$lock"; die "Cloudflare Workers: the trigger of $id has no id"; }
  body="$(jq -nc --arg b "$branch" --arg s "$sha" '{branch:$b} + (if $s == "" then {} else {commit_hash:$s} end)')"
  if ! out="$(start_post cfworkers_call POST "/accounts/$acct/builds/triggers/$uuid/builds" "$body" 2>&1)"; then
    start_unlock "$lock"; die "Cloudflare Workers: starting a build of $id failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -e '.result.build_uuid' >/dev/null 2>&1 || die "Cloudflare answered without a build for $id"
  printf '%s' "$out" | jq -c "$CFW_JQ"'.result | {id:.build_uuid, url:(.preview_url // null), state:bstate, phase:(bphase // "queued")}'
}

# cfworkers_cancel <worker> <build id>: stop a build that is queued or running.
cfworkers_cancel() {
  local d="${2:-}" o st acct
  cfworkers_valid "${1:-}" || die "Cloudflare Workers: \"${1:-}\" is not a worker name"
  cfworkers_valid "$d" || die "Cloudflare Workers: \"$d\" is not a build id"
  acct="$(cfworkers_account)" || die "Cloudflare Workers: no account"
  o="$(cfworkers_call GET "/accounts/$acct/builds/builds/$d")" || die "Cloudflare Workers: could not read build $d (only a build can be cancelled, not a deployment)"
  st="$(printf '%s' "$o" | jq -r '.result.status // empty')"
  case "$st" in
    queued|initializing|running) ;;
    *) die "Cloudflare Workers: build $d is ${st:-unknown}; only a queued or running one can be cancelled" ;;
  esac
  cfworkers_call PUT "/accounts/$acct/builds/builds/$d/cancel" '{}' >/dev/null || die "Cloudflare Workers: could not cancel build $d"
  jq -nc --arg i "$d" '{id:$i, state:"cancelled", phase:"canceled", message:"Cloudflare is cancelling \($i)"}'
}

# cfworkers_rollback_target <worker>: the newest earlier deployment that served one other version at 100 %.
cfworkers_rollback_target() {
  local o t
  cfworkers_valid "${1:-}" || die "Cloudflare Workers: \"${1:-}\" is not a worker name"
  o="$(cfworkers_get "/workers/scripts/$1/deployments")" || die "Cloudflare Workers: could not read the deployments of $1"
  t="$(printf '%s' "$o" | jq -c "$CFW_JQ"'(.result.deployments // []) as $d
    | ($d[0].versions // []) as $live
    | (if ($live | length) == 1 then $live[0].version_id else null end) as $lv
    | [$d[1:][] | select((.versions | length) == 1 and .versions[0].percentage == 100 and .versions[0].version_id != $lv)] | .[0]
    | if . == null then empty else {id, sha:null, createdAt:(.created_on | t), wasLive:true, liveId:$d[0].id, versionId:.versions[0].version_id} end')" || t=""
  [ -n "$t" ] || die "Cloudflare Workers: $1 has no earlier deployment of another version to go back to"
  printf '%s\n' "$t"
}

# cfworkers_rollback <worker>: a new deployment of that version at 100 %. Not forced: what Cloudflare refuses
# (a changed secret or binding, for example) stays refused.
cfworkers_rollback() {
  local id="${1:-}" t v acct body out lock=""
  [ $# -le 1 ] || die "Usage: rollback <worker>"
  cfworkers_valid "$id" || die "Cloudflare Workers: \"$id\" is not a worker name"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "cfworkers-$id")" || exit 1; fi
  acct="$(cfworkers_account)" || { rm -f "$lock"; die "Cloudflare Workers: no account"; }
  local _CFW_ACCOUNT="$acct"
  t="$(cfworkers_rollback_target "$id")" || { rm -f "$lock"; exit 1; }
  v="$(printf '%s' "$t" | jq -r '.versionId // empty')"
  cfworkers_valid "$v" || { rm -f "$lock"; die "Cloudflare Workers: the earlier deployment names no version"; }
  body="$(jq -nc --arg v "$v" --arg d "$(printf '%s' "$t" | jq -r .id)" \
    '{strategy:"percentage", versions:[{version_id:$v, percentage:100}], annotations:{"workers/message":"Rollback with deploys to deployment \($d)"}}')"
  if ! out="$(start_post cfworkers_call POST "/accounts/$acct/workers/scripts/$id/deployments" "$body" 2>&1)"; then
    start_unlock "$lock"; die "Cloudflare Workers: rolling back $id failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -ce --arg v "$v" '.result | select(.id) | {id, state:"deployed", phase:"ready", message:"version \($v) serves all traffic again"}' \
    || die "Cloudflare answered without a deployment for the rollback of $id"
}

# cfworkers_logs <worker> [lines] [build id]: the end of a build log (the newest production build by default).
cfworkers_logs() {
  local s="${1:-}" n="${2:-200}" d="${3:-}" o tag cursor="" all="" page=0 q
  cfworkers_valid "$s" || die "Cloudflare Workers: \"$s\" is not a worker name"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  [ -z "$d" ] || cfworkers_valid "$d" || die "Cloudflare Workers: \"$d\" is not a build id"
  if [ -z "$d" ]; then
    tag="$(cfworkers_tag "$s")" || die "Cloudflare Workers: no worker \"$s\", or the list could not be read"
    o="$(cfworkers_get "/builds/workers/$tag/builds?per_page=20")" || die "Cloudflare Workers: could not read the builds of $s"
    d="$(printf '%s' "$o" | jq -r "$CFW_JQ"'(.result | prodbuilds)[0].build_uuid // empty')"
    [ -n "$d" ] || die "Cloudflare Workers: $s has no Workers Builds build (a deployment made with wrangler has no build log)"
    cfworkers_valid "$d" || die "Cloudflare Workers: \"$d\" is not a build id"
  fi
  while :; do
    q=""; [ -z "$cursor" ] || q="?cursor=$(jq -rn --arg c "$cursor" '$c | @uri')"
    o="$(cfworkers_get "/builds/builds/$d/logs$q")" || die "Cloudflare Workers: could not read the log of build $d"
    # A line is [time, text]. No control characters from the log reach the terminal.
    all="$all$(printf '%s' "$o" | jq -r '(.result.lines // [])[] | .[1] | strings | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")')"$'\n'
    [ "$(printf '%s' "$o" | jq '.result.truncated == true')" = true ] || break
    cursor="$(printf '%s' "$o" | jq -r '.result.cursor // empty')"
    [ -n "$cursor" ] || break
    page=$((page + 1))
    [ "$page" -lt 20 ] || { echo "Cloudflare Workers: the log is longer than 20 pages; the end is not shown" >&2; break; }
  done
  printf '%s' "$all" | grep -v '^$' | tail -n "$n" || echo "Cloudflare returned no log lines" >&2
}

# cfworkers_history <worker> [n]: the Workers Builds builds, or the deployments where there are none.
cfworkers_history() {
  local n="${2:-20}" o tag b='[]'
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  cfworkers_valid "${1:-}" || die "Cloudflare Workers: \"${1:-}\" is not a worker name"
  if tag="$(cfworkers_tag "$1" 2>/dev/null)"; then
    o="$(cfworkers_get "/builds/workers/$tag/builds?per_page=$n" 2>/dev/null)" && b="$(printf '%s' "$o" | jq -c '.result // []')"
  fi
  if [ "$(printf '%s' "$b" | jq 'length')" = 0 ]; then
    o="$(cfworkers_get "/workers/scripts/$1/deployments")" || die "Cloudflare Workers: could not read the deployments of $1"
    b="$(printf '%s' "$o" | jq -c '[(.result.deployments // [])[] | {created_on, state:"deployed", how:(.annotations["workers/triggered_by"] // .source)}]')"
  else
    b="$(printf '%s' "$b" | jq -c "$CFW_JQ"'[.[] | {created_on, state:bstate, sha:.build_trigger_metadata.commit_hash, how:.build_trigger_metadata.build_trigger_source,
      took:((.running_on | t) as $x | (.stopped_on | t) as $y | if $x and $y then "\($y - $x)s" else null end)}]')"
  fi
  printf '%s' "$b" | jq -r --argjson n "$n" "$CFW_JQ"'.[0:$n][] | [(.created_on | t | if . then strftime("%Y-%m-%d %H:%M") else null end), .state,
      ((.sha // "") | .[0:7]), ((.how // "") | ascii_downcase | gsub("[^a-z_]"; "")), (.took // "")]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

# cfworkers_url <worker> [--dashboard]: a custom domain, else the workers.dev address, else the dashboard.
cfworkers_url() {
  local acct o h=""
  cfworkers_valid "${1:-}" || die "Cloudflare Workers: \"${1:-}\" is not a worker name"
  acct="$(cfworkers_account)" || die "Cloudflare Workers: no account"
  local _CFW_ACCOUNT="$acct"
  if [ "${2:-}" != --dashboard ]; then
    o="$(cfworkers_get "/workers/domains" 2>/dev/null)" && h="$(printf '%s' "$o" | jq -r --arg s "$1" '[(.result // [])[] | select(.service == $s and .enabled != false) | .hostname | select(test("^[A-Za-z0-9.-]+$"))] | sort | .[0] // empty')"
    if [ -z "$h" ] && o="$(cfworkers_get "/workers/scripts/$1/subdomain" 2>/dev/null)" && [ "$(printf '%s' "$o" | jq '.result.enabled == true')" = true ]; then
      o="$(cfworkers_get "/workers/subdomain" 2>/dev/null)" && h="$(printf '%s' "$o" | jq -r --arg s "$1" '.result.subdomain // empty | select(test("^[A-Za-z0-9-]+$")) | "\($s).\(.).workers.dev"')"
    fi
  fi
  if [ -n "$h" ]; then echo "https://$h"; else echo "https://dash.cloudflare.com/$acct/workers/overview"; fi
}

cfworkers_setup_hint() { echo "create an API token (Workers Scripts and Workers CI) in the Cloudflare dashboard, then: pbpaste | deploys cfworkers set-key   (or set CFWORKERS_TOKEN)"; }

cfworkers_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys cfworkers set-key"
  key_shape_ok "$key" || die "That does not look like a Cloudflare token"
  ( _CFW_KEY="$key"; cfworkers_scripts >/dev/null ) || die "Cloudflare did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$CFWORKERS_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Cloudflare token saved and working."
}

# {"remaining":r,"resetAt":now+t} from the Ratelimit header ("default";r=50;t=30), null without one.
cfworkers_ratelimit() {
  tr -d '\r' < "$1" 2>/dev/null | awk -F': *' -v now="$(date +%s)" '
    tolower($1) == "ratelimit" { if (match($2, /r=[0-9]+/)) r = substr($2, RSTART + 2, RLENGTH - 2)
                                 if (match($2, /t=[0-9]+/)) t = substr($2, RSTART + 2, RLENGTH - 2) }
    END { if (r == "") print "null"; else printf "{\"remaining\":%s,\"resetAt\":%s}\n", r, (t == "" ? "null" : now + t) }'
}

cfworkers_doctor() {
  local src="missing" ok=false err="" n=null e o exp=null rl=null h
  if [ -n "${CFWORKERS_TOKEN:-}${CLOUDFLARE_API_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${CFWORKERS_TOKEN_CMD:-}${CLOUDFLARE_API_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$CFWORKERS_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"; h="$(mktemp)"
    if n="$(HTTP_HEADERS="$h"; : "$HTTP_HEADERS"; cfworkers_scripts 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then
      ok=true; rl="$(cfworkers_ratelimit "$h")"
      # Only a user token answers here, and only one with an end date says one.
      o="$(cfworkers_call GET "/user/tokens/verify" 2>/dev/null)" && exp="$(printf '%s' "$o" | jq "$CFW_JQ"'.result.expires_on | t')"
    else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e" "$h"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --argjson exp "${exp:-null}" --argjson rl "${rl:-null}" \
    '{provider:"cfworkers", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      workers:$n, expiresAt:$exp, rateLimit:$rl}'
}
