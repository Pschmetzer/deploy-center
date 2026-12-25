#!/bin/bash
# providers/dokploy.sh — the Dokploy provider for `deploys` (opt-in: deploys providers enable dokploy).
#
# Dokploy builds on your own server, on every push unless an application's "Auto Deploy" is off.
# This provider turns that switch off (application.update autoDeploy) and starts deploys by hand
# (application.deploy). Applications only: Compose stacks and databases are not listed.
#
# Contract (docs/PROVIDERS.md). Phases: queued | building | ready | failed | canceled.
# Written from Dokploy's published openapi.json and server sources (branch canary, December 2026).
#
# Instance: one per setup. DOKPLOY_URL, else "url" in <config>/dokploy.json.
# Token: DOKPLOY_TOKEN (an API key), else the keychain item deploy-center-dokploy. It goes to curl
# on stdin (lib/http.sh), never as an argument.
#
# application.one answers with the application's env and passwords: every read here picks its
# fields in the same pipe, and the full answer is never printed or stored.
#
# State (deploys config folder, mode 0600): dokploy-off.json {applicationId: {offAt}}, the
# applications this tool switched off, so `on` can switch exactly those back on.

DOKPLOY_KEYCHAIN="deploy-center-dokploy"

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _dk_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_dk_h" ] || . "$_dk_h"; unset _dk_h; }

dokploy_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

