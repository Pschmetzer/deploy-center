#!/bin/bash
# providers/cloudbuild.sh — the Google Cloud Build provider for `deploys` (opt-in: deploys providers enable cloudbuild).
#
# One row per build trigger: a trigger that runs on push is the "auto-deploy" of Cloud Run and of
# everything else Cloud Build deploys. `off` disables the trigger (it then never runs by itself),
# `deploy` runs it for a branch or a commit (triggers.run).
#
# Contract (docs/PROVIDERS.md). Phases: queued | building | ready | failed | canceled. A deploy id is a build id.
# Written from the cloudbuild v1 discovery document (December 2026).
#
# Access token: CLOUDBUILD_ACCESS_TOKEN or GOOGLE_OAUTH_ACCESS_TOKEN (valid for an hour), or a command
# that prints one: CLOUDBUILD_ACCESS_TOKEN_CMD='gcloud auth print-access-token', else the keychain item
# deploy-center-cloudbuild. It goes to curl on stdin (lib/http.sh).
# Project: CLOUDBUILD_PROJECT, else "project" in <config>/cloudbuild.json. Region of the triggers:
# CLOUDBUILD_LOCATION, else "location" there, else global.
#
# State (deploys config folder, mode 0600): cloudbuild-off.json {triggerId: {offAt}}.

CLOUDBUILD_KEYCHAIN="deploy-center-cloudbuild"
CLOUDBUILD_API="${CLOUDBUILD_API:-https://cloudbuild.googleapis.com/v1}"
CLOUDBUILD_STORAGE_API="${CLOUDBUILD_STORAGE_API:-https://storage.googleapis.com/storage/v1}"
# The token goes to https only (an override is for test servers behind https).
case "$CLOUDBUILD_API" in https://*) ;; *) echo "Cloud Build: CLOUDBUILD_API must be an https:// address; it is not used" >&2; CLOUDBUILD_API="https://refused.invalid" ;; esac
case "$CLOUDBUILD_STORAGE_API" in https://*) ;; *) echo "Cloud Build: CLOUDBUILD_STORAGE_API must be an https:// address; it is not used" >&2; CLOUDBUILD_STORAGE_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _cb_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_cb_h" ] || . "$_cb_h"; unset _cb_h; }

cloudbuild_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }
cloudbuild_setting() { local f; f="$(cloudbuild_config_dir)/cloudbuild.json"; [ ! -f "$f" ] || jq -r --arg k "$1" '.[$k] // empty' "$f" 2>/dev/null; }

cloudbuild_project() {
  local p="${CLOUDBUILD_PROJECT:-}"
  [ -n "$p" ] || p="$(cloudbuild_setting project)"
  [ -n "$p" ] || { echo "No Google Cloud project. Set CLOUDBUILD_PROJECT=<project id> (or put {\"project\":\"<id>\"} in $(cloudbuild_config_dir)/cloudbuild.json)" >&2; return 1; }
  case "$p" in *[!a-z0-9-]*) echo "Cloud Build: \"$p\" is not a project id" >&2; return 1 ;; esac
  printf '%s' "$p"
}

# projects/<project>/locations/<region>, the parent of every call.
cloudbuild_parent() {
  local p l="${CLOUDBUILD_LOCATION:-}"
  p="$(cloudbuild_project)" || return 1
  [ -n "$l" ] || l="$(cloudbuild_setting location)"
  l="${l:-global}"
  case "$l" in *[!a-z0-9-]*) echo "Cloud Build: \"$l\" is not a region" >&2; return 1 ;; esac
  printf 'projects/%s/locations/%s' "$p" "$l"
}

