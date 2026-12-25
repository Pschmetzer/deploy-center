#!/bin/bash
# providers/cloudbuild.sh — Google Cloud Build (and the Cloud Run services it deploys) for `deploys`
# (opt-in: deploys providers enable cloudbuild).
#
# A build trigger runs on every push until it is disabled. This provider lists the triggers of one project and
# region, disables them (and enables them again), runs one by hand (also for a given commit), shows build logs and
# cancels a build. For a trigger that deploys a Cloud Run service (_SERVICE_NAME), the service's address is shown.
#
# Everything goes through the `gcloud` CLI and its login (gcloud auth login); no token is read or stored here.
# Contract (docs/PROVIDERS.md): cloudbuild_meta, _ready, _json, _has, _off, _deploy_json, _status, _latest,
# _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Project: DEPLOYS_GCP_PROJECT, else "project" in <config>/cloudbuild.json, else gcloud's own project.
# Region: DEPLOYS_GCP_REGION, else "region" in that file, else global.

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl

cloudbuild_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }
cloudbuild_setting() {  # cloudbuild_setting <key>: from the config file, or nothing
  local f; f="$(cloudbuild_config_dir)/cloudbuild.json"
  [ ! -f "$f" ] || jq -r --arg k "$1" '.[$k] // empty' "$f" 2>/dev/null
}
# A project id or region as Google names them; nothing else reaches gcloud's arguments.
cloudbuild_name_ok() { case "$1" in ''|-*|*[!A-Za-z0-9.:_-]*) return 1 ;; esac; }
cloudbuild_project() {
  local p="${DEPLOYS_GCP_PROJECT:-}"
  [ -n "$p" ] || p="$(cloudbuild_setting project)"
  [ -n "$p" ] || p="$(gcloud config get-value project 2>/dev/null)" || p=""
  [ "$p" != "(unset)" ] && cloudbuild_name_ok "$p" \
    || { echo "No Google Cloud project. Run: deploys cloudbuild set-project <project id> (or set DEPLOYS_GCP_PROJECT)" >&2; return 1; }
  printf '%s' "$p"
}
cloudbuild_region() {
  local r="${DEPLOYS_GCP_REGION:-}"
  [ -n "$r" ] || r="$(cloudbuild_setting region)"
  [ -n "$r" ] || r=global
  cloudbuild_name_ok "$r" || { echo "\"$r\" is not a region" >&2; return 1; }
  printf '%s' "$r"
}

# cloudbuild_gc <gcloud arguments...>: stdout is gcloud's; on failure the reason on stderr, rc 1.
cloudbuild_gc() {
  local p e rc=0 msg
  command -v gcloud >/dev/null 2>&1 || { echo "Google Cloud Build needs the gcloud CLI" >&2; return 1; }
  p="${_CB_PROJECT:-}"; [ -n "$p" ] || p="$(cloudbuild_project)" || return 1
  e="$(mktemp)"
  if declare -F with_timeout >/dev/null; then with_timeout "${DEPLOYS_HTTP_TIMEOUT:-60}" gcloud "$@" --project="$p" --quiet 2>"$e" </dev/null || rc=$?
  else gcloud "$@" --project="$p" --quiet 2>"$e" </dev/null || rc=$?; fi
  if [ "$rc" != 0 ]; then
    msg="$(grep -v '^[[:space:]]*$' "$e" | head -n 3 | cut -c1-300 | tr '\n' ' ')"
    # An answer that does not say "no" may still have gone through: marked for start_note.
    case "$rc:$msg" in 124:*|142:*|*UNAVAILABLE*|*DEADLINE_EXCEEDED*|*INTERNAL*|*[Cc]onnection*|*"HTTP 5"*) msg="$msg (no answer)" ;; esac
    echo "Google Cloud Build: ${msg:-gcloud ended with status $rc}" >&2; rc=1
  fi
  rm -f "$e"; return "$rc"
}

cloudbuild_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