# The instance, without a trailing slash or /api (both are accepted as input).
dokploy_base() {
  local u="${DOKPLOY_URL:-}" f
  if [ -z "$u" ]; then
    f="$(dokploy_config_dir)/dokploy.json"
    [ -f "$f" ] && u="$(jq -r '.url // empty' "$f" 2>/dev/null)"
  fi
  [ -n "$u" ] || { echo "No Dokploy instance. Set DOKPLOY_URL, or run: deploys dokploy set-url https://dokploy.example.com" >&2; return 1; }
  u="${u%/}"; u="${u%/api}"; u="${u%/}"
  case "$u" in http://*|https://*) ;; *) u="https://$u" ;; esac
  case "$u" in *[[:space:][:cntrl:]\"\'\\]*) echo "Dokploy: that instance URL has a character a URL cannot have" >&2; return 1 ;; esac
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
  [ -n "$k" ] || { echo "No Dokploy token. Create an API key in Dokploy (Settings > Profile > API/CLI Keys), then: pbpaste | deploys dokploy set-key (or set DOKPLOY_TOKEN)" >&2; return 1; }
  case "$k" in *[\"\\]*|*[[:cntrl:]]*) echo "The Dokploy token has a character a token cannot have: set it again (DOKPLOY_TOKEN or deploys dokploy set-key)" >&2; return 1 ;; esac
  printf '%s' "$k"
}

# Whether the key may go to <base>: https, this machine, or plain http allowed on purpose.
dokploy_http_ok() {
  case "$1" in https://*|http://localhost|http://localhost[:/]*|http://127.0.0.1|http://127.0.0.1[:/]*) return 0 ;; esac
  [ "${DEPLOYS_ALLOW_HTTP:-}" = 1 ]
}

# dokploy_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
# A plain http instance is refused unless DEPLOYS_ALLOW_HTTP=1.
dokploy_call() {
  local base k e rc=0 fix="pbpaste | deploys dokploy set-key"
  declare -F http_call >/dev/null || { echo "Dokploy: lib/http.sh is missing" >&2; return 1; }
  base="$(dokploy_base)" || return 1
  dokploy_http_ok "$base" || { echo "Dokploy: $base is plain http, so the token would cross the network unencrypted. Use https (or on purpose: DEPLOYS_ALLOW_HTTP=1)" >&2; return 1; }
  k="$(dokploy_key)" || return 1
  [ -z "${DOKPLOY_TOKEN:-}" ] || fix="check DOKPLOY_TOKEN in the environment"
  e="$(mktemp)"
  # local, not a prefix assignment: a prefix would export the token into curl's and jq's environment.
  local HTTP_AUTH="x-api-key: $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Dokploy" "$1" "$base/api/$2" "${3:-}" ) 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

dokploy_meta() {
  printf '{"id":"dokploy","label":"Dokploy","noun":"application","defaultOn":false,"keyEnv":["DOKPLOY_TOKEN"],"urlEnv":"DOKPLOY_URL","keychain":"%s","onDryRun":true,"caps":{"off":true,"sha":false,"cancel":true,"rollback":true,"logs":true,"preview":false}}\n' "$DOKPLOY_KEYCHAIN"
}

dokploy_ready() {
  command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 \
    && dokploy_base >/dev/null 2>&1 && dokploy_key >/dev/null 2>&1
}

# An id is what Dokploy makes (nanoid): it goes into a query string, so nothing else passes.
dokploy_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# Every application of every project: [{id, name, projectId, environmentId}].
# Current Dokploy nests them under environments; older versions under the project itself.
dokploy_apps() {
  local out
  out="$(dokploy_call GET project.all)" || return 1
  printf '%s' "$out" | jq -ce 'arrays | [.[] | .projectId as $p
      | ((.environments[]? | .environmentId as $e | .applications[]? | {id:.applicationId, name, projectId:$p, environmentId:$e}),
         (.applications[]? | {id:.applicationId, name, projectId:$p, environmentId:null}))]' 2>/dev/null \
    || { echo "Dokploy answered without a project list" >&2; return 1; }
}

# The fields of one application that are used; env, build args and passwords stay behind.
dokploy_app() {
  local out
  out="$(dokploy_call GET "application.one?applicationId=$1")" || return 1
  printf '%s' "$out" | jq -ce 'select(type == "object" and (.applicationId | type) == "string")
      | {applicationId, name, autoDeploy, sourceType, applicationStatus,
         owner, repository, branch, gitlabOwner, gitlabRepository, gitlabPathNamespace, gitlabBranch,
         bitbucketOwner, bitbucketRepository, bitbucketRepositorySlug, bitbucketBranch,
         customGitUrl:(.customGitUrl // null | if . then sub("//[^/@]*@"; "//") else . end), customGitBranch,
         gitlabUrl:(.gitlab.gitlabUrl // null),
         domains:[.domains[]? | {host, https}]}' 2>/dev/null \
    || { echo "Dokploy answered without the application $1" >&2; return 1; }
}

# The deployments of an application, newest first.
dokploy_deployments() {
  local out
  out="$(dokploy_call GET "deployment.all?applicationId=$1")" || return 1
  printf '%s' "$out" | jq -ce 'arrays | map({deploymentId, title, description, status, createdAt, finishedAt, rollbackId})
      | sort_by(.createdAt // "") | reverse' 2>/dev/null \
    || { echo "Dokploy answered without a deployment list for $1" >&2; return 1; }
}

DOKPLOY_JQ='
  '"${JQ_T-}"'
  def phase: if . == "running" then "building" elif . == "done" then "ready"
    elif . == "error" then "failed" elif . == "cancelled" then "canceled" else null end;
  # The commit, where a webhook deployment names it ("Hash: <sha>" or "Commit: <sha>"); a manual one does not.
  def sha: ((.description // "") | (capture("(?i)\\b(hash|commit):\\s*(?<s>[0-9a-f]{7,40})\\b") // {s:null}) | .s);
  def msg: (.title // null) | if . == null or . == "Manual deployment" then null else split("\n")[0] end;
  def gitrepo($u): ($u // "") | if test("github\\.com[:/]") then sub("^.*github\\.com[:/]"; "")
      elif test("gitlab\\.com[:/]") then "gitlab.com/" + sub("^.*gitlab\\.com[:/]"; "")
      elif test("bitbucket\\.org[:/]") then "bitbucket.org/" + sub("^.*bitbucket\\.org[:/]"; "")
      else "" end | sub("/$"; "") | sub("\\.git$"; "") | if . == "" then null else . end;
  def repo_of:
    if .sourceType == "github" then (if .owner and .repository then "\(.owner)/\(.repository)" else null end)
    elif .sourceType == "gitlab" then
      ((.gitlabPathNamespace // (if .gitlabOwner and .gitlabRepository then "\(.gitlabOwner)/\(.gitlabRepository)" else null end))
       as $p | if $p then ((.gitlabUrl // "https://gitlab.com") | sub("^https?://"; "") | sub("/.*$"; "")) + "/" + $p else null end)
    elif .sourceType == "bitbucket" then
      ((.bitbucketRepositorySlug // .bitbucketRepository) as $r
       | if .bitbucketOwner and $r then "bitbucket.org/\(.bitbucketOwner)/\($r)" else null end)
    elif .sourceType == "git" then gitrepo(.customGitUrl)
    else null end;
  def branch_of: if .sourceType == "github" then .branch elif .sourceType == "gitlab" then .gitlabBranch
    elif .sourceType == "bitbucket" then .bitbucketBranch elif .sourceType == "git" then .customGitBranch else null end;
'

dokploy_has() {
  local n="$1" l ids
  case "$n" in ''|*[[:cntrl:]]*) return 1 ;; esac
  l="$(dokploy_apps)" || return 2
  ids="$(printf '%s' "$l" | jq -r --arg n "$n" '.[] | select(.id == $n or .name == $n) | .id')"
  [ -n "$ids" ] || return 1
  [ "$(printf '%s\n' "$ids" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Dokploy applications are named \"$n\"; use the id: $(printf '%s' "$ids" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$ids"
}

# dokploy_row <list entry> <base>: one row of the list.
dokploy_row() {
  local entry="$1" base="$2" id app d err=""
  id="$(printf '%s' "$entry" | jq -r '.id')"
  if ! app="$(dokploy_app "$id" 2>&1)"; then err="$app"; app='{}'; fi
  if ! d="$(dokploy_deployments "$id" 2>&1)"; then err="${err:-$d}"; d='[]'; fi
  d="$(printf '%s' "$d" | jq -c '[.[0], (first(.[] | select(.status == "done")) // null)]')"
  printf '%s\n%s\n%s\n' "$entry" "$app" "$d" | jq -nc --arg err "$err" --arg base "$base" "$DOKPLOY_JQ"'
    input as $e | input as $a | input as $d
    | ($d[0]) as $new | ($d[1]) as $live | ($a | repo_of) as $repo
    | ([$a.domains[]? | select(.host != null and .host != "")][0]) as $dom
    | {name:($a.name // $e.name), id:$e.id,
       auto:(if $a.sourceType == null then null elif ($a.sourceType | . == "docker" or . == "drop") then false else ($a.autoDeploy == true) end),
       deployable:($err == ""), paused:false,
       repo:$repo, ref:($a | branch_of), domain:($dom.host // null),
       url:(if $dom then (if $dom.https then "https://" else "http://" end) + $dom.host else null end),
       dashboardUrl:(if $e.environmentId then "\($base)/dashboard/project/\($e.projectId)/environment/\($e.environmentId)/services/application/\($e.id)" else $base + "/dashboard/projects" end),
       lastAt:(($new.createdAt // null) | t), liveAt:(($live.finishedAt // $live.createdAt // null) | t),
       lastState:($new.status // null), lastSha:(if $live then ($live | sha) else null end),
       lastMsg:(if $live then ($live | msg) else null end),
       fetchError:(if $err == "" then null else $err end), phase:(($new.status // null) | phase),
       latestId:($new.deploymentId // null)}'
}

dokploy_json() {
  local apps base tmpd lim n=0 entry rows pids=()
  base="$(dokploy_base)" || die "Dokploy: no instance configured"
  local _DOKPLOY_KEY=""; _DOKPLOY_KEY="$(dokploy_key)" || die "Could not list Dokploy applications"
  apps="$(dokploy_apps)" || die "Could not list Dokploy applications"
  # Two reads per application, four applications at a time (DEPLOYS_PARALLEL), a file each.
  tmpd="$(mktemp -d)"; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    n=$((n + 1))
    dokploy_row "$entry" "$base" > "$tmpd/$n" &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -c '.[]')
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$rows" | jq -s -c 'sort_by(.name | ascii_downcase)'
}

# ---------- auto-deploy ----------

dokploy_off_edit() {
  local f tmp lk="" rc=0; f="$(dokploy_config_dir)/dokploy-off.json"; mkdir -p "$(dokploy_config_dir)"
  [ -s "$f" ] || (umask 077; echo '{}' > "$f")
  if declare -F file_lock >/dev/null && file_lock "$f" 60; then lk=1; fi
  tmp="$(umask 077; mktemp "$f.XXXXXX")"
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; rc=1; }
  [ -z "$lk" ] || file_unlock "$f"
  return "$rc"
}

dokploy_off_one() {
  local id a
  id="$(dokploy_has "$1")" || die "Dokploy application $1 not found"
  a="$(dokploy_app "$id")" || die "Dokploy: could not read $1"
  if [ "$(printf '%s' "$a" | jq -r '.autoDeploy == true')" != true ]; then echo "Dokploy: $1 had auto-deploy off already."; return 0; fi
  dokploy_call POST application.update "$(jq -nc --arg i "$id" '{applicationId:$i, autoDeploy:false}')" >/dev/null \
    || die "Dokploy: could not change $1"
  dokploy_off_edit --arg i "$id" --argjson t "$(date +%s)" '.[$i] = {offAt:$t}' \
    || echo "Dokploy: dokploy-off.json could not be written; switch $1 back on by hand if needed" >&2
  echo "Dokploy: auto-deploy of $1 is off."
}
dokploy_off() {
  if [ "${1:-}" = --all ]; then
    local ids i bad=0
    ids="$(dokploy_apps | jq -r '.[].id')" || die "Dokploy: could not list the applications"
    for i in $ids; do ( dokploy_off_one "$i" ) || bad=$((bad + 1)); done
    [ "$bad" = 0 ] || die "$bad Dokploy applications could not be switched off (see above); the others are done"
    echo "Done. No Dokploy application deploys on push any more."
    return 0
  fi
  dokploy_off_one "${1:-}"
}

# dokploy_on <id|name>|--all [--dry-run] [--json]: --all switches on what `off` switched off.
dokploy_on() {
  local target="" dry=0 js=0 x id ids a name on rec items='[]' bad=0
  for x in "$@"; do case "$x" in --dry-run) dry=1 ;; --json) js=1 ;; "") ;; *) target="$x" ;; esac; done
  [ -n "$target" ] || die "Usage: deploys dokploy autodeploy-on <application>|--all [--dry-run]"
  if [ "$target" = --all ]; then
    ids="$(jq -r 'keys[]' "$(dokploy_config_dir)/dokploy-off.json" 2>/dev/null)" || ids=""
  else ids="$(dokploy_has "$target")" || die "Dokploy application $target not found"; fi
  [ -n "$ids" ] || { [ "$dry" = 1 ] || { echo "Dokploy: nothing to switch back on (this tool has switched nothing off)."; return 0; }; }
  for id in $ids; do
    dokploy_valid "$id" || continue
    if ! a="$(dokploy_app "$id")"; then
      bad=$((bad + 1)); items="$(printf '%s' "$items" | jq -c --arg i "$id" '. + [{name:$i, id:$i, action:"skip", reason:"could not be read"}]')"; continue
    fi
    name="$(printf '%s' "$a" | jq -r '.name')"
    on="$(printf '%s' "$a" | jq -r '.autoDeploy == true')"
    if [ "$on" = true ]; then
      rec='{"action":"already","reason":"auto-deploy is on"}'
      [ "$dry" = 1 ] || dokploy_off_edit --arg i "$id" 'del(.[$i])' || true
    else
      rec='{"action":"on","reason":"auto-deploy is off"}'
      if [ "$dry" = 0 ]; then
        if dokploy_call POST application.update "$(jq -nc --arg i "$id" '{applicationId:$i, autoDeploy:true}')" >/dev/null; then
          dokploy_off_edit --arg i "$id" 'del(.[$i])' || echo "Dokploy: dokploy-off.json could not be updated" >&2
        else bad=$((bad + 1)); rec='{"action":"skip","reason":"Dokploy refused the change"}'; fi
      fi
    fi
    items="$(printf '%s' "$items" | jq -c --arg n "$name" --arg i "$id" --argjson r "$rec" '. + [{name:$n, id:$i} + $r]')"
  done
  if [ "$js" = 1 ]; then
    printf '%s' "$items" | jq -c --argjson d "$([ "$dry" = 1 ] && echo true || echo false)" \
      '{provider:"dokploy", dryRun:$d, items:., on:(map(select(.action == "on")) | length), skipped:(map(select(.action == "skip")) | length)}'
  else
    printf '%s' "$items" | jq -r --arg d "$dry" '.[] | "Dokploy: \(.name): "
      + (if .action == "on" then (if $d == "1" then "would switch auto-deploy on" else "auto-deploy is back on" end)
         elif .action == "already" then "auto-deploy is on already" else "skipped, \(.reason)" end)'
  fi
  [ "$bad" = 0 ] || return 1
}
dokploy_cli_on() { dokploy_on "$@"; }

# ---------- deploys ----------

# application.deploy answers with nothing, so the new deployment is looked up: the newest one that
# was not there before. Queued behind another build, it has no record yet: then the state is
# "queued" and the id is "latest", which status reads as the newest deployment.
dokploy_deploy_json() {
  local id="${1:-}" lock="" before new="" n=0 max
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Dokploy cannot deploy a preview from here" ;;
      --sha) die "Dokploy cannot deploy a given commit from here: it builds the head of the branch" ;;
      --no-cache) die "Dokploy cannot build without a cache from here (the setting is per application, in Dokploy)" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <application id>" ;;
    esac; shift
  done
  dokploy_valid "$id" || die "Dokploy: \"$id\" is not an application id"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "dokploy-$id")" || exit 1; fi
  before="$(dokploy_deployments "$id")" || { rm -f "$lock"; die "Dokploy: could not read the deployments of $id"; }
  if ! start_post dokploy_call POST application.deploy "$(jq -nc --arg i "$id" '{applicationId:$i, title:"Manual deployment"}')" >/dev/null; then
    start_unlock "$lock"; die "Dokploy: starting a deploy of $id failed"
  fi
  max="${DEPLOYS_DOKPLOY_POLLS:-5}"; case "$max" in ''|*[!0-9]*) max=5 ;; esac
  while [ "$n" -lt "$max" ]; do
    new="$(dokploy_deployments "$id" 2>/dev/null | jq -r --argjson b "$before" 'first(.[] | .deploymentId | select(. as $i | $b | all(.deploymentId != $i))) // empty')" || new=""
    [ -z "$new" ] || break
    n=$((n + 1)); [ "$n" -ge "$max" ] || sleep 2
  done
  jq -nc --arg i "$new" '{id:(if $i == "" then "latest" else $i end), url:null,
    state:(if $i == "" then "queued" else "running" end), phase:(if $i == "" then "queued" else "building" end)}'
}

# One TSV line of one deployment (or "none").
dokploy_tsv() { jq -r "$DOKPLOY_JQ"'if . == null then "none\t\tnone" else "\(.deploymentId)\t\(.status | phase)\t\(.status)" end'; }

dokploy_status() {
  local a="${1:-}" d="${2:-}" l one
  dokploy_valid "$a" && dokploy_valid "$d" || die "Usage: status <application id> <deployment id>"
  l="$(dokploy_deployments "$a")" || die "Dokploy: could not read the deployments of $a"
  # "latest": what deploy_json answers when the deployment had no record yet.
  one="$(printf '%s' "$l" | jq -c --arg d "$d" 'if $d == "latest" then .[0] // null else first(.[] | select(.deploymentId == $d)) // null end')"
  [ "$one" != null ] || die "Dokploy: no deployment $d of $a (only the newest ten are kept)"
  printf '%s\n' "$one" | dokploy_tsv
}

dokploy_latest() {
  dokploy_valid "${1:-}" || die "Dokploy: \"${1:-}\" is not an application id"
  local l
  l="$(dokploy_deployments "$1")" || die "Dokploy: could not read the deployments of $1"
  printf '%s' "$l" | jq -c '.[0] // null' | dokploy_tsv
}

dokploy_cancel() {
  local a="${1:-}" d="${2:-}" l st
  dokploy_valid "$a" && { [ -z "$d" ] || dokploy_valid "$d"; } || die "Usage: cancel <application> [<deployment id>]"
  l="$(dokploy_deployments "$a")" || die "Dokploy: could not read the deployments of $a"
  [ -n "$d" ] && [ "$d" != latest ] || d="$(printf '%s' "$l" | jq -r 'first(.[] | select(.status == "running") | .deploymentId) // empty')"
  [ -n "$d" ] || die "Dokploy: nothing is building for $a"
  st="$(printf '%s' "$l" | jq -r --arg d "$d" 'first(.[] | select(.deploymentId == $d) | .status) // empty')"
  [ "$st" = running ] || die "Dokploy: deployment $d is not building"
  dokploy_call POST deployment.killProcess "$(jq -nc --arg d "$d" '{deploymentId:$d}')" >/dev/null || die "Dokploy: could not cancel $d"
  jq -nc --arg i "$d" '{id:$i, state:"cancelled", phase:"canceled"}'
}

# The deploy before the live one that Dokploy kept an image of (application setting "Rollback").
dokploy_rollback_target() {
  local id="${1:-}" want="${2:-}" l out
  dokploy_valid "$id" && { [ -z "$want" ] || dokploy_valid "$want"; } || die "Usage: rollback <application> [<deployment id>]"
  l="$(dokploy_deployments "$id")" || die "Dokploy: could not read the deployments of $id"
  out="$(printf '%s' "$l" | jq -c --arg w "$want" "$DOKPLOY_JQ"'[.[] | select(.status == "done")] as $ok
    | (first($ok[] | select(.rollbackId != null and (if $w == "" then .deploymentId != $ok[0].deploymentId else .deploymentId == $w end))) // null) as $t
    | if $t == null then empty else {id:$t.rollbackId, sha:($t | sha), createdAt:($t.createdAt | t), wasLive:true, liveId:$ok[0].deploymentId} end')"
  [ -n "$out" ] || die "Dokploy: no earlier deployment to go back to. Turn on \"Rollback\" for the application in Dokploy; it keeps images from then on"
  printf '%s\n' "$out"
}

dokploy_rollback() {
  local id="${1:-}" t r lock=""
  dokploy_valid "$id" || die "Dokploy: \"$id\" is not an application id"
  t="$(dokploy_rollback_target "$id" "${2:-}")" || exit 1
  r="$(printf '%s' "$t" | jq -r '.id')"
  dokploy_valid "$r" || die "Dokploy: odd rollback id"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "dokploy-$id")" || exit 1; fi
  if ! start_post dokploy_call POST rollback.rollback "$(jq -nc --arg r "$r" '{rollbackId:$r}')" >/dev/null; then
    start_unlock "$lock"; die "Dokploy: the rollback of $id failed"
  fi
  jq -nc --arg i "$r" '{id:$i, state:"rolled back", phase:"ready"}'
}

# dokploy_logs <application id> [lines] [deployment id]: the end of a build log.
dokploy_logs() {
  local a="${1:-}" n="${2:-200}" d="${3:-}" l out
  dokploy_valid "$a" || die "Dokploy: \"$a\" is not an application id"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  [ "$n" -le 10000 ] || n=10000
  if [ -z "$d" ] || [ "$d" = latest ]; then
    l="$(dokploy_deployments "$a")" || die "Dokploy: could not read the deployments of $a"
    d="$(printf '%s' "$l" | jq -r '.[0].deploymentId // empty')"
    [ -n "$d" ] || die "Dokploy: $a has no deployments yet"
  fi
  dokploy_valid "$d" || die "Dokploy: \"$d\" is not a deployment id"
  out="$(dokploy_call GET "deployment.readLogs?deploymentId=$d&tail=$n")" || die "Dokploy: could not read the log of $d"
  # A JSON string. No control characters from the log reach the terminal.
  printf '%s' "$out" | jq -er 'strings | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")' 2>/dev/null || die "Dokploy answered without a log"
}

dokploy_history() {
  local n="${2:-20}" l
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  dokploy_valid "${1:-}" || die "Dokploy: \"${1:-}\" is not an application id"
  l="$(dokploy_deployments "$1")" || die "Dokploy: could not read the deployments of $1"
  printf '%s' "$l" | jq -r --argjson n "$n" "$DOKPLOY_JQ"'.[:$n][] | [(.createdAt | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"),
      ((sha // "") | .[0:7]), (if .title == "Manual deployment" then "manual" else null end),
      ((.createdAt | t) as $x | (.finishedAt | t) as $y | if $x and $y then "\($y - $x)s" else null end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

dokploy_url() {
  local id="${1:-}" base a
  dokploy_valid "$id" || die "Dokploy: \"$id\" is not an application id"
  base="$(dokploy_base)" || die "Dokploy: no instance configured"
  if [ "${2:-}" != --dashboard ]; then
    a="$(dokploy_app "$id")" || die "Dokploy: could not read $id"
    a="$(printf '%s' "$a" | jq -r 'first(.domains[] | select(.host != null and .host != "") | (if .https then "https://" else "http://" end) + .host) // empty')"
    [ -z "$a" ] || { echo "$a"; return 0; }
  fi
  echo "$base/dashboard/projects"
}

# ---------- setup ----------

dokploy_setup_hint() { echo "deploys dokploy set-url https://dokploy.example.com, then: pbpaste | deploys dokploy set-key"; }

# dokploy_cli_set_url <url>: written only after a Dokploy answered there.
dokploy_cli_set_url() {
  local u="${1:-}" d f tmp
  [ -n "$u" ] && [ $# = 1 ] || die "Usage: deploys dokploy set-url https://dokploy.example.com"
  u="$(DOKPLOY_URL="$u" dokploy_base)" || die "That is not a URL"
  dokploy_http_ok "$u" || die "$u is plain http: the token would cross the network unencrypted. Use https (or on purpose: DEPLOYS_ALLOW_HTTP=1)"
  curl -sS --connect-timeout 10 --max-time 20 "$u/api/settings.health" >/dev/null 2>&1 \
    || die "Nothing answered at $u/api/settings.health; nothing was saved"
  d="$(dokploy_config_dir)"; f="$d/dokploy.json"; mkdir -p "$d"
  [ -s "$f" ] || echo '{}' > "$f"
  tmp="$(mktemp "$f.XXXXXX")"
  jq --arg u "$u" '.url = $u' "$f" > "$tmp" 2>/dev/null || { rm -f "$tmp"; die "$f is not valid JSON; nothing was saved"; }
  mv "$tmp" "$f"
  echo "Dokploy instance set to $u"
}

dokploy_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys dokploy set-key"
  key_shape_ok "$key" || die "That does not look like a Dokploy token"
  dokploy_base >/dev/null || die "Set the instance first: deploys dokploy set-url https://dokploy.example.com"
  ( DOKPLOY_TOKEN="$key"; key_of() { printf '%s' "$DOKPLOY_TOKEN"; }; dokploy_apps >/dev/null ) \
    || die "Dokploy did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$DOKPLOY_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Dokploy token saved and working."
}

dokploy_doctor() {
  local src="missing" ok=false err="" n=null e base
  base="$(dokploy_base 2>/dev/null)" || base=""
  if [ -n "${DOKPLOY_TOKEN:-}" ]; then src="env"
  elif [ -n "${DOKPLOY_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$DOKPLOY_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ -n "$base" ] && [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(dokploy_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --arg base "$base" \
    '{provider:"dokploy", url:(if $base == "" then null else $base end), key:$src, keyOk:$ok,
      error:(if $err == "" then null else $err end), apps:$n, expiresAt:null, rateLimit:null}'
}
