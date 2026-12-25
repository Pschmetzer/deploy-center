#!/bin/bash
# providers/dokploy.sh — the Dokploy provider for `deploys` (opt-in: deploys providers enable dokploy).
#
# Dokploy builds on your own server, on every push while an application's Auto Deploy is on. This provider
# lists the applications, turns Auto Deploy off (and on again), starts deploys, shows build logs and stops a
# running build. Compose services and databases are not listed.
#
# The API is the one in Dokploy's openapi.json (<instance>/api, header x-api-key): project.all, application.one,
# application.update, application.deploy, application.killBuild, deployment.all, deployment.readLogs.
# Contract (docs/PROVIDERS.md): dokploy_meta, _ready, _json, _has, _off, _deploy_json, _status, _latest,
# _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Instance: DOKPLOY_URL, else "url" in <config>/dokploy.json (deploys dokploy set-url). https only, except for
# this machine or with DEPLOYS_ALLOW_HTTP=1. Token: DOKPLOY_TOKEN, else the keychain item deploy-center-dokploy.
# The token goes to curl on stdin (lib/http.sh), never as an argument. Answers about an application hold its
# environment variables: only the fields used here are taken out of them, and they are never printed.

DOKPLOY_KEYCHAIN="deploy-center-dokploy${KC_SUFFIX:-}"

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _dk_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_dk_h" ] || . "$_dk_h"; unset _dk_h; }

dokploy_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

# The instance's address, without a trailing slash or /api.
dokploy_base() {
  local u="${DOKPLOY_URL:-}" f
  if [ -z "$u" ]; then
    f="$(dokploy_config_dir)/dokploy.json"
    [ ! -f "$f" ] || u="$(jq -r '.url // empty' "$f" 2>/dev/null)"
  fi
  [ -n "$u" ] || { echo "No Dokploy instance. Set DOKPLOY_URL, or run: deploys dokploy set-url https://dokploy.example.com" >&2; return 1; }
  u="${u%/}"; u="${u%/api}"; u="${u%/}"
  case "$u" in http://*|https://*) ;; *) u="https://$u" ;; esac
  case "$u" in *[[:space:]\"\'\\?#@]*) echo "Dokploy: that is not an instance address: $u" >&2; return 1 ;; esac
  case "$u" in
    https://*|http://localhost|http://localhost:*|http://127.0.0.1|http://127.0.0.1:*) ;;
    *) [ "${DEPLOYS_ALLOW_HTTP:-}" = 1 ] || { echo "Dokploy: $u is plain http, so the token would cross the network unencrypted. Use https, or allow it on purpose with DEPLOYS_ALLOW_HTTP=1" >&2; return 1; } ;;
  esac
  printf '%s' "$u"
}