cloudbuild_key() {
  local k=""
  # Read once per list (cloudbuild_json): its parallel reads must not each run the token command.
  if [ -n "${_CLOUDBUILD_KEY:-}" ]; then printf '%s' "$_CLOUDBUILD_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of cloudbuild)" || k=""
  elif [ -n "${CLOUDBUILD_ACCESS_TOKEN:-}" ]; then k="$CLOUDBUILD_ACCESS_TOKEN"
  elif [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ]; then k="$GOOGLE_OAUTH_ACCESS_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$CLOUDBUILD_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Google Cloud access token. Set CLOUDBUILD_ACCESS_TOKEN_CMD='gcloud auth print-access-token' (or CLOUDBUILD_ACCESS_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# cloudbuild_http METHOD URL [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
cloudbuild_http() {
  local k e rc=0
  declare -F http_call >/dev/null || { echo "Cloud Build: lib/http.sh is missing" >&2; return 1; }
  k="$(cloudbuild_key)" || return 1
  e="$(mktemp)"
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="the token lasts an hour: CLOUDBUILD_ACCESS_TOKEN_CMD='gcloud auth print-access-token' asks for a fresh one; the account needs the Cloud Build Editor role"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Cloud Build" "$1" "$2" "${3:-}" ) 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}
cloudbuild_call() { cloudbuild_http "$1" "$CLOUDBUILD_API/$2" "${3:-}"; }

cloudbuild_meta() {
  printf '{"id":"cloudbuild","label":"Google Cloud Build","noun":"trigger","defaultOn":false,"keyEnv":["CLOUDBUILD_ACCESS_TOKEN","GOOGLE_OAUTH_ACCESS_TOKEN"],"keychain":"%s","onDryRun":true,"caps":{"off":true,"sha":true,"cancel":true,"rollback":false,"logs":true,"preview":false}}\n' "$CLOUDBUILD_KEYCHAIN"
}

cloudbuild_ready() {
  command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 \
    && cloudbuild_project >/dev/null 2>&1 && cloudbuild_key >/dev/null 2>&1
}

cloudbuild_valid() { case "$1" in ''|-*|*[!A-Za-z0-9-]*) return 1 ;; esac; }

CLOUDBUILD_JQ='
  '"${JQ_T-}"'
  def phase: if . == "PENDING" or . == "QUEUED" then "queued" elif . == "WORKING" then "building"
    elif . == "SUCCESS" then "ready" elif . == "CANCELLED" then "canceled"
    elif . == "FAILURE" or . == "INTERNAL_ERROR" or . == "TIMEOUT" or . == "EXPIRED" then "failed" else null end;
  def push: .github.push // .repositoryEventConfig.push // (if .triggerTemplate then {branch:.triggerTemplate.branchName} else null end);
  def on_push: push != null;
  # A branch is written as a pattern: only one that names a single branch ("^main$" or "main") can be built.
  def branch:
    ((push.branch // ((.sourceToBuild.ref // "") | select(startswith("refs/heads/")) | sub("^refs/heads/"; ""))) // null)
    | if . == null then null else sub("^\\^"; "") | sub("\\$$"; "") | if test("^[A-Za-z0-9._/-]+$") then . else null end end;
  def repo:
    if .github.owner and .github.name then "\(.github.owner)/\(.github.name)"
    else ((.sourceToBuild.uri // .gitFileSource.uri // "")
      | if test("^https://github\\.com/") then sub("^https://github\\.com/"; "")
        elif test("^https://gitlab\\.com/") then sub("^https://"; "")
        elif test("^https://bitbucket\\.org/") then sub("^https://"; "") else "" end
      | sub("/$"; "") | sub("\\.git$"; "") | if . == "" then null else . end) end;
  def sha: .substitutions.COMMIT_SHA // .sourceProvenance.resolvedRepoSource.commitSha // .sourceProvenance.resolvedGitSource.revision // null;
'

# Every trigger, all pages: [BuildTrigger].
cloudbuild_triggers() {
  local parent out token="" pages="" next
  parent="$(cloudbuild_parent)" || return 1
  while :; do
    out="$(cloudbuild_call GET "$parent/triggers?pageSize=100${token:+&pageToken=$token}")" || return 1
    printf '%s' "$out" | jq -e 'type == "object" and ((.triggers // []) | type) == "array" and (has("error") | not)' >/dev/null 2>&1 \
      || { echo "Cloud Build answered without a trigger list" >&2; return 1; }
    pages="$pages$(printf '%s' "$out" | jq -c '.triggers // []')"$'\n'
    next="$(printf '%s' "$out" | jq -r '.nextPageToken // "" | @uri')"
    [ -n "$next" ] || break
    [ "$next" != "$token" ] || { echo "Cloud Build repeats a page token; not all triggers were read" >&2; return 1; }
    token="$next"
  done
  printf '%s' "$pages" | jq -cs 'add // []'
}

cloudbuild_trigger() {
  local parent out
  cloudbuild_valid "$1" || { echo "Cloud Build: \"$1\" is not a trigger id" >&2; return 1; }
  parent="$(cloudbuild_parent)" || return 1
  out="$(cloudbuild_call GET "$parent/triggers/$1")" || return 1
  printf '%s' "$out" | jq -ce 'select(type == "object" and (.id | type) == "string")' 2>/dev/null \
    || { echo "Cloud Build answered without the trigger $1" >&2; return 1; }
}

# cloudbuild_set <trigger id> true|false: the trigger's "disabled", and nothing else (updateMask).
cloudbuild_set() {
  local parent; parent="$(cloudbuild_parent)" || return 1
  cloudbuild_call PATCH "$parent/triggers/$1?updateMask=disabled" "{\"disabled\":$2}"
}

# The builds of one trigger, newest first.
cloudbuild_builds() {
  local parent out
  parent="$(cloudbuild_parent)" || return 1
  out="$(cloudbuild_call GET "$parent/builds?pageSize=${2:-10}&filter=trigger_id%3D%22$1%22")" || return 1
  printf '%s' "$out" | jq -ce 'select(type == "object" and (has("error") | not)) | (.builds // []) | sort_by(.createTime // "") | reverse' 2>/dev/null \
    || { echo "Cloud Build answered without a build list for $1" >&2; return 1; }
}

cloudbuild_has() {
  local n="$1" l ids
  case "$n" in ''|*[[:cntrl:]]*) return 1 ;; esac
  l="$(cloudbuild_triggers)" || return 2
  ids="$(printf '%s' "$l" | jq -r --arg n "$n" '.[] | select(.id == $n or .name == $n) | .id')"
  [ -n "$ids" ] || return 1
  printf '%s\n' "$ids" | head -n 1
}

cloudbuild_row() {  # cloudbuild_row <trigger json> <project>
  local t="$1" id b err=""
  id="$(printf '%s' "$t" | jq -r '.id')"
  if ! b="$(cloudbuild_builds "$id" 2>&1)"; then err="$b"; b='[]'; fi
  # The newest attempt and the newest success go in; the rest of each build stays out (--argjson is capped).
  b="$(printf '%s' "$b" | jq -c '[.[0], (first(.[] | select(.status == "SUCCESS")) // null)] | map(if . then {id, status, createTime, finishTime, substitutions:{COMMIT_SHA:.substitutions.COMMIT_SHA}, sourceProvenance} else null end)')"
  printf '%s' "$t" | jq -c --argjson b "$b" --arg err "$err" --arg p "$2" "$CLOUDBUILD_JQ"'
    ($b[0]) as $new | ($b[1]) as $live
    | {name:(.name // .id), id, auto:(if on_push then .disabled != true else false end), deployable:($err == ""), paused:false,
       repo:repo, ref:branch, domain:null, url:null,
       dashboardUrl:"https://console.cloud.google.com/cloud-build/triggers/edit/\(.id)?project=\($p)",
       lastAt:(($new.createTime // null) | t), liveAt:(($live.finishTime // null) | t), lastState:($new.status // null),
       lastSha:(if $live then ($live | sha) else null end), lastMsg:null,
       fetchError:(if $err == "" then null else $err end), phase:(($new.status // null) | phase), latestId:($new.id // null)}'
}

cloudbuild_json() {
  local list project tmpd lim n=0 t rows pids=()
  project="$(cloudbuild_project)" || die "Cloud Build: no project"
  local _CLOUDBUILD_KEY=""; _CLOUDBUILD_KEY="$(cloudbuild_key)" || die "Could not list Cloud Build triggers"
  list="$(cloudbuild_triggers)" || die "Could not list Cloud Build triggers"
  tmpd="$(mktemp -d)"; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    n=$((n + 1))
    cloudbuild_row "$t" "$project" > "$tmpd/$n" &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$list" | jq -c '.[]')
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$rows" | jq -s -c 'sort_by(.name | ascii_downcase)'
}

# ---------- auto-deploy ----------

cloudbuild_off_edit() {
  local f tmp lk="" rc=0; f="$(cloudbuild_config_dir)/cloudbuild-off.json"; mkdir -p "$(cloudbuild_config_dir)"
  [ -s "$f" ] || (umask 077; echo '{}' > "$f")
  if declare -F file_lock >/dev/null && file_lock "$f" 60; then lk=1; fi
  tmp="$(umask 077; mktemp "$f.XXXXXX")"
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; rc=1; }
  [ -z "$lk" ] || file_unlock "$f"
  return "$rc"
}

cloudbuild_off_one() {
  local id a
  id="$(cloudbuild_has "$1")" || die "Cloud Build trigger $1 not found"
  a="$(cloudbuild_trigger "$id")" || die "Cloud Build: could not read $1"
  if [ "$(printf '%s' "$a" | jq -r '.disabled == true')" = true ]; then echo "Cloud Build: $1 is disabled already."; return 0; fi
  cloudbuild_set "$id" true >/dev/null \
    || die "Cloud Build: could not change $1"
  cloudbuild_off_edit --arg i "$id" --argjson t "$(date +%s)" '.[$i] = {offAt:$t}' \
    || echo "Cloud Build: cloudbuild-off.json could not be written; switch $1 back on by hand if needed" >&2
  echo "Cloud Build: trigger $1 no longer builds on push."
}
cloudbuild_off() {
  if [ "${1:-}" = --all ]; then
    local ids i bad=0
    ids="$(cloudbuild_triggers | jq -r "$CLOUDBUILD_JQ"'.[] | select(on_push and (.disabled != true)) | .id')" || die "Cloud Build: could not list the triggers"
    for i in $ids; do ( cloudbuild_off_one "$i" ) || bad=$((bad + 1)); done
    [ "$bad" = 0 ] || die "$bad Cloud Build triggers could not be switched off (see above); the others are done"
    echo "Done. No Cloud Build trigger builds on push any more."
    return 0
  fi
  cloudbuild_off_one "${1:-}"
}

# cloudbuild_on <id|name>|--all [--dry-run] [--json]: --all enables the triggers `off` disabled.
cloudbuild_on() {
  local target="" dry=0 js=0 x id ids a name on rec items='[]' bad=0
  for x in "$@"; do case "$x" in --dry-run) dry=1 ;; --json) js=1 ;; "") ;; *) target="$x" ;; esac; done
  [ -n "$target" ] || die "Usage: deploys cloudbuild autodeploy-on <trigger>|--all [--dry-run]"
  if [ "$target" = --all ]; then
    ids="$(jq -r 'keys[]' "$(cloudbuild_config_dir)/cloudbuild-off.json" 2>/dev/null)" || ids=""
  else ids="$(cloudbuild_has "$target")" || die "Cloud Build trigger $target not found"; fi
  [ -n "$ids" ] || { [ "$dry" = 1 ] || { echo "Cloud Build: nothing to switch back on (this tool has switched nothing off)."; return 0; }; }
  for id in $ids; do
    cloudbuild_valid "$id" || continue
    if ! a="$(cloudbuild_trigger "$id")"; then
      bad=$((bad + 1)); items="$(printf '%s' "$items" | jq -c --arg i "$id" '. + [{name:$i, id:$i, action:"skip", reason:"could not be read"}]')"; continue
    fi
    name="$(printf '%s' "$a" | jq -r '.name')"
    on="$(printf '%s' "$a" | jq -r '.disabled != true')"
    if [ "$on" = true ]; then
      rec='{"action":"already","reason":"the trigger is enabled"}'
      [ "$dry" = 1 ] || cloudbuild_off_edit --arg i "$id" 'del(.[$i])' || true
    else
      rec='{"action":"on","reason":"the trigger is disabled"}'
      if [ "$dry" = 0 ]; then
        if cloudbuild_set "$id" false >/dev/null; then
          cloudbuild_off_edit --arg i "$id" 'del(.[$i])' || echo "Cloud Build: cloudbuild-off.json could not be updated" >&2
        else bad=$((bad + 1)); rec='{"action":"skip","reason":"Cloud Build refused the change"}'; fi
      fi
    fi
    items="$(printf '%s' "$items" | jq -c --arg n "$name" --arg i "$id" --argjson r "$rec" '. + [{name:$n, id:$i} + $r]')"
  done
  if [ "$js" = 1 ]; then
    printf '%s' "$items" | jq -c --argjson d "$([ "$dry" = 1 ] && echo true || echo false)" \
      '{provider:"cloudbuild", dryRun:$d, items:., on:(map(select(.action == "on")) | length), skipped:(map(select(.action == "skip")) | length)}'
  else
    printf '%s' "$items" | jq -r --arg d "$dry" '.[] | "Cloud Build: \(.name): "
      + (if .action == "on" then (if $d == "1" then "would enable the trigger" else "the trigger is enabled again" end)
         elif .action == "already" then "the trigger is enabled already" else "skipped, \(.reason)" end)'
  fi
  [ "$bad" = 0 ] || return 1
}
cloudbuild_cli_on() { cloudbuild_on "$@"; }

# ---------- builds ----------

cloudbuild_deploy_json() {
  local id="${1:-}" sha="" lock="" t branch parent project src out
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Google Cloud Build cannot deploy a preview from here" ;;
      --no-cache) die "Google Cloud Build cannot build without a cache from here (the cache is set in the build config)" ;;
      --sha) shift; sha="${1:-}"; [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "Cloud Build needs the full 40-character commit id after --sha" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <trigger id> [--sha S]" ;;
    esac; shift
  done
  cloudbuild_valid "$id" || die "Cloud Build: \"$id\" is not a trigger id"
  parent="$(cloudbuild_parent)" || die "Cloud Build: no project"
  project="$(cloudbuild_project)" || die "Cloud Build: no project"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "cloudbuild-$id")" || exit 1; fi
  t="$(cloudbuild_trigger "$id")" || { rm -f "$lock"; die "Cloud Build: could not read trigger $id"; }
  if [ -n "$sha" ]; then src="$(jq -nc --arg s "$sha" '{commitSha:$s}')"
  else
    branch="$(printf '%s' "$t" | jq -r "$CLOUDBUILD_JQ"'branch // empty')"
    [ -n "$branch" ] || { rm -f "$lock"; die "Cloud Build: trigger $id does not name one branch; give the commit with --sha"; }
    src="$(jq -nc --arg b "$branch" '{branchName:$b}')"
  fi
  if ! out="$(start_post cloudbuild_call POST "$parent/triggers/$id:run" "$(jq -nc --arg p "$project" --arg i "$id" --argjson s "$src" '{projectId:$p, triggerId:$i, source:$s}')")"; then
    start_unlock "$lock"; die "Cloud Build: running trigger $id failed"
  fi
  printf '%s' "$out" | jq -ce "$CLOUDBUILD_JQ"'.metadata.build | select(.id)
    | {id, url:(.logUrl // null), state:(.status // "QUEUED"), phase:((.status // "QUEUED") | phase)}' 2>/dev/null \
    || die "Cloud Build answered without a build; look at the list before starting another"
}

cloudbuild_build() {
  local parent out
  parent="$(cloudbuild_parent)" || return 1
  out="$(cloudbuild_call GET "$parent/builds/$1")" || return 1
  printf '%s' "$out" | jq -ce 'select(type == "object" and (.id | type) == "string" and has("status"))' 2>/dev/null \
    || { echo "Cloud Build answered without the build $1" >&2; return 1; }
}

# One TSV line of one build (or "none").
cloudbuild_tsv() { jq -r "$CLOUDBUILD_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase)\t\(.status)" end'; }

cloudbuild_status() {
  local b
  cloudbuild_valid "${1:-}" && cloudbuild_valid "${2:-}" || die "Usage: status <trigger id> <build id>"
  b="$(cloudbuild_build "$2")" || die "Cloud Build: could not read build $2"
  printf '%s\n' "$b" | cloudbuild_tsv
}

cloudbuild_latest() {
  cloudbuild_valid "${1:-}" || die "Cloud Build: \"${1:-}\" is not a trigger id"
  local l
  l="$(cloudbuild_builds "$1" 1)" || die "Cloud Build: could not read the builds of $1"
  printf '%s' "$l" | jq -c '.[0] // null' | cloudbuild_tsv
}

cloudbuild_cancel() {
  local t="${1:-}" b="${2:-}" l parent
  cloudbuild_valid "$t" && { [ -z "$b" ] || cloudbuild_valid "$b"; } || die "Usage: cancel <trigger> [<build id>]"
  l="$(cloudbuild_builds "$t")" || die "Cloud Build: could not read the builds of $t"
  [ -n "$b" ] || b="$(printf '%s' "$l" | jq -r 'first(.[] | select(.status == "PENDING" or .status == "QUEUED" or .status == "WORKING") | .id) // empty')"
  [ -n "$b" ] || die "Cloud Build: nothing is building for $t"
  # Only a build of this trigger that is still running.
  printf '%s' "$l" | jq -e --arg b "$b" 'any(.[]; .id == $b and (.status == "PENDING" or .status == "QUEUED" or .status == "WORKING"))' >/dev/null \
    || die "Cloud Build: build $b of this trigger is not running"
  parent="$(cloudbuild_parent)" || die "Cloud Build: no project"
  cloudbuild_call POST "$parent/builds/$b:cancel" '{}' >/dev/null || die "Cloud Build: could not cancel build $b"
  jq -nc --arg i "$b" '{id:$i, state:"CANCELLED", phase:"canceled"}'
}

cloudbuild_rollback() { die "Google Cloud Build cannot roll back from here: build the earlier commit (deploy --sha), or move Cloud Run traffic to an earlier revision in the console"; }

# cloudbuild_logs <trigger id> [lines] [build id]: the end of the log file in the build's log bucket.
cloudbuild_logs() {
  local t="${1:-}" n="${2:-200}" b="${3:-}" l m bucket object out
  cloudbuild_valid "$t" || die "Cloud Build: \"$t\" is not a trigger id"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  if [ -z "$b" ]; then
    l="$(cloudbuild_builds "$t" 1)" || die "Cloud Build: could not read the builds of $t"
    b="$(printf '%s' "$l" | jq -r '.[0].id // empty')"
    [ -n "$b" ] || die "Cloud Build: $t has no builds yet"
  fi
  cloudbuild_valid "$b" || die "Cloud Build: \"$b\" is not a build id"
  m="$(cloudbuild_build "$b")" || die "Cloud Build: could not read build $b"
  bucket="$(printf '%s' "$m" | jq -r '.logsBucket // "" | sub("^gs://"; "")')"
  [ -n "$bucket" ] || die "Cloud Build: build $b keeps no log file: $(printf '%s' "$m" | jq -r '.logUrl // "see the console"')"
  object="$(jq -rn --arg p "$bucket" --arg b "$b" '($p | split("/")) as $s | (($s[1:] + ["log-\($b).txt"]) | join("/") | @uri)')"
  bucket="${bucket%%/*}"
  case "$bucket" in *[!a-z0-9._-]*) die "Cloud Build: odd log bucket" ;; esac
  out="$(cloudbuild_http GET "$CLOUDBUILD_STORAGE_API/b/$bucket/o/$object?alt=media")" \
    || die "Cloud Build: could not read the log file (the account needs to read the bucket): $(printf '%s' "$m" | jq -r '.logUrl // ""')"
  # No control characters from the log reach the terminal.
  printf '%s\n' "$out" | tail -n "$n" | tr -d '\000-\010\013-\037\177'
}

cloudbuild_history() {
  local n="${2:-20}" l
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  cloudbuild_valid "${1:-}" || die "Cloud Build: \"${1:-}\" is not a trigger id"
  l="$(cloudbuild_builds "$1" "$n")" || die "Cloud Build: could not read the builds of $1"
  # TOOK is what Cloud Build bills: the build minutes.
  printf '%s' "$l" | jq -r "$CLOUDBUILD_JQ"'.[] | [(.createTime | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"),
      ((sha // "") | .[0:7]), (.substitutions.BRANCH_NAME // null | if . then gsub("[^A-Za-z0-9._/+-]"; "") else . end),
      ((.startTime | t) as $x | (.finishTime | t) as $y | if $x and $y then "\($y - $x)s" else null end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tBRANCH\tTOOK\n'; cat) | table
}

cloudbuild_url() {
  local p
  cloudbuild_valid "${1:-}" || die "Cloud Build: \"${1:-}\" is not a trigger id"
  p="$(cloudbuild_project)" || die "Cloud Build: no project"
  echo "https://console.cloud.google.com/cloud-build/triggers/edit/$1?project=$p"
}

# ---------- setup ----------

cloudbuild_setup_hint() { echo "export CLOUDBUILD_PROJECT=<project id> and CLOUDBUILD_ACCESS_TOKEN_CMD='gcloud auth print-access-token'"; }

cloudbuild_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: gcloud auth print-access-token | deploys cloudbuild set-key"
  key_shape_ok "$key" || die "That does not look like an access token"
  cloudbuild_project >/dev/null || die "Set the project first: export CLOUDBUILD_PROJECT=<project id>"
  ( CLOUDBUILD_ACCESS_TOKEN="$key"; key_of() { printf '%s' "$CLOUDBUILD_ACCESS_TOKEN"; }; cloudbuild_triggers >/dev/null ) || die "Cloud Build did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$CLOUDBUILD_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Google Cloud access token saved and working (it lasts about an hour; CLOUDBUILD_ACCESS_TOKEN_CMD asks for a fresh one each time)."
}

cloudbuild_doctor() {
  local src="missing" ok=false err="" n=null e p=""
  p="$(cloudbuild_project 2>/dev/null)" || p=""
  if [ -n "${CLOUDBUILD_ACCESS_TOKEN:-}" ] || [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ]; then src="env"
  elif [ -n "${CLOUDBUILD_ACCESS_TOKEN_CMD:-}" ] || [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$CLOUDBUILD_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ] && [ -n "$p" ]; then
    e="$(mktemp)"
    if n="$(cloudbuild_triggers 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --arg p "$p" \
    '{provider:"cloudbuild", key:$src, keyOk:$ok, project:(if $p == "" then null else $p end),
      error:(if $err == "" then null else $err end), triggers:$n, expiresAt:null, rateLimit:null}'
}