CLOUDBUILD_JQ='
  '"${JQ_T-}"'
  def phase: if . == "QUEUED" or . == "PENDING" then "queued" elif . == "WORKING" then "building"
    elif . == "SUCCESS" then "ready" elif . == "FAILURE" or . == "INTERNAL_ERROR" or . == "TIMEOUT" or . == "EXPIRED" then "failed"
    elif . == "CANCELLED" then "canceled" else null end;
  def at: if type == "string" then (try (sub("[.][0-9]+";"") | fromdateiso8601) catch null) else null end;
  def slug: if type != "string" or . == "" then null else
    sub("^[A-Za-z+]+://";"") | sub("^[^/@]*@";"") | sub("^github[.]com/";"") | sub("/$";"") | sub("[.]git$";"")
    | if test("^[A-Za-z0-9._~-]+(/[A-Za-z0-9._~-]+)+$") then . else null end end;
  # The one branch a push filter names ("^main$" → main); a pattern that could match several is none.
  def literal: if type != "string" then null else ltrimstr("^") | rtrimstr("$") | gsub("\\\\(?<c>[./-])"; .c)
    | if test("^[A-Za-z0-9_][A-Za-z0-9._/-]*$") then . else null end end;
  def branch: ((.github.push.branch // .repositoryEventConfig.push.branch // .triggerTemplate.branchName) | literal)
    // (.sourceToBuild.ref // null | if . then ltrimstr("refs/heads/") else . end);
  def repo: if .github.owner and .github.name then "\(.github.owner)/\(.github.name)"
    elif .sourceToBuild.uri then (.sourceToBuild.uri | slug) else null end;
'

cloudbuild_meta() {
  printf '%s\n' '{"id":"cloudbuild","label":"Google Cloud Build","noun":"trigger","defaultOn":false,"keyEnv":[],"keychain":null,"auth":"gcloud login","needs":"gcloud","caps":{"off":true,"sha":true,"cancel":true,"rollback":false,"logs":true,"preview":false}}'
}

cloudbuild_ready() { command -v gcloud >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && cloudbuild_project >/dev/null 2>&1; }

cloudbuild_triggers() {
  local r out
  r="$(cloudbuild_region)" || return 1
  out="$(cloudbuild_gc builds triggers list --region="$r" --format=json)" || return 1
  printf '%s' "$out" | jq -ce 'if type == "array" then [.[] | select((.id | type) == "string" and (.id | test("^[A-Za-z0-9_][A-Za-z0-9_-]*$")))] else error("no list") end' 2>/dev/null \
    || { echo "Google Cloud Build answered without a trigger list" >&2; return 1; }
}

# cloudbuild_builds <trigger id> <n>: its builds, newest first.
cloudbuild_builds() {
  local r out
  r="$(cloudbuild_region)" || return 1
  out="$(cloudbuild_gc builds list --region="$r" --filter="buildTriggerId=$1" --limit="$2" --format=json)" || return 1
  printf '%s' "$out" | jq -ce 'if type == "array" then sort_by(.createTime // "") | reverse else error("no list") end' 2>/dev/null \
    || { echo "Google Cloud Build answered without a build list" >&2; return 1; }
}

# cloudbuild_repo_uri <projects/…/locations/R/connections/C/repositories/N>: the address of a connected (2nd gen) repo.
cloudbuild_repo_uri() {
  local r c n
  case "$1" in projects/*/locations/*/connections/*/repositories/*) ;; *) return 1 ;; esac
  r="${1#*/locations/}"; r="${r%%/*}"; c="${1#*/connections/}"; c="${c%%/*}"; n="${1##*/}"
  cloudbuild_name_ok "$r" && cloudbuild_name_ok "$c" && cloudbuild_name_ok "$n" || return 1
  cloudbuild_gc builds repositories describe "$n" --connection="$c" --region="$r" --format=json | jq -r '.remoteUri // empty'
}

# cloudbuild_row <trigger json> <project> <region>: one row of the list.
cloudbuild_row() {
  local t="$1" id b err="" e repo="" svc sreg url=""
  id="$(printf '%s' "$t" | jq -r .id)"
  e="$(mktemp)"
  b="$(cloudbuild_builds "$id" 10 2>"$e")" || { err="$(tail -n 1 "$e")"; b='[]'; }
  repo="$(printf '%s' "$t" | jq -r '.repositoryEventConfig.repository // empty')"
  [ -z "$repo" ] || repo="$(cloudbuild_repo_uri "$repo" 2>/dev/null)" || repo=""
  # A trigger that deploys a Cloud Run service says which: its address is the site's.
  svc="$(printf '%s' "$t" | jq -r '.substitutions._SERVICE_NAME // empty')"
  sreg="$(printf '%s' "$t" | jq -r '.substitutions._DEPLOY_REGION // empty')"
  if [ -n "$svc" ] && [ -n "$sreg" ] && cloudbuild_name_ok "$svc" && cloudbuild_name_ok "$sreg"; then
    url="$(cloudbuild_gc run services describe "$svc" --region="$sreg" --format=json 2>/dev/null | jq -r '.status.url // empty' 2>/dev/null)" || url=""
    case "$url" in https://*) ;; *) url="" ;; esac
  fi
  rm -f "$e"
  printf '%s' "$t" | jq -c --slurpfile b <(printf '%s' "$b") --arg repo "$repo" --arg url "$url" --arg p "$2" --arg r "$3" --arg err "$err" "$CLOUDBUILD_JQ"'
    ($b[0]) as $bs | ($bs[0] // {}) as $new | (first($bs[] | select(.status == "SUCCESS")) // {}) as $live
    | {name:(.name // .id), id:.id, auto:(.disabled != true), deployable:true, paused:false,
       repo:(repo // ($repo | slug)), ref:branch,
       domain:(if $url == "" then null else $url | sub("^https://";"") end), url:(if $url == "" then null else $url end),
       dashboardUrl:"https://console.cloud.google.com/cloud-build/triggers;region=\($r)/edit/\(.id)?project=\($p)",
       lastAt:(($new.finishTime // $new.createTime) | at), lastState:($new.status // null), lastSha:($live.substitutions.COMMIT_SHA // null), lastMsg:null,
       fetchError:(if $err == "" then null else $err end), phase:($new.status | phase), latestId:($new.id // null)}'
}

cloudbuild_json() {
  local ts tmpd lim=4 n=0 pids=() rows s r
  local _CB_PROJECT=""; _CB_PROJECT="$(cloudbuild_project)" || die "Could not list Google Cloud Build triggers"
  r="$(cloudbuild_region)" || die "Could not list Google Cloud Build triggers"
  ts="$(cloudbuild_triggers)" || die "Could not list Google Cloud Build triggers"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  par_tmp tmpd
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    n=$((n + 1))
    ( cloudbuild_row "$s" "$_CB_PROJECT" "$r" > "$tmpd/$n" ) &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$ts" | jq -c '.[]')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"} || true
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  printf '%s' "$rows" | jq -s -c 'sort_by(.name | ascii_downcase)'
}

# cloudbuild_find <name or id>: the id on stdout. 1 = no such trigger, 2 = the list could not be read.
cloudbuild_find() {
  local l id
  case "$1" in ''|-*) return 1 ;; esac
  l="$(cloudbuild_triggers)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select(.id == $n or .name == $n) | .id')"
  [ -n "$id" ] && [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] || return 1
  printf '%s\n' "$id"
}
cloudbuild_has() { cloudbuild_find "$1"; }

# cloudbuild_describe <trigger id>
cloudbuild_describe() {
  local r out
  r="$(cloudbuild_region)" || return 1
  out="$(cloudbuild_gc builds triggers describe "$1" --region="$r" --format=json)" || return 1
  printf '%s' "$out" | jq -ce 'select(.id)' 2>/dev/null || { echo "Google Cloud Build answered without the trigger $1" >&2; return 1; }
}

# cloudbuild_set_disabled <trigger id> true|false: gcloud has no switch for every kind of trigger, so the trigger is
# read, changed and imported again (the same id, everything else as it was).
cloudbuild_set_disabled() {
  local t f r rc=0
  r="$(cloudbuild_region)" || return 1
  t="$(cloudbuild_describe "$1")" || return 1
  f="$(umask 077; mktemp)"
  printf '%s' "$t" | jq --argjson v "$2" '.disabled = $v' > "$f" \
    && cloudbuild_gc builds triggers import --region="$r" --source="$f" >/dev/null || rc=1
  rm -f "$f"
  return "$rc"
}

cloudbuild_off() {
  local id ids n=0 bad=0
  if [ "${1:-}" = --all ]; then
    ids="$(cloudbuild_triggers | jq -r '.[] | select(.disabled != true) | .id')" || die "Google Cloud Build: could not list the triggers"
    for id in $ids; do
      if cloudbuild_set_disabled "$id" true; then n=$((n + 1)); else bad=$((bad + 1)); fi
    done
    [ "$bad" = 0 ] || die "Google Cloud Build: $bad trigger(s) could not be disabled (see above); $n are done"
    echo "Google Cloud Build: $n trigger(s) disabled."
    return 0
  fi
  [ -n "${1:-}" ] || die "Usage: deploys cloudbuild autodeploy-off <trigger>|--all"
  id="$(cloudbuild_find "$1")" || die "Google Cloud Build trigger $1 not found"
  cloudbuild_set_disabled "$id" true || die "Google Cloud Build: could not disable $1"
  echo "Google Cloud Build: the trigger $1 is disabled."
}

cloudbuild_on() {
  local id
  [ -n "${1:-}" ] || die "Usage: deploys cloudbuild autodeploy-on <trigger>"
  id="$(cloudbuild_find "$1")" || die "Google Cloud Build trigger $1 not found"
  cloudbuild_set_disabled "$id" false || die "Google Cloud Build: could not enable $1"
  echo "Google Cloud Build: the trigger $1 is enabled again."
}

# cloudbuild_deploy_json <trigger id> [--sha S]: run the trigger now.
cloudbuild_deploy_json() {
  local id="${1:-}" sha="" lock="" r t branch="" from=() out
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Google Cloud Build cannot deploy a preview from here" ;;
      --no-cache) die "Google Cloud Build cannot be told to skip the cache from here" ;;
      --sha) shift; sha="${1:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{40}$ ]] || die "Google Cloud Build: --sha needs the full commit hash (40 hex characters)" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <trigger> [--sha S]" ;;
    esac; shift
  done
  cloudbuild_valid "$id" || die "Google Cloud Build: \"$id\" is not a trigger id"
  r="$(cloudbuild_region)" || die "Google Cloud Build: no region"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "cloudbuild-$id")" || exit 1; fi
  t="$(cloudbuild_describe "$id")" || { rm -f "$lock"; die "Google Cloud Build: could not read the trigger $id"; }
  if [ -n "$sha" ]; then from=(--sha="$sha")
  else
    branch="$(printf '%s' "$t" | jq -r "$CLOUDBUILD_JQ"'branch // empty')"
    # A manual trigger names its source itself (sourceToBuild); a push trigger is told which branch.
    if printf '%s' "$t" | jq -e '.sourceToBuild' >/dev/null 2>&1; then from=()
    elif [ -n "$branch" ]; then from=(--branch="$branch")
    else rm -f "$lock"; die "Google Cloud Build: the trigger $id names no single branch; give --sha <commit>"; fi
  fi
  if ! out="$(start_post cloudbuild_gc builds triggers run "$id" --region="$r" ${from[@]+"${from[@]}"} --format=json 2>&1)"; then
    start_unlock "$lock"; die "Google Cloud Build: running the trigger $id failed: $out $(start_note "$out")"
  fi
  # gcloud answers with an operation that carries the build.
  printf '%s' "$out" | sed -n '/^[[:space:]]*{/,$p' | jq -ce "$CLOUDBUILD_JQ"'(.metadata.build // .) | select(.id)
    | {id, url:(.logUrl // null), state:(.status // "QUEUED"), phase:((.status // "QUEUED") | phase)}' 2>/dev/null \
    || die "Google Cloud Build answered without a build for $id"
}

# One TSV line from a build: <id> <phase> <state>.
cloudbuild_tsv() { jq -r "$CLOUDBUILD_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase)\t\(.status)" end'; }

cloudbuild_build() {  # cloudbuild_build <build id>: one build
  local r out
  r="$(cloudbuild_region)" || return 1
  out="$(cloudbuild_gc builds describe "$1" --region="$r" --format=json)" || return 1
  printf '%s' "$out" | jq -ce 'select(.id and .status)' 2>/dev/null || { echo "Google Cloud Build answered without the build $1" >&2; return 1; }
}

cloudbuild_status() {
  local t="${1:-}" d="${2:-}" m
  cloudbuild_valid "$t" && cloudbuild_valid "$d" || die "Usage: status <trigger id> <build id>"
  m="$(cloudbuild_build "$d")" || die "Google Cloud Build: could not read build $d"
  printf '%s' "$m" | cloudbuild_tsv
}

cloudbuild_latest() {
  cloudbuild_valid "${1:-}" || die "Google Cloud Build: \"${1:-}\" is not a trigger id"
  local l
  l="$(cloudbuild_builds "$1" 1)" || die "Google Cloud Build: could not read the builds of $1"
  printf '%s' "$l" | jq -c '.[0] // null' | cloudbuild_tsv
}

cloudbuild_cancel() {
  local t="${1:-}" d="${2:-}" m st r
  cloudbuild_valid "$t" && cloudbuild_valid "$d" || die "Usage: cancel <trigger id> <build id>"
  r="$(cloudbuild_region)" || die "Google Cloud Build: no region"
  m="$(cloudbuild_build "$d")" || die "Google Cloud Build: could not read build $d"
  st="$(printf '%s' "$m" | jq -r .status)"
  case "$st" in QUEUED|PENDING|WORKING) ;; *) die "Google Cloud Build: build $d is $st; only one that is still running can be cancelled" ;; esac
  cloudbuild_gc builds cancel "$d" --region="$r" >/dev/null || die "Google Cloud Build: could not cancel build $d"
  jq -nc --arg i "$d" '{id:$i, state:"CANCELLED", phase:"canceled", message:"Google Cloud Build is cancelling \($i)"}'
}

cloudbuild_rollback() { die "Google Cloud Build cannot roll back: move the Cloud Run service's traffic to an earlier revision in the console"; }

# cloudbuild_logs <trigger id> [lines] [build id]: the end of a build log (the newest build by default).
cloudbuild_logs() {
  local t="${1:-}" n="${2:-200}" d="${3:-}" l r out
  cloudbuild_valid "$t" || die "Google Cloud Build: \"$t\" is not a trigger id"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  if [ -z "$d" ]; then
    l="$(cloudbuild_builds "$t" 1)" || die "Google Cloud Build: could not read the builds of $t"
    d="$(printf '%s' "$l" | jq -r '.[0].id // empty')"
    [ -n "$d" ] || die "Google Cloud Build: the trigger $t has no builds yet"
  fi
  cloudbuild_valid "$d" || die "Google Cloud Build: \"$d\" is not a build id"
  r="$(cloudbuild_region)" || die "Google Cloud Build: no region"
  out="$(cloudbuild_gc builds log "$d" --region="$r")" || die "Google Cloud Build: could not read the log of build $d"
  # No control characters from the log reach the terminal.
  printf '%s\n' "$out" | tail -n "$n" | LC_ALL=C tr -d '\000-\010\013-\037\177'
}

cloudbuild_url() {
  local id="${1:-}" p r
  cloudbuild_valid "$id" || die "Google Cloud Build: \"$id\" is not a trigger id"
  p="$(cloudbuild_project)" && r="$(cloudbuild_region)" || die "Google Cloud Build: no project"
  echo "https://console.cloud.google.com/cloud-build/triggers;region=$r/edit/$id?project=$p"
}

cloudbuild_setup_hint() { echo "gcloud auth login, then: deploys cloudbuild set-project <project id> [region]"; }

# deploys cloudbuild set-project <project> [region]
cloudbuild_cli_set_project() {
  local p="${1:-}" r="${2:-global}" d
  cloudbuild_name_ok "$p" && cloudbuild_name_ok "$r" || die "Usage: deploys cloudbuild set-project <project id> [region]"
  d="$(cloudbuild_config_dir)"; mkdir -p "$d"
  jq -n --arg p "$p" --arg r "$r" '{project:$p, region:$r}' > "$d/cloudbuild.json.$$" && mv "$d/cloudbuild.json.$$" "$d/cloudbuild.json" \
    || die "Google Cloud Build: could not save the project"
  echo "Google Cloud Build: project $p, region $r"
}

cloudbuild_set_key() { die "Google Cloud Build uses gcloud's login: run gcloud auth login (there is no key to store)"; }

cloudbuild_doctor() {
  local src="missing" ok=false err="" n=null e
  if command -v gcloud >/dev/null 2>&1; then
    src="gcloud"; e="$(mktemp)"
    if n="$(cloudbuild_triggers 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  else err="gcloud is not installed"; fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"cloudbuild", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      triggers:$n, expiresAt:null, rateLimit:null}'
}
