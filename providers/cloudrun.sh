#!/bin/bash
# providers/cloudrun.sh — the Google Cloud Run provider for `deploys` (opt-in: deploys providers enable cloudrun).
#
# Cloud Run runs container images. From here the Admin API (run.googleapis.com/v2) can read the services
# and their revisions, redeploy the latest revision and send traffic back to an earlier one:
#   deploy    = a new revision from the service's template, every image pinned to the digest the latest
#               revision runs (so a tag that moved meanwhile brings no new code in). Nothing is built.
#   rollback  = all traffic to the newest ready revision that is older than the live one
# (docs/providers/cloudrun.md)
#
# Contract (docs/PROVIDERS.md): cloudrun_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
# A service id is <service>.<region>. A deploy id is a revision name, or the id of the long-running
# operation a redeploy or rollback returned.
#
# Access token: CLOUDRUN_ACCESS_TOKEN or GOOGLE_OAUTH_ACCESS_TOKEN (OAuth, valid for an hour), or a command
# that prints one: CLOUDRUN_ACCESS_TOKEN_CMD='gcloud auth print-access-token' (deploys asks it each time),
# else the keychain item deploy-center-cloudrun. It goes to curl on stdin (lib/http.sh), never as an argument.
# Project: CLOUDRUN_PROJECT, else "project" in <config>/cloudrun.json.
# Regions: CLOUDRUN_REGIONS (spaces or commas), else "regions" in <config>/cloudrun.json. The API lists one
# region per call.

CLOUDRUN_KEYCHAIN="deploy-center-cloudrun${KC_SUFFIX:-}"
CLOUDRUN_API="${CLOUDRUN_API:-https://run.googleapis.com/v2}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$CLOUDRUN_API" in https://*) ;; *) echo "Cloud Run: CLOUDRUN_API must be an https:// address; it is not used" >&2; CLOUDRUN_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _cr_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_cr_h" ] || . "$_cr_h"; unset _cr_h; }

cloudrun_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

cloudrun_key() {
  local k=""
  # Read once per list (cloudrun_json).
  if [ -n "${_CLOUDRUN_KEY:-}" ]; then printf '%s' "$_CLOUDRUN_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of cloudrun)" || k=""
  elif [ -n "${CLOUDRUN_ACCESS_TOKEN:-}" ]; then k="$CLOUDRUN_ACCESS_TOKEN"
  elif [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ]; then k="$GOOGLE_OAUTH_ACCESS_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$CLOUDRUN_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Cloud Run access token. Set CLOUDRUN_ACCESS_TOKEN_CMD='gcloud auth print-access-token' (or CLOUDRUN_ACCESS_TOKEN), or: gcloud auth print-access-token | deploys cloudrun set-key" >&2; return 1; }
  printf '%s' "$k"
}

cloudrun_project() {
  local p="${CLOUDRUN_PROJECT:-}" f
  if [ -z "$p" ]; then f="$(cloudrun_config_dir)/cloudrun.json"; [ ! -f "$f" ] || p="$(jq -r '.project // empty' "$f" 2>/dev/null)"; fi
  [ -n "$p" ] || { echo "No Cloud Run project. Set CLOUDRUN_PROJECT=<project id> (or put {\"project\":\"<id>\",\"regions\":[\"<region>\"]} in $(cloudrun_config_dir)/cloudrun.json)" >&2; return 1; }
  case "$p" in -*|*[!a-z0-9-]*) echo "Cloud Run: \"$p\" is not a project id" >&2; return 1 ;; esac
  printf '%s' "$p"
}

# A region or a service name: lower case letters, digits and dashes.
cloudrun_word() { case "$1" in ''|-*|*[!a-z0-9-]*) return 1 ;; esac; }