dokploy_key() {
  local k=""
  # Read once per list (dokploy_json): its parallel reads must not each ask the keychain.
  if [ -n "${_DOKPLOY_KEY:-}" ]; then printf '%s' "$_DOKPLOY_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of dokploy)" || k=""
  elif [ -n "${DOKPLOY_TOKEN:-}" ]; then k="$DOKPLOY_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$DOKPLOY_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Dokploy token. Create an API key in Dokploy (Settings > API Keys), then: pbpaste | deploys dokploy set-key (or set DOKPLOY_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# dokploy_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
dokploy_call() {
  local k base e rc=0 fix="pbpaste | deploys dokploy set-key"
  declare -F http_call >/dev/null || { echo "Dokploy: lib/http.sh is missing" >&2; return 1; }
  base="$(dokploy_base)" || return 1
  k="$(dokploy_key)" || return 1
  [ -z "${DOKPLOY_TOKEN:-}" ] || fix="check DOKPLOY_TOKEN in the environment"
  e="$(mktemp)"
  # local, not a prefix assignment: a prefix would export the token into curl's and jq's environment.
  local HTTP_AUTH="x-api-key: $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Dokploy" "$1" "$base/api$2" "${3:-}" ) 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# An id is what Dokploy makes (nanoid): letters, digits, _ and -.
dokploy_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# Every application: [{id, name, project, environment}]. Newer Dokploy keeps them under environments.
dokploy_apps() {
  local out
  out="$(dokploy_call GET "/project.all")" || return 1
  printf '%s' "$out" | jq -ce 'if type != "array" then error("no list") else
    [.[] | .projectId as $p | (((.environments // []) | .[] | .environmentId as $e | (.applications // [])[] | {a:., e:$e}), ((.applications // [])[] | {a:., e:null}))
     | {id:.a.applicationId, name:(.a.name // .a.applicationId), project:$p, environment:.e}
     | select((.id | type) == "string" and (.id | test("^[A-Za-z0-9_][A-Za-z0-9_-]*$")))]
    | unique_by(.id) end' 2>/dev/null || { echo "Dokploy answered without a project list" >&2; return 1; }
}

DOKPLOY_JQ='
  '"${JQ_T-}"'
  def phase: if . == "running" then "building" elif . == "done" then "ready"
    elif . == "error" then "failed" elif . == "cancelled" then "canceled" else null end;
  # "https://github.com/o/r.git" or "git@github.com:o/r.git" → "o/r", another host → "host/path"; never a login in it.
  def slug: if type != "string" or . == "" then null else
    (if test("^[^/@:]+@[^/:]+:") then sub(":";"/") else . end)
    | sub("^[A-Za-z+]+://";"") | sub("^[^/@]*@";"") | sub("^github[.]com/";"") | sub("/$";"") | sub("[.]git$";"")
    | if test("^[A-Za-z0-9._~-]+(/[A-Za-z0-9._~-]+)+$") then . else null end end;
  def pair($o; $r): if ($o // "") == "" or ($r // "") == "" then null else "\($o)/\($r)" end;
  def source: . as $a
    | if $a.sourceType == "github" then {repo:pair($a.owner; $a.repository), ref:$a.branch}
      elif $a.sourceType == "git" then {repo:($a.customGitUrl | slug), ref:$a.customGitBranch}
      elif $a.sourceType == "bitbucket" then
        {repo:(pair($a.bitbucketOwner; ($a.bitbucketRepositorySlug // $a.bitbucketRepository)) | if . then "bitbucket.org/" + . else . end), ref:$a.bitbucketBranch}
      else {repo:null, ref:null} end;
  def newest_first: sort_by(.createdAt // "") | reverse;
  def sha: (.description // "") | tostring | ([capture("(?i)(hash|commit)[: ]+(?<s>[0-9a-f]{7,40})").s][0] // null);
  def at: if type == "string" then (try (sub("[.][0-9]+";"") | fromdateiso8601) catch null) else null end;
'

dokploy_meta() {
  printf '{"id":"dokploy","label":"Dokploy","noun":"application","defaultOn":false,"keyEnv":["DOKPLOY_TOKEN"],"keychain":"%s","urlEnv":"DOKPLOY_URL","caps":{"off":true,"sha":false,"cancel":true,"rollback":false,"logs":true,"preview":false}}\n' "$DOKPLOY_KEYCHAIN"
}

dokploy_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && dokploy_base >/dev/null 2>&1 && dokploy_key >/dev/null 2>&1; }

# dokploy_deployments <application id>: its deployments, newest first.
dokploy_deployments() {
  local out
  out="$(dokploy_call GET "/deployment.all?applicationId=$1")" || return 1
  printf '%s' "$out" | jq -ce "$DOKPLOY_JQ"'if type == "array" then newest_first else error("no list") end' 2>/dev/null \
    || { echo "Dokploy answered without a deployment list for $1" >&2; return 1; }
}

# dokploy_row <entry json> <base>: one row of the list (two reads: the application and its deployments).
dokploy_row() {
  local entry="$1" base="$2" id app deps err="" e
  id="$(printf '%s' "$entry" | jq -r .id)"
  e="$(mktemp)"
  app="$(dokploy_call GET "/application.one?applicationId=$id" 2>"$e" | jq -c "$DOKPLOY_JQ"'
      select(.applicationId) | {auto:(if (.autoDeploy | type) == "boolean" then .autoDeploy else null end)} + source
      + {host:([.domains[]? | select((.host // "") | test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$"))][0] // null)}' 2>/dev/null)" || app=""
  [ -n "$app" ] || { err="$(tail -n 1 "$e")"; err="${err:-could not read the application}"; app='{"auto":null,"repo":null,"ref":null,"host":null}'; }
  deps="$(dokploy_deployments "$id" 2>"$e")" || { err="${err:-$(tail -n 1 "$e")}"; deps='[]'; }
  rm -f "$e"
  printf '%s' "$entry" | jq -c --argjson a "$app" --slurpfile d <(printf '%s' "$deps") --arg base "$base" --arg err "$err" "$DOKPLOY_JQ"'
    ($d[0]) as $deps | ($deps[0] // {}) as $new | (first($deps[] | select(.status == "done")) // {}) as $live
    | ($a.host | if . then "\(if .https == false then "http" else "https" end)://\(.host)" else null end) as $url
    | {name:.name, id:.id, auto:$a.auto, deployable:true, paused:false, repo:$a.repo, ref:$a.ref, domain:($a.host.host // null), url:$url,
       dashboardUrl:(if .environment then "\($base)/dashboard/project/\(.project)/environment/\(.environment)/services/application/\(.id)"
                     else "\($base)/dashboard/projects" end),
       lastAt:(($new.finishedAt // $new.createdAt) | at), lastState:($new.status // null), lastSha:($live | sha), lastMsg:($live.title // null),
       fetchError:(if $err == "" then null else $err end), phase:($new.status | phase), latestId:($new.deploymentId // null)}'
}

dokploy_json() {
  local apps base tmpd lim=4 n=0 pids=() rows s
  local _DOKPLOY_KEY=""; _DOKPLOY_KEY="$(dokploy_key 2>/dev/null)" || _DOKPLOY_KEY=""
  base="$(dokploy_base)" || die "Could not list Dokploy applications"
  apps="$(dokploy_apps)" || die "Could not list Dokploy applications"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  par_tmp tmpd
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    n=$((n + 1))
    ( dokploy_row "$s" "$base" > "$tmpd/$n" ) &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -c '.[]')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"} || true
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  printf '%s' "$rows" | jq -s -c 'sort_by(.name | ascii_downcase)'
}

# dokploy_find <name or id>: the id on stdout. 1 = no such application, 2 = the list could not be read.
dokploy_find() {
  local l id
  case "$1" in ''|-*) return 1 ;; esac
  l="$(dokploy_apps)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select(.id == $n or .name == $n) | .id')"
  [ -n "$id" ] || return 1
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Dokploy applications are named \"$1\"; use the id: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}
dokploy_has() { dokploy_find "$1"; }

# dokploy_set_auto <id> true|false
dokploy_set_auto() {
  dokploy_call POST "/application.update" "$(jq -nc --arg i "$1" --argjson v "$2" '{applicationId:$i, autoDeploy:$v}')" >/dev/null
}

dokploy_off() {
  local id ids n=0 bad=0
  if [ "${1:-}" = --all ]; then
    ids="$(dokploy_apps | jq -r '.[].id')" || die "Dokploy: could not list the applications"
    for id in $ids; do
      if dokploy_set_auto "$id" false; then n=$((n + 1)); else bad=$((bad + 1)); fi
    done
    [ "$bad" = 0 ] || die "Dokploy: $bad application(s) could not be switched off (see above); $n are done"
    echo "Dokploy: auto-deploy is off for $n application(s)."
    return 0
  fi
  [ -n "${1:-}" ] || die "Usage: deploys dokploy autodeploy-off <application>|--all"
  id="$(dokploy_find "$1")" || die "Dokploy application $1 not found"
  dokploy_set_auto "$id" false || die "Dokploy: could not change $1"
  echo "Dokploy: auto-deploy of $1 is off."
}

dokploy_on() {
  local id
  [ -n "${1:-}" ] || die "Usage: deploys dokploy autodeploy-on <application>"
  id="$(dokploy_find "$1")" || die "Dokploy application $1 not found"
  dokploy_set_auto "$id" true || die "Dokploy: could not change $1"
  echo "Dokploy: auto-deploy of $1 is on again."
}

# dokploy_deploy_json <application id>: build the branch of the application now. The API answers without a
# deployment id, so the list is read before and after; while the new one is not there yet, the id is
# "after-<newest id before>" and `status` answers with the first deployment that follows it.
dokploy_deploy_json() {
  local id="${1:-}" lock="" out before new="" i
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Dokploy cannot deploy a preview from here" ;;
      --sha) die "Dokploy cannot build a given commit: it builds the branch of the application" ;;
      --no-cache) die "Dokploy cannot build without a cache from here" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <application>" ;;
    esac; shift
  done
  dokploy_valid "$id" || die "Dokploy: \"$id\" is not an application id"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "dokploy-$id")" || exit 1; fi
  before="$(dokploy_deployments "$id")" || { rm -f "$lock"; die "Dokploy: could not read the deployments of $id"; }
  before="$(printf '%s' "$before" | jq -r '.[0].deploymentId // "none"')"
  if ! out="$(start_post dokploy_call POST "/application.deploy" "$(jq -nc --arg i "$id" '{applicationId:$i, title:"Deploy Center"}')" 2>&1)"; then
    start_unlock "$lock"; die "Dokploy: starting a deploy of $id failed: $out $(start_note "$out")"
  fi
  for i in 1 2 3 4 5; do
    new="$(dokploy_deployments "$id" 2>/dev/null | jq -r '.[0].deploymentId // empty')" || new=""
    [ -z "$new" ] || [ "$new" = "$before" ] || break
    new=""; [ "$i" = 5 ] || sleep 1
  done
  jq -nc --arg i "${new:-after-$before}" --arg s "${new:+running}" \
    '{id:$i, url:null, state:(if $s == "" then "queued" else $s end), phase:(if $s == "" then "queued" else "building" end)}'
}

# One TSV line from a deployment: <id> <phase> <state>.
dokploy_tsv() { jq -r "$DOKPLOY_JQ"'if . == null then "none\t\tnone" else "\(.deploymentId)\t\(.status | phase)\t\(.status)" end'; }

dokploy_status() {
  local a="${1:-}" d="${2:-}" l m
  dokploy_valid "$a" && dokploy_valid "$d" || die "Usage: status <application id> <deployment id>"
  l="$(dokploy_deployments "$a")" || die "Dokploy: could not read the deployments of $a"
  case "$d" in
    after-*)
      # The one that followed the newest before the start; not there yet: still queued.
      m="$(printf '%s' "$l" | jq -c --arg b "${d#after-}" '(map(.deploymentId) | index($b)) as $i
        | if $i == null then (if $b == "none" then .[-1] // null else .[0] // null end) elif $i == 0 then null else .[$i - 1] end')"
      [ "$m" != null ] || { printf '%s\tqueued\tqueued\n' "$d"; return 0; } ;;
    *) m="$(printf '%s' "$l" | jq -c --arg d "$d" 'first(.[] | select(.deploymentId == $d)) // null')"
      [ "$m" != null ] || die "Dokploy: no deployment $d of that application" ;;
  esac
  printf '%s' "$m" | dokploy_tsv
}

dokploy_latest() {
  dokploy_valid "${1:-}" || die "Dokploy: \"${1:-}\" is not an application id"
  local l
  l="$(dokploy_deployments "$1")" || die "Dokploy: could not read the deployments of $1"
  printf '%s' "$l" | jq -c '.[0] // null' | dokploy_tsv
}

# dokploy_cancel <application id> <deployment id>: stop the running build (Dokploy stops the application's
# build, so only while that deployment is the running one).
dokploy_cancel() {
  local a="${1:-}" d="${2:-}" l st
  dokploy_valid "$a" && dokploy_valid "$d" || die "Usage: cancel <application id> <deployment id>"
  l="$(dokploy_deployments "$a")" || die "Dokploy: could not read the deployments of $a"
  st="$(printf '%s' "$l" | jq -r --arg d "$d" 'first(.[] | select(.deploymentId == $d)).status // empty')"
  [ -n "$st" ] || die "Dokploy: no deployment $d of that application"
  [ "$st" = running ] || die "Dokploy: deployment $d is $st; only one that is still running can be cancelled"
  dokploy_call POST "/application.killBuild" "$(jq -nc --arg i "$a" '{applicationId:$i}')" >/dev/null || die "Dokploy: could not stop the build"
  jq -nc --arg i "$d" '{id:$i, state:"cancelled", phase:"canceled", message:"Dokploy is stopping \($i)"}'
}

dokploy_rollback() { die "Dokploy cannot roll back from here: use the Rollback button on the deployment in Dokploy"; }

# dokploy_logs <application id> [lines] [deployment id]: the end of a build log (the newest deployment by default).
dokploy_logs() {
  local a="${1:-}" n="${2:-200}" d="${3:-}" l out
  dokploy_valid "$a" || die "Dokploy: \"$a\" is not an application id"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  [ "$n" -le 1000 ] || n=1000
  if [ -z "$d" ]; then
    l="$(dokploy_deployments "$a")" || die "Dokploy: could not read the deployments of $a"
    d="$(printf '%s' "$l" | jq -r '.[0].deploymentId // empty')"
    [ -n "$d" ] || die "Dokploy: $a has no deployments yet"
  fi
  dokploy_valid "$d" || die "Dokploy: \"$d\" is not a deployment id"
  out="$(dokploy_call GET "/deployment.readLogs?deploymentId=$d&tail=$n")" || die "Dokploy: could not read the log of deployment $d"
  # No control characters from the log reach the terminal.
  printf '%s' "$out" | jq -r '(if type == "string" then . elif type == "array" then join("\n") else error("no log") end)
    | rtrimstr("\n") | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")' 2>/dev/null || die "Dokploy answered without a log"
}

dokploy_url() {
  local id="${1:-}" base u=""
  dokploy_valid "$id" || die "Dokploy: \"$id\" is not an application id"
  base="$(dokploy_base)" || die "Dokploy: no instance"
  u="$(dokploy_apps 2>/dev/null | jq -r --arg b "$base" --arg i "$id" 'first(.[] | select(.id == $i and .environment != null))
    | "\($b)/dashboard/project/\(.project)/environment/\(.environment)/services/application/\(.id)"')" || u=""
  echo "${u:-$base/dashboard/projects}"
}

dokploy_setup_hint() { echo "deploys dokploy set-url <address of your instance>, then: pbpaste | deploys dokploy set-key"; }

# deploys dokploy set-url <address>: remember the instance (the address only; no secret in the file).
dokploy_cli_set_url() {
  local u="${1:-}" d
  [ -n "$u" ] || die "Usage: deploys dokploy set-url https://dokploy.example.com"
  u="$(DOKPLOY_URL="$u" dokploy_base)" || exit 1
  d="$(dokploy_config_dir)"; mkdir -p "$d"
  (umask 077; jq -n --arg u "$u" '{url:$u}' > "$d/dokploy.json.$$" && mv "$d/dokploy.json.$$" "$d/dokploy.json") || die "Dokploy: could not save the address"
  echo "Dokploy instance: $u"
}

dokploy_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys dokploy set-key"
  key_shape_ok "$key" || die "That does not look like a Dokploy API key"
  ( DOKPLOY_TOKEN="$key"; key_of() { printf '%s' "$DOKPLOY_TOKEN"; }; dokploy_apps >/dev/null ) || die "Dokploy did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$DOKPLOY_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Dokploy token saved and working."
}

dokploy_doctor() {
  local src="missing" ok=false err="" n=null e
  if [ -n "${DOKPLOY_TOKEN:-}" ]; then src="env"
  elif [ -n "${DOKPLOY_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$DOKPLOY_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(dokploy_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"dokploy", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      applications:$n, expiresAt:null, rateLimit:null}'
}
