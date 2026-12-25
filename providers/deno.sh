#!/bin/bash
# providers/deno.sh — the Deno Deploy provider for `deploys` (opt-in: deploys providers enable deno).
#
# Deno Deploy builds from the GitHub integration (or `deployctl` in CI). From here the Deploy API
# (api.deno.com/v1) can read the projects of one organization and their deployments, and start a
# redeploy of the newest successful deployment. So "deploy" here means "redeploy the newest successful deployment as
# production", never "build another commit" (docs/providers/deno.md).
#
# Discontinued: Deno announced the end of Deploy Classic and its v1 API (api.deno.com/v1) for 20 July 2026, and of
# Deno Deploy as a whole for April 2027. This provider speaks only v1; it says so when it is turned on (deno_notice).
# Contract (docs/PROVIDERS.md): deno_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: DENO_DEPLOY_TOKEN (an organization access token), else the keychain item deploy-center-deno.
# The token goes to curl on stdin (lib/http.sh), never as an argument. Organization id:
# DENO_DEPLOY_ORG, else "org" in <config>/deno.json.

DENO_KEYCHAIN="deploy-center-deno${KC_SUFFIX:-}"
DENO_API="${DENO_API:-https://api.deno.com/v1}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$DENO_API" in https://*) ;; *) echo "Deno Deploy: DENO_API must be an https:// address; it is not used" >&2; DENO_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _deno_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_deno_h" ] || . "$_deno_h"; unset _deno_h; }

deno_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

deno_key() {
  local k=""
  # Read once per list (deno_json): its parallel reads must not each ask the keychain.
  if [ -n "${_DENO_KEY:-}" ]; then printf '%s' "$_DENO_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of deno)" || k=""
  elif [ -n "${DENO_DEPLOY_TOKEN:-}" ]; then k="$DENO_DEPLOY_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$DENO_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Deno Deploy token. Create an organization access token in the Deno Deploy dashboard, then: pbpaste | deploys deno set-key (or set DENO_DEPLOY_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# The organization id whose projects are listed (a UUID).
deno_org() {
  local o="${DENO_DEPLOY_ORG:-}" f
  if [ -z "$o" ]; then f="$(deno_config_dir)/deno.json"; [ ! -f "$f" ] || o="$(jq -r '.org // empty' "$f" 2>/dev/null)"; fi
  [ -n "$o" ] || { echo "Deno Deploy: no organization. Set DENO_DEPLOY_ORG (the organization id from the dashboard URL) or {\"org\":\"<id>\"} in $(deno_config_dir)/deno.json" >&2; return 1; }
  case "$o" in *[!A-Za-z0-9-]*) echo "Deno Deploy: \"$o\" is not an organization id" >&2; return 1 ;; esac
  printf '%s' "$o"
}