# The regions, one per line.
cloudrun_regions() {
  local r="${CLOUDRUN_REGIONS:-}" f x
  if [ -z "$r" ]; then f="$(cloudrun_config_dir)/cloudrun.json"; [ ! -f "$f" ] || r="$(jq -r '(.regions // []) | join(" ")' "$f" 2>/dev/null)"; fi
  r="$(printf '%s' "$r" | tr ', \t' '\n\n\n' | grep . | awk '!seen[$0]++')"
  [ -n "$r" ] || { echo "No Cloud Run region. Set CLOUDRUN_REGIONS=<region>[,<region>] (or \"regions\" in $(cloudrun_config_dir)/cloudrun.json)" >&2; return 1; }
  while IFS= read -r x; do cloudrun_word "$x" || { echo "Cloud Run: \"$x\" is not a region" >&2; return 1; }; done <<<"$r"
  printf '%s\n' "$r"
}

# A service id is <service>.<region>.
cloudrun_id() { case "$1" in *.*.*) return 1 ;; *.*) cloudrun_word "${1%.*}" && cloudrun_word "${1##*.}" ;; *) return 1 ;; esac; }
# A deploy id (revision name or operation id) goes into an API path.
cloudrun_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }
# cloudrun_path <service id>: projects/<p>/locations/<region>/services/<service>
cloudrun_path() {
  local p
  cloudrun_id "$1" || { echo "Cloud Run: \"$1\" is not a service id (<service>.<region>)" >&2; return 1; }
  p="$(cloudrun_project)" || return 1
  printf 'projects/%s/locations/%s/services/%s' "$p" "${1##*.}" "${1%.*}"
}

# cloudrun_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
cloudrun_call() {
  local k e rc=0 fix="refresh the token: gcloud auth print-access-token | deploys cloudrun set-key (it lasts an hour; CLOUDRUN_ACCESS_TOKEN_CMD avoids that)"
  declare -F http_call >/dev/null || { echo "Cloud Run: lib/http.sh is missing" >&2; return 1; }
  k="$(cloudrun_key)" || return 1
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  e="$(mktemp)"
  ( http_call "Cloud Run" "$1" "$CLOUDRUN_API/$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# A change (PATCH) is sent once: http_call would repeat a PATCH after a timeout, and a second one makes a second revision.
cloudrun_patch() { local DEPLOYS_RETRIES=0; : "$DEPLOYS_RETRIES"; cloudrun_call PATCH "$1" "$2"; }

CLOUDRUN_JQ='
  '"${JQ_T-}"'
  def cond: if . == "CONDITION_SUCCEEDED" then "ready" elif . == "CONDITION_FAILED" then "failed"
    elif . == "CONDITION_PENDING" or . == "CONDITION_RECONCILING" then "building" else null end;
  def short: (. // "") | split("/") | last // "";
  def sphase: if .reconciling == true then "building" else (.terminalCondition.state | cond) end;
  def sstate: if .reconciling == true then "RECONCILING" else (.terminalCondition.state // null) end;
  def rready: ([.conditions[]? | select(.type == "Ready") | .state][0]) // null;
  def rphase: if .reconciling == true then "building" else (rready | cond) end;
  def rstate: rready // (if .reconciling == true then "RECONCILING" else "?" end);
  # A long-running operation.
  def ophase: if .done != true then "building" elif .error then "failed" else "ready" end;
  def opstate: if .done != true then "RUNNING" elif .error then "FAILED" else "SUCCEEDED" end;
  def pinned: (.traffic // []) as $t | ($t | length) > 0
    and ([$t[] | select(.type == "TRAFFIC_TARGET_ALLOCATION_TYPE_LATEST" and (.percent // 0) > 0)] | length) == 0;
'

cloudrun_meta() {
  printf '{"id":"cloudrun","label":"Cloud Run","noun":"service","deployMeans":"restart","defaultOn":false,"keyEnv":["CLOUDRUN_ACCESS_TOKEN","GOOGLE_OAUTH_ACCESS_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":false,"rollback":true,"logs":false,"preview":false}}\n' "$CLOUDRUN_KEYCHAIN"
}

cloudrun_ready() {
  command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 \
    && cloudrun_project >/dev/null 2>&1 && cloudrun_regions >/dev/null 2>&1 && cloudrun_key >/dev/null 2>&1
}

# cloudrun_pages <path without query> <field>: every item of a paged list as one JSON array, 100 per page,
# at most 20 pages.
cloudrun_pages() {
  local out pf tok="" prev="" n=0 rc
  pf="$(mktemp)"
  while :; do
    out="$(cloudrun_call GET "$1?pageSize=100${tok:+&pageToken=$tok}")" || { rm -f "$pf"; return 1; }
    printf '%s' "$out" | jq -e --arg f "$2" 'type == "object" and ((.[$f] // []) | type == "array")' >/dev/null 2>&1 \
      || { rm -f "$pf"; echo "Cloud Run answered without a list of $2" >&2; return 1; }
    printf '%s\n' "$out" >> "$pf"   # pages go to a file, not into one argument
    tok="$(printf '%s' "$out" | jq -r '.nextPageToken // "" | @uri')"
    [ -n "$tok" ] || break
    [ "$tok" != "$prev" ] || { rm -f "$pf"; echo "Cloud Run repeats a page token; not all $2 were read" >&2; return 1; }
    prev="$tok"
    n=$((n + 1)); [ "$n" -lt 20 ] || { echo "Cloud Run: more than 2000 $2; the list stops here" >&2; break; }
  done
  jq -sc --arg f "$2" 'map(.[$f] // []) | add // []' "$pf"; rc=$?
  rm -f "$pf"
  return "$rc"
}

# Every service of every region, as {"services":[... with .region]}.
cloudrun_services() {
  local p regions r out all=""
  p="$(cloudrun_project)" || return 1
  regions="$(cloudrun_regions)" || return 1
  for r in $regions; do
    out="$(cloudrun_pages "projects/$p/locations/$r/services" services)" || return 1
    all="$all$(printf '%s' "$out" | jq -c --arg r "$r" '.[] | . + {region:$r}')"$'\n'
  done
  printf '%s' "$all" | jq -cs '{services: .}'
}

cloudrun_has() {
  local l id p o
  if cloudrun_id "$1"; then
    p="$(cloudrun_path "$1")" || return 2
    o="$(has_call cloudrun_call GET "$p")" || return $?
    printf '%s' "$o" | jq -e '(.name // "") != ""' >/dev/null 2>&1 || return 1
    printf '%s\n' "$1"; return 0
  fi
  cloudrun_word "$1" || return 1
  l="$(cloudrun_services)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" "$CLOUDRUN_JQ"'.services[] | select((.name | short) == $n) | "\($n).\(.region)"')"
  [ -n "$id" ] || return 1
  # One name in two regions: never pick one at random.
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Cloud Run services are named \"$1\"; use <service>.<region>: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}

cloudrun_json() {
  local _CLOUDRUN_KEY=""; _CLOUDRUN_KEY="$(cloudrun_key 2>/dev/null)" || _CLOUDRUN_KEY=""
  local out p
  p="$(cloudrun_project)" || die "Cloud Run: no project"
  out="$(cloudrun_services)" || die "Could not list Cloud Run services"
  printf '%s' "$out" | jq --arg p "$p" "$CLOUDRUN_JQ"'
    (.services | map(.name | short) | group_by(.) | map(select(length > 1) | .[0])) as $twice
    | [.services[] | (.name | short) as $n
      | (.uri // "") as $u
      | {name:(if ($twice | index($n)) then "\($n).\(.region)" else $n end), id:"\($n).\(.region)", auto:null,
         deployable:(((.latestCreatedRevision // "") != "") and (pinned | not)), paused:false, repo:null, ref:null,
         domain:($u | sub("^https?://";"") | sub("/.*$";"") | if . == "" then null else . end),
         url:(if $u == "" then null else $u end),
         dashboardUrl:"https://console.cloud.google.com/run/detail/\(.region)/\($n)?project=\($p)",
         lastAt:(.updateTime | t), lastState:sstate, lastSha:null, lastMsg:null, fetchError:null, phase:sphase,
         latestId:(.latestCreatedRevision | short | if . == "" then null else . end),
         liveId:(.latestReadyRevision | short | if . == "" then null else . end)}]
    | sort_by(.name | ascii_downcase)'
}

cloudrun_off() { die "Cloud Run cannot turn auto-deploy off from here: a continuous deployment is a Cloud Build trigger (or your CI)"; }
cloudrun_cancel() { die "Cloud Run cannot cancel a rollout from here"; }
cloudrun_logs() { die "Cloud Run cannot show logs from here: they are in Cloud Logging (the Logs tab of the service in the console)"; }

# cloudrun_service <service id>: the service object, checked.
cloudrun_service() {
  local p out
  p="$(cloudrun_path "$1")" || return 1
  out="$(cloudrun_call GET "$p")" || return 1
  printf '%s' "$out" | jq -e '(.name // "") != ""' >/dev/null 2>&1 || { echo "Cloud Run answered without a service for $1" >&2; return 1; }
  printf '%s' "$out"
}

# cloudrun_revisions <service id>: its revisions, newest first.
cloudrun_revisions() {
  local p out
  p="$(cloudrun_path "$1")" || return 1
  out="$(cloudrun_pages "$p/revisions" revisions)" || return 1
  printf '%s' "$out" | jq -c 'sort_by(.createTime // "") | reverse'
}

# The answer of a change is a long-running operation: {id, url, state, phase[, message]}.
cloudrun_operation() {  # cloudrun_operation <answer> <url or empty> [message]
  printf '%s' "$1" | jq -ce --arg u "$2" --arg m "${3:-}" "$CLOUDRUN_JQ"'select(type == "object" and ((.name // "") | test("/operations/[A-Za-z0-9_-]+$")))
    | {id:(.name | short), url:(if $u == "" then null else $u end), state:opstate, phase:ophase}
      + (if $m == "" then {} else {message:$m} end)'
}

# cloudrun_deploy_json <service id>: redeploy the latest revision. Only the template is sent (updateMask),
# with the etag that was read, so a change made meanwhile is not overwritten. The body goes through stdin and
# a 0600 file (lib/http.sh): a template holds environment values.
cloudrun_deploy_json() {
  local id="${1:-}" lock="" svc rev rv body path out url
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Cloud Run cannot deploy a preview from here" ;;
      --sha) die "Cloud Run cannot deploy a given commit from here: it redeploys the latest revision and builds nothing" ;;
      --no-cache) die "Cloud Run cannot build: it redeploys the latest revision" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <service>.<region>" ;;
    esac; shift
  done
  path="$(cloudrun_path "$id")" || exit 1
  if declare -F start_lock >/dev/null; then lock="$(start_lock "cloudrun-$id")" || exit 1; fi
  svc="$(cloudrun_service "$id")" || { rm -f "$lock"; die "Cloud Run: could not read the service $id"; }
  printf '%s' "$svc" | jq -e '.reconciling != true' >/dev/null \
    || { rm -f "$lock"; die "Cloud Run: $id is still rolling out; wait for it before a redeploy"; }
  printf '%s' "$svc" | jq -e "$CLOUDRUN_JQ"'pinned | not' >/dev/null \
    || { rm -f "$lock"; die "Cloud Run: the traffic of $id is pinned to named revisions, so a new revision would serve nothing. Send it to the latest first: gcloud run services update-traffic ${id%.*} --region ${id##*.} --to-latest"; }
  rev="$(printf '%s' "$svc" | jq -r "$CLOUDRUN_JQ"'.latestCreatedRevision | short')"
  cloudrun_valid "$rev" || { rm -f "$lock"; die "Cloud Run: $id has no revision to redeploy"; }
  rv="$(cloudrun_call GET "$path/revisions/$rev")" || { rm -f "$lock"; die "Cloud Run: could not read the revision $rev"; }
  # Every image pinned to the digest that revision runs. containerStatuses[].imageDigest is taken as it is
  # when it names the image, else (sha256:...) joined to the image without its tag.
  body="$(printf '%s' "$svc" | jq -c --slurpfile rv <(printf '%s' "$rv") '
      ($rv[0].containerStatuses // []) as $st
    | {name, etag, template: (.template | del(.revision)
        | .containers |= [to_entries[] | .key as $i | .value | (.name // "") as $n
          | (([$st[] | select((.name // "") == $n) | .imageDigest][0]) // $st[$i].imageDigest // "") as $d
          | if ($d | test("@sha256:[0-9a-f]+$")) then .image = $d
            elif ($d | test("^sha256:[0-9a-f]+$")) then .image = ((.image | sub("@.*$"; "") | sub(":[^/:]*$"; "")) + "@" + $d)
            elif ((.image // "") | test("@sha256:")) then .
            else error("no digest") end])}
    | if .etag == null then del(.etag) else . end' 2>/dev/null)" \
    || { rm -f "$lock"; die "Cloud Run: the image digest of $rev could not be read, and a redeploy by tag could bring in another build; nothing was sent"; }
  url="$(printf '%s' "$svc" | jq -r '.uri // ""')"
  echo "Note: Cloud Run redeploys what is already there and builds nothing: your newest commit does not go live." >&2
  if ! out="$(start_post cloudrun_patch "$path?updateMask=template&forceNewRevision=true" "$body" 2>&1)"; then
    start_unlock "$lock"; die "Cloud Run: redeploying $id failed: $out $(start_note "$out")"
  fi
  cloudrun_operation "$out" "$url" || die "Cloud Run answered without an operation for the redeploy of $id"
}

# The revision live now: the one with the largest share of the traffic, else the latest ready one.
cloudrun_live() {  # cloudrun_live <service JSON>
  printf '%s' "$1" | jq -r "$CLOUDRUN_JQ"'(([.trafficStatuses[]? | select((.percent // 0) > 0 and ((.revision // "") != ""))] | sort_by(.percent) | last.revision)
    // .latestReadyRevision) | short'
}

# cloudrun_target <service JSON> <service id>: what a rollback goes back to (reads only).
cloudrun_target() {
  local live revs
  live="$(cloudrun_live "$1")"
  revs="$(cloudrun_revisions "$2")" || return 1
  printf '%s' "$revs" | jq -c --arg l "$live" "$CLOUDRUN_JQ"'
    (([.[] | select((.name | short) == $l) | .createTime][0]) // "") as $lt
    | [.[] | select((.name | short) != $l and (.createTime // "") < $lt and rready == "CONDITION_SUCCEEDED")] | .[0] // empty
    | {id:(.name | short), sha:null, createdAt:(.createTime | t), wasLive:null, liveId:$l}'
}

cloudrun_rollback_target() {
  local svc t
  svc="$(cloudrun_service "${1:-}")" || die "Cloud Run: could not read the service ${1:-}"
  t="$(cloudrun_target "$svc" "$1")" || die "Cloud Run: could not read the revisions of $1"
  [ -n "$t" ] || die "Cloud Run: $1 has no earlier ready revision to go back to"
  printf '%s\n' "$t"
}

# cloudrun_rollback_lookup <id> <deploy>: the named deploy as {sha, createdAt} for `rollback --dry-run`; nothing when a rollback cannot go there.
cloudrun_rollback_lookup() {
  local revs
  revs="$(cloudrun_revisions "$1")" || die "Cloud Run: could not read the revisions of $1"
  printf '%s' "$revs" | jq -c --arg r "$2" "$CLOUDRUN_JQ"'[.[] | select((.name | short) == $r and rready == "CONDITION_SUCCEEDED")][0] // empty
    | {sha:null, createdAt:(.createTime | t)}'
}

# All traffic to the earlier revision, or to the one named (tags stay, with no share). Only .traffic is sent.
cloudrun_rollback() {  # cloudrun_rollback <service id> [revision]
  local id="${1:-}" want="${2:-}" lock="" svc t rev revs body path out
  path="$(cloudrun_path "$id")" || exit 1
  if declare -F start_lock >/dev/null; then lock="$(start_lock "cloudrun-$id")" || exit 1; fi
  svc="$(cloudrun_service "$id")" || { rm -f "$lock"; die "Cloud Run: could not read the service $id"; }
  if [ -n "$want" ]; then
    revs="$(cloudrun_revisions "$id")" || { rm -f "$lock"; die "Cloud Run: could not read the revisions of $id"; }
    printf '%s' "$revs" | jq -e --arg r "$want" "$CLOUDRUN_JQ"'any(.[]; (.name | short) == $r and rready == "CONDITION_SUCCEEDED")' >/dev/null \
      || { rm -f "$lock"; die "Cloud Run: $id has no ready revision \"$want\" (see: deploys history $id). Nothing was changed."; }
    rev="$want"
  else
    t="$(cloudrun_target "$svc" "$id")" || { rm -f "$lock"; die "Cloud Run: could not read the revisions of $id"; }
    [ -n "$t" ] || { rm -f "$lock"; die "Cloud Run: $id has no earlier ready revision to go back to"; }
    rev="$(printf '%s' "$t" | jq -r .id)"
  fi
  cloudrun_valid "$rev" || { rm -f "$lock"; die "Cloud Run sent a revision name that cannot be used"; }
  body="$(printf '%s' "$svc" | jq -c --arg r "$rev" '{name, etag,
      traffic: ([{type:"TRAFFIC_TARGET_ALLOCATION_TYPE_REVISION", revision:$r, percent:100}]
        + [.traffic[]? | select((.tag // "") != "") | .percent = 0])}
    | if .etag == null then del(.etag) else . end')"
  if ! out="$(start_post cloudrun_patch "$path?updateMask=traffic" "$body" 2>&1)"; then
    start_unlock "$lock"; die "Cloud Run: rolling $id back failed: $out $(start_note "$out")"
  fi
  cloudrun_operation "$out" "" "Cloud Run: all traffic goes to $rev; it stays pinned until you send it to the latest revision again" \
    || die "Cloud Run answered without an operation for the rollback of $id"
}

# One TSV line <deploy id> <phase> <state>: a revision (<service>-...) or an operation.
cloudrun_status() {
  local id="${1:-}" d="${2:-}" path out
  cloudrun_id "$id" && cloudrun_valid "$d" || die "Usage: status <service>.<region> <revision or operation id>"
  path="$(cloudrun_path "$id")" || exit 1
  case "$d" in
    "${id%.*}"-*)
      out="$(cloudrun_call GET "$path/revisions/$d")" || die "Cloud Run: could not read the revision $d"
      printf '%s' "$out" | jq -e '(.name // "") != ""' >/dev/null 2>&1 || die "Cloud Run answered without a revision for $d"
      printf '%s' "$out" | jq -r --arg d "$d" "$CLOUDRUN_JQ"'"\($d)\t\(rphase // "")\t\(rstate)"' ;;
    *)
      out="$(cloudrun_call GET "${path%/services/*}/operations/$d")" || die "Cloud Run: could not read the operation $d"
      printf '%s' "$out" | jq -e '(.name // "") != ""' >/dev/null 2>&1 || die "Cloud Run answered without an operation for $d"
      printf '%s' "$out" | jq -r --arg d "$d" "$CLOUDRUN_JQ"'"\($d)\t\(ophase)\t\(opstate)"' ;;
  esac
}
cloudrun_cli_status() {
  local path
  cloudrun_id "${1:-}" && cloudrun_valid "${2:-}" || die "Usage: status <service>.<region> <revision or operation id>"
  path="$(cloudrun_path "$1")" || exit 1
  case "$2" in "${1%.*}"-*) path="$path/revisions/$2" ;; *) path="${path%/services/*}/operations/$2" ;; esac
  cloudrun_call GET "$path" || die "Cloud Run: could not read $2"
}

cloudrun_latest() {
  local svc
  svc="$(cloudrun_service "${1:-}")" || die "Cloud Run: could not read the service ${1:-}"
  printf '%s' "$svc" | jq -r "$CLOUDRUN_JQ"'(.latestCreatedRevision | short) as $r
    | if $r == "" then "none\t\tnone" else "\($r)\t\(sphase // "")\t\(sstate // "?")" end'
}
cloudrun_cli_latest() { cloudrun_service "${1:-}" || die "Cloud Run: could not read the service ${1:-}"; }

# cloudrun_history <service id> [n]: the last n revisions as a table for `deploys history`.
cloudrun_history() {
  local n="${2:-20}" revs
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  revs="$(cloudrun_revisions "${1:-}")" || die "Cloud Run: could not read the revisions of ${1:-}"
  printf '%s' "$revs" | jq -r --argjson n "$n" "$CLOUDRUN_JQ"'.[0:$n][] | [(.createTime | t | if . then strftime("%Y-%m-%d %H:%M") else null end),
      rstate, (.name | short)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tVERSION\n'; cat) | table
}

cloudrun_url() {
  local p u
  cloudrun_id "${1:-}" || die "Cloud Run: \"${1:-}\" is not a service id (<service>.<region>)"
  if [ "${2:-}" != --dashboard ]; then
    u="$(cloudrun_service "$1")" || die "Cloud Run: could not read the service $1"
    u="$(printf '%s' "$u" | jq -r '.uri // empty')"
    [ -z "$u" ] || { echo "$u"; return 0; }
  fi
  p="$(cloudrun_project)" || exit 1
  echo "https://console.cloud.google.com/run/detail/${1##*.}/${1%.*}?project=$p"
}

cloudrun_setup_hint() { echo "export CLOUDRUN_PROJECT=<project id> CLOUDRUN_REGIONS=<region> and CLOUDRUN_ACCESS_TOKEN_CMD='gcloud auth print-access-token'"; }

cloudrun_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: gcloud auth print-access-token | deploys cloudrun set-key"
  key_shape_ok "$key" || die "That does not look like an access token"
  cloudrun_project >/dev/null && cloudrun_regions >/dev/null || die "Set the project and the region first: export CLOUDRUN_PROJECT=<project id> CLOUDRUN_REGIONS=<region>"
  ( CLOUDRUN_ACCESS_TOKEN="$key"; key_of() { printf '%s' "$CLOUDRUN_ACCESS_TOKEN"; }; cloudrun_services >/dev/null ) || die "Cloud Run did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$CLOUDRUN_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Cloud Run access token saved and working (it lasts about an hour; CLOUDRUN_ACCESS_TOKEN_CMD asks for a fresh one each time)."
}

cloudrun_doctor() {
  local src="missing" ok=false err="" n=null e p=""
  p="$(cloudrun_project 2>/dev/null)" || p=""
  if [ -n "${CLOUDRUN_ACCESS_TOKEN:-}" ] || [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ]; then src="env"
  elif [ -n "${CLOUDRUN_ACCESS_TOKEN_CMD:-}" ] || [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$CLOUDRUN_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ] && [ -n "$p" ]; then
    e="$(mktemp)"
    if n="$(cloudrun_services 2>"$e" | jq '.services | length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --arg p "$p" \
    '{provider:"cloudrun", key:$src, keyOk:$ok, project:(if $p == "" then null else $p end),
      error:(if $err == "" then null else $err end), services:$n, expiresAt:null, rateLimit:null}'
}