# deno_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
deno_call() {
  local k e rc=0 fix="pbpaste | deploys deno set-key"
  declare -F http_call >/dev/null || { echo "Deno Deploy: lib/http.sh is missing" >&2; return 1; }
  k="$(deno_key)" || return 1
  [ -z "${DENO_DEPLOY_TOKEN:-}" ] || fix="check DENO_DEPLOY_TOKEN in the environment"
  # shellcheck disable=SC2034  # read by http_call
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  e="$(mktemp)"
  ( http_call "Deno Deploy" "$1" "$DENO_API$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# Project names are lowercase letters, digits and dashes; a deployment id is letters and digits.
deno_valid() { case "$1" in ''|-*|*[!a-z0-9-]*) return 1 ;; esac; }
deno_valid_id() { case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# shellcheck disable=SC2016  # the $ are jq variables
DENO_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif . == "failed" then "failed"
    elif . == "success" then "ready"
    elif . == "queued" then "queued"
    elif . == "pending" or . == "building" or . == "deploying" then "building"
    else null end;
  # The deployments of the production branch, never a preview branch'"'"'s. Deno'"'"'s API does not name that
  # branch: $set ("branches" in deno.json), else main, else master. One without a branch (deployctl) counts.
  def prodbranch($set): if ($set // "") != "" then $set else
    [.[].relatedCommit.branch // empty] as $b | if ($b | index("main")) then "main" elif ($b | index("master")) then "master" else "main" end end;
  def prod($set): prodbranch($set) as $br | map(select((.relatedCommit.branch // null) == null or .relatedCommit.branch == $br));
'

# A broken deno.json must not quietly mean "branch main" for a deploy or rollback.
deno_config_ok() {
  local f; f="$(deno_config_dir)/deno.json"
  [ ! -f "$f" ] || jq -e . "$f" >/dev/null 2>&1 || die "$f is not valid JSON: fix it first"
}
# The "branches" object of deno.json ({"<project>":"<branch>"}), {} without one.
deno_branches() {
  local f out=""; f="$(deno_config_dir)/deno.json"
  [ ! -f "$f" ] || out="$(jq -c '(.branches // {}) | objects' "$f" 2>/dev/null)" || out=""
  [ -n "$out" ] || out='{}'
  printf '%s' "$out"
}

deno_meta() {
  printf '{"id":"deno","label":"Deno Deploy","noun":"project","defaultOn":false,"keyEnv":["DENO_DEPLOY_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":false,"rollback":true,"logs":true,"preview":false}}\n' "$DENO_KEYCHAIN"
}

deno_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && deno_key >/dev/null 2>&1 && deno_org >/dev/null 2>&1; }

# deno_projects: every project as one array, 100 per page (limit/page). A page that
# repeats the first project of the one before (an API that ignores page) ends the read.
deno_projects() {
  local org out pages="" page=1 n first prev=""
  org="$(deno_org)" || return 1
  while :; do
    out="$(deno_call GET "/organizations/$org/projects?limit=100$([ "$page" = 1 ] || printf '&page=%s' "$page")")" || return 1
    printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Deno Deploy answered without a project list" >&2; return 1; }
    n="$(printf '%s' "$out" | jq 'length')"
    first="$(printf '%s' "$out" | jq -r '.[0].name // ""')"
    [ -z "$prev" ] || [ "$first" != "$prev" ] || break
    pages="$pages$(printf '%s' "$out" | jq -c '.')"$'\n'  # joined through stdin below: --argjson is capped near 128 KiB
    [ "$n" -ge 100 ] || break
    prev="$first"; page=$((page + 1))
  done
  printf '%s' "$pages" | jq -cs 'add // []'
}

deno_deployments() {  # deno_deployments <project id> [n]: newest first (20 unless n is given)
  local out
  out="$(deno_call GET "/projects/$1/deployments?limit=${2:-20}&order=desc")" || return 1
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Deno Deploy answered without a deployment list for $1" >&2; return 1; }
  printf '%s' "$out" | jq -c 'sort_by(.createdAt // "") | reverse'
}

# deno_deployments_prod <project>: the newest 20, or the newest 100 when those 20 hold fewer than two successful
# deployments of the production branch (previews crowd it out), so a busy preview branch does not hide production.
deno_deployments_prod() {
  local ds
  ds="$(deno_deployments "$1")" || return 1
  if [ "$(printf '%s' "$ds" | jq --argjson br "$(deno_branches)" --arg p "$1" "$DENO_JQ"'length >= 20 and ([prod($br[$p])[] | select(.status == "success")] | length) < 2' 2>/dev/null)" = true ]; then
    ds="$(deno_deployments "$1" 100)" || return 1
  fi
  printf '%s' "$ds"
}

# deno_history <project> [n]: the last n deployments as a table for `deploys history`. The commit
# message is not printed.
deno_history() {
  local n="${2:-20}" dep
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  deno_valid "$1" || die "Deno Deploy: \"$1\" is not a project id"
  dep="$(deno_deployments "$1" "$n")" || die "Deno Deploy: could not read the deployments of $1"
  printf '%s' "$dep" | jq -r "$DENO_JQ"'.[] | [(.createdAt | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"),
      ((.relatedCommit.hash // "") | tostring | .[0:7]), ((.relatedCommit.branch // "") | tostring | gsub("[^A-Za-z0-9._/+-]"; ""))]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tBRANCH\n'; cat) | table
}

deno_has() {
  deno_valid "$1" || return 1
  local l id
  l="$(deno_projects)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select(.name == $n) | .name' | head -n 1)"
  [ -n "$id" ] || return 1
  printf '%s\n' "$id"
}

deno_json() {
  local _DENO_KEY=""; _DENO_KEY="$(deno_key 2>/dev/null)" || _DENO_KEY=""
  local ps name ds rows="" row tmpd lim n=0 pids=()
  ps="$(deno_projects)" || die "Could not list Deno Deploy projects"
  # One call (or two) per item, four items at a time (DEPLOYS_PARALLEL): a file each, read once at the end.
  tmpd="$(mktemp -d)"; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    (
      if ds="$(deno_deployments_prod "$name" 2>&1)"; then row="$(printf '%s' "$ds" | jq -c --arg n "$name" '{name:$n, ds:.}')"
      else row="$(jq -nc --arg n "$name" --arg e "$ds" '{name:$n, ds:[], err:$e}')"; fi
      printf '%s\n' "$row" > "$tmpd/$n"
    ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(printf '%s' "$ps" | jq -r '.[].name')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$rows" | jq -s --argjson br "$(deno_branches)" "$DENO_JQ"'
    map(. as $p | ($p.ds | prod($br[$p.name])) as $live | ($live | first // null) as $new
      | {name:$p.name, id:$p.name, auto:null, deployable:($live | length > 0), paused:false,
         repo:null, ref:null, domain:($p.name + ".deno.dev"), url:("https://" + $p.name + ".deno.dev"),
         dashboardUrl:("https://dash.deno.com/projects/" + $p.name),
         lastAt:($new.createdAt | t), lastState:($new.status // null),
         # what is live: the newest successful deployment, not a failed or running one
         lastSha:(first($live[] | select(.status == "success")).relatedCommit.hash // null),
         lastMsg:(first($live[] | select(.status == "success")).relatedCommit.message // null),
         fetchError:(.err // null),
         phase:(if .err then null else ($new.status | phase) end),
         latestId:($new.id // null)})
    | sort_by(.name | ascii_downcase)'
}

# Deno Deploy builds from its GitHub integration or deployctl; this tool does not switch that.
deno_off() { die "Deno Deploy cannot turn auto-deploy off from here: change the Git integration in the dashboard"; }
deno_cancel() { die "Deno Deploy cannot cancel a deployment from here"; }

# deno_rollback_target <project>: the deployment a rollback goes back to (reads only): the newest successful one of the
# production branch before the one that is live. {id, sha, createdAt, wasLive, liveId}.
deno_rollback_target() {
  local p="${1:-}" ds t
  deno_valid "$p" || die "Deno Deploy: \"$p\" is not a project name"
  ds="$(deno_deployments_prod "$p")" || die "Deno Deploy: could not read the deployments of $p"
  t="$(printf '%s' "$ds" | jq -c --argjson br "$(deno_branches)" --arg p "$p" "$DENO_JQ"'
      [prod($br[$p])[] | select(.status == "success")] as $ok
      # behind the oldest deployment of the live commit: after a rollback the newer, faulty one is not a way back
      | ($ok[0].relatedCommit.hash // null) as $h
      | (if $h == null then 0 else ([range($ok | length) | select($ok[.].relatedCommit.hash == $h)] | last // 0) end) as $i
      | if ($ok | length) < $i + 2 then empty else $ok[$i + 1] as $x
        | {id:$x.id, sha:($x.relatedCommit.hash // null), createdAt:($x.createdAt | t), wasLive:true, liveId:$ok[0].id} end')"
  [ -n "$t" ] || die "Deno Deploy: $p has no earlier successful deployment to go back to"
  printf '%s\n' "$t"
}

# deno_rollback <project> [deployment id]: promote the earlier deployment to production (the same redeploy a start uses,
# with an old deployment). Without an id, the one deno_rollback_target names.
deno_rollback() {
  local p="${1:-}" id="${2:-}" out lock=""
  deno_config_ok
  deno_valid "$p" || die "Deno Deploy: \"$p\" is not a project name"
  if [ -z "$id" ]; then id="$(deno_rollback_target "$p" | jq -r .id)" || exit 1
  else
    deno_valid_id "$id" || die "Deno Deploy: odd deployment id \"$id\""
    out="$(deno_call GET "/deployments/$id")" || die "Deno Deploy: could not read deployment $id"
    [ "$(printf '%s' "$out" | jq -r '.status // empty')" = success ] || die "Deno Deploy: deployment $id did not succeed; it cannot go live"
    # The id must belong to this project: the project's own deployments name its id.
    local pid; pid="$(deno_deployments "$p" | jq -r '.[0].projectId // empty')" || pid=""
    [ -n "$pid" ] || die "Deno Deploy: could not tell which project $p is, so deployment $id was not checked; nothing was started"
    [ "$(printf '%s' "$out" | jq -r '.projectId // empty')" = "$pid" ] || die "Deno Deploy: deployment $id does not belong to $p"
    # And it must be one of the production branch's deployments, never a preview branch's.
    local pds; pds="$(deno_deployments_prod "$p")" || die "Deno Deploy: could not read the deployments of $p"
    [ "$(printf '%s' "$pds" | jq --argjson br "$(deno_branches)" --arg p "$p" --arg id "$id" "$DENO_JQ"'prod($br[$p]) | any(.id == $id)' 2>/dev/null)" = true ] \
      || die "Deno Deploy: deployment $id is not a deployment of the production branch of $p (or is too old to check); nothing was started"
  fi
  deno_valid_id "$id" || die "Deno Deploy: odd deployment id \"$id\""
  if declare -F start_lock >/dev/null; then lock="$(start_lock "deno-$p")" || exit 1; fi
  out="$(start_post deno_call POST "/deployments/$id/redeploy" '{"production":true}' 2>&1)" || { start_unlock "$lock"; die "Deno Deploy: could not roll $p back: $out"; }
  printf '%s' "$out" | jq -e 'type == "object" and has("id")' >/dev/null 2>&1 || die "Deno Deploy answered without a deployment for the rollback of $p"
  printf '%s' "$out" | jq -c --arg b "$id" "$DENO_JQ"'{id:.id, state:(.status // "pending"), phase:((.status // "pending") | phase), message:"Deno Deploy: \($b) is going back to production"}'
}

# deno_logs <project> [lines] [deployment id]: the end of a build log (the newest production deployment by default).
# The API streams one JSON object per line ({time, level, message}); other lines are shown as they are.
deno_logs() {
  local p="${1:-}" n="${2:-200}" d="${3:-}" out ds
  deno_valid "$p" || die "Deno Deploy: \"$p\" is not a project name"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  if [ -z "$d" ]; then
    ds="$(deno_deployments_prod "$p")" || die "Deno Deploy: could not read the deployments of $p"
    d="$(printf '%s' "$ds" | jq -r --argjson br "$(deno_branches)" --arg p "$p" "$DENO_JQ"'prod($br[$p])[0].id // empty')"
    [ -n "$d" ] || die "Deno Deploy: $p has no deployments yet"
  fi
  deno_valid_id "$d" || die "Deno Deploy: odd deployment id \"$d\""
  out="$(deno_call GET "/deployments/$d/build_logs")" || die "Deno Deploy: could not read the build log of $d"
  printf '%s\n' "$out" | jq -Rr 'fromjson? // {message: .} | if type == "object" then (.message // .msg // "") else tostring end
    | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")' | tail -n "$n"
}

# deno_deploy_json <project>: redeploy the newest successful deployment of the production branch as production. A newer
# one that failed or is not finished is said on stderr, never started.
deno_deploy_json() {
  local p="${1:-}" ds newest lock="" out
  deno_config_ok
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Deno Deploy cannot deploy a preview from here" ;;
      --sha) die "Deno Deploy cannot deploy a given commit from here: it redeploys the newest successful deployment" ;;
      --no-cache) die "Deno Deploy cannot build without a cache from here" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <project>" ;;
    esac; shift
  done
  deno_valid "$p" || die "Deno Deploy: \"$p\" is not a project name"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "deno-$p")" || exit 1; fi
  ds="$(deno_deployments_prod "$p")" || { rm -f "$lock"; die "Deno Deploy: could not read the deployments of $p"; }
  # Only a deployment of the production branch goes to production, never a preview branch's.
  local f br newer; f="$(deno_config_dir)/deno.json"
  br="$(printf '%s' "$ds" | jq -r --argjson br "$(deno_branches)" --arg p "$p" "$DENO_JQ"'prodbranch($br[$p])')"
  newest="$(printf '%s' "$ds" | jq -r --arg b "$br" "$DENO_JQ"'first(prod($b)[] | select(.status == "success")).id // empty')"
  # The newest one when it is not the one taken: "<id> <status>".
  newer="$(printf '%s' "$ds" | jq -r --arg b "$br" "$DENO_JQ"'prod($b)[0] | select(. != null and .status != "success") | "\(.id) \(.status // "unknown")"')"
  if [ -z "$newest" ] && [ -n "$newer" ]; then
    rm -f "$lock"; die "Deno Deploy: $p has no successful deployment of its production branch $br to redeploy (the newest, ${newer%% *}, is ${newer#* })"
  fi
  if [ -z "$newest" ]; then
    rm -f "$lock"
    [ "$(printf '%s' "$ds" | jq 'length')" != 0 ] || die "Deno Deploy: $p has no deployment to redeploy"
    die "Deno Deploy: $p has no deployment of its production branch $br, only of other branches. If production is another branch: {\"branches\":{\"$p\":\"<branch>\"}} in $f"
  fi
  deno_valid_id "$newest" || { rm -f "$lock"; die "Deno Deploy: odd deployment id \"$newest\""; }
  if [ -n "$newer" ]; then
    case "${newer#* }" in failed) newer="${newer%% *} failed" ;; *) newer="${newer%% *} is not finished (${newer#* })" ;; esac
    echo "Deno Deploy: the newer deployment $newer; redeploying the newest successful one, $newest" >&2
  fi
  if ! out="$(start_post deno_call POST "/deployments/$newest/redeploy" '{"production":true}' 2>&1)"; then
    start_unlock "$lock"; die "Deno Deploy: redeploying $p failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -e 'type == "object" and has("id")' >/dev/null 2>&1 || { die "Deno Deploy answered without a deployment for the redeploy of $p"; }
  printf '%s' "$out" | jq -c --arg u "https://$p.deno.dev" "$DENO_JQ"'{id:.id, url:$u, state:(.status // "pending"), phase:((.status // "pending") | phase)}'
}

# One TSV line from a deployment: <id> <phase> <state>.
deno_tsv() { jq -r "$DENO_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase)\t\(.status)" end'; }

deno_status() {
  local p="$1" d="${2:-}" m
  deno_valid "$p" && [ -n "$d" ] || die "Usage: status <project> <deployment id>"
  deno_valid_id "$d" || die "Deno Deploy: odd deployment id \"$d\""
  m="$(deno_call GET "/deployments/$d")" || die "Deno Deploy: could not read deployment $d"
  printf '%s' "$m" | jq -e 'type == "object" and has("id") and has("status")' >/dev/null 2>&1 || die "Deno Deploy answered without a deployment for $d"
  printf '%s\n' "$m" | deno_tsv
}
deno_cli_status() {
  deno_valid "${1:-}" && deno_valid_id "${2:-}" || die "Usage: status <project> <deployment id>"
  deno_call GET "/deployments/$2" || die "Deno Deploy: could not read deployment $2"
}

deno_latest() {
  local ds
  deno_valid "$1" || die "Deno Deploy: \"$1\" is not a project name"
  ds="$(deno_deployments_prod "$1")" || die "Deno Deploy: could not read the deployments of $1"
  printf '%s' "$ds" | jq -c --argjson br "$(deno_branches)" --arg p "$1" "$DENO_JQ"'prod($br[$p])[0] // null' | deno_tsv
}
deno_cli_latest() {
  deno_valid "${1:-}" || die "Deno Deploy: \"${1:-}\" is not a project name"
  local ds
  ds="$(deno_deployments_prod "$1")" || die "Deno Deploy: could not read the deployments of $1"
  # Like the list: the production branch only, never a preview branch's (deploys deno history shows all).
  printf '%s' "$ds" | jq -c --argjson br "$(deno_branches)" --arg p "$1" "$DENO_JQ"'prod($br[$p])'
}

deno_url() {
  deno_valid "$1" || die "Deno Deploy: \"$1\" is not a project name"
  if [ "${2:-}" = --dashboard ]; then echo "https://dash.deno.com/projects/$1"; else echo "https://$1.deno.dev"; fi
}

deno_notice() { echo "Note: Deno announced that the API this provider uses (Deploy Classic, v1) shuts down on 20 July 2026, and that Deno Deploy ends in April 2027. Expect Deno calls to fail."; }

deno_setup_hint() { echo "create an organization access token in the Deno Deploy dashboard, then: pbpaste | deploys deno set-key   (or set DENO_DEPLOY_TOKEN; DENO_DEPLOY_ORG names the organization id)"; }

deno_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys deno set-key"
  key_shape_ok "$key" || die "That does not look like a Deno Deploy token"
  ( DENO_DEPLOY_TOKEN="$key"; key_of() { printf '%s' "$DENO_DEPLOY_TOKEN"; }; deno_projects >/dev/null ) || die "Deno Deploy did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$DENO_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Deno Deploy token saved and working."
}

deno_doctor() {
  local src="missing" ok=false err="" n=null e org=""
  org="$(deno_org 2>/dev/null)" || org=""
  if [ -n "${DENO_DEPLOY_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${DENO_DEPLOY_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$DENO_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ] && [ -n "$org" ]; then
    e="$(mktemp)"
    if n="$(deno_projects 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --arg org "$org" \
    '{provider:"deno", key:$src, keyOk:$ok, org:(if $org == "" then null else $org end),
      error:(if $err == "" then null else $err end), projects:$n, expiresAt:null, rateLimit:null}'
}
