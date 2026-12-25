#!/bin/bash
# providers/sevalla.sh — the Sevalla provider for `deploys` (opt-in: deploys providers enable sevalla).
# Kinsta's application hosting is Sevalla now, so this covers both.
#
# Sevalla builds on every push while an application's "Automatic deployment" is on. This provider
# turns that switch off (PATCH /applications/{id} auto_deploy) and starts deploys by hand
# (POST /applications/{id}/deployments, with a commit if asked). Applications only: static sites,
# databases and preview apps are not listed.
#
# Contract (docs/PROVIDERS.md). Phases: queued | building | ready | failed | canceled.
# Written from the v3 openapi.json in Sevalla's Terraform provider and their CLI (December 2026).
#
# Token: SEVALLA_API_TOKEN, else the keychain item deploy-center-sevalla. It goes to curl on stdin
# (lib/http.sh), never as an argument.
#
# State (deploys config folder, mode 0600): sevalla-off.json {applicationId: {offAt}}, the
# applications this tool switched off, so `on` can switch exactly those back on.

SEVALLA_KEYCHAIN="deploy-center-sevalla"

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _sv_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_sv_h" ] || . "$_sv_h"; unset _sv_h; }

sevalla_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

sevalla_key() {
  local k=""
  # Read once per list (sevalla_json): its parallel reads must not each ask the keychain.
  if [ -n "${_SEVALLA_KEY:-}" ]; then printf '%s' "$_SEVALLA_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of sevalla)" || k=""
  elif [ -n "${SEVALLA_API_TOKEN:-}" ]; then k="$SEVALLA_API_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$SEVALLA_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Sevalla token. Create an API key in Sevalla, then: pbpaste | deploys sevalla set-key (or set SEVALLA_API_TOKEN)" >&2; return 1; }
  case "$k" in *[\"\\]*|*[[:cntrl:]]*) echo "The Sevalla token has a character a token cannot have: set it again (SEVALLA_API_TOKEN or deploys sevalla set-key)" >&2; return 1 ;; esac
  printf '%s' "$k"
}

# sevalla_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
sevalla_call() {
  local base="${SEVALLA_API:-https://api.sevalla.com/v3}" k e rc=0 fix="pbpaste | deploys sevalla set-key"
  declare -F http_call >/dev/null || { echo "Sevalla: lib/http.sh is missing" >&2; return 1; }
  case "$base" in https://*) ;; *) echo "Sevalla: SEVALLA_API must be an https URL" >&2; return 1 ;; esac
  k="$(sevalla_key)" || return 1
  [ -z "${SEVALLA_API_TOKEN:-}" ] || fix="check SEVALLA_API_TOKEN in the environment"
  e="$(mktemp)"
  # local, not a prefix assignment: a prefix would export the token into curl's and jq's environment.
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Sevalla" "$1" "${base%/}/$2" "${3:-}" ) 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

sevalla_meta() {
  printf '{"id":"sevalla","label":"Sevalla","noun":"application","defaultOn":false,"keyEnv":["SEVALLA_API_TOKEN"],"keychain":"%s","runtimeLogs":true,"onDryRun":true,"caps":{"off":true,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":false}}\n' "$SEVALLA_KEYCHAIN"
}

sevalla_ready() {
  command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && sevalla_key >/dev/null 2>&1
}

# Sevalla's ids are UUIDs; they go into a path, so nothing but their characters passes.
sevalla_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# Every application (preview apps left out): [{id, name, source}]. 100 a page.
sevalla_apps() {
  local out all='[]' off=0 total=0 n
  while :; do
    out="$(sevalla_call GET "applications?limit=100&offset=$off")" || return 1
    printf '%s' "$out" | jq -e '(.data | type) == "array"' >/dev/null 2>&1 || { echo "Sevalla answered without an application list" >&2; return 1; }
    all="$(printf '%s\n%s\n' "$all" "$out" | jq -s -c '.[0] + [.[1].data[] | select(.type != "previewApp") | {id, name:(.display_name // .name), source}]')"
    n="$(printf '%s' "$out" | jq '.data | length')"; total="$(printf '%s' "$out" | jq '.total // 0')"
    off=$((off + n))
    [ "$n" -gt 0 ] && [ "$off" -lt "$total" ] || break
    [ "$off" -lt 2000 ] || { echo "Sevalla: more than 2000 applications; only the first 2000 are listed" >&2; break; }
  done
  printf '%s\n' "$all"
}

# The fields of one application that are used.
sevalla_app() {
  local out
  out="$(sevalla_call GET "applications/$1")" || return 1
  printf '%s' "$out" | jq -ce 'select(type == "object" and (.id | type) == "string")
      | {id, name:(.display_name // .name), source, auto_deploy, default_branch, git_type, is_suspended,
         repo_url:(.repo_url // null | if . then sub("//[^/@]*@"; "//") else . end)}' 2>/dev/null \
    || { echo "Sevalla answered without the application $1" >&2; return 1; }
}

# The newest 25 deployments of an application, newest first.
sevalla_deployments() {
  local out
  out="$(sevalla_call GET "applications/$1/deployments?limit=25")" || return 1
  printf '%s' "$out" | jq -ce '.data | arrays | map({id, status, commit_sha, commit_message, branch, type, created_at, started_at, finished_at})
      | sort_by(.created_at // "") | reverse' 2>/dev/null \
    || { echo "Sevalla answered without a deployment list for $1" >&2; return 1; }
}

# The domain to open: the primary one, else the enabled system domain. A failed read is no domain.
sevalla_domain() {
  local out
  out="$(sevalla_call GET "applications/$1/domains?limit=100" 2>/dev/null)" || return 0
  printf '%s' "$out" | jq -r 'first((.data[]? | select(.is_primary and .is_enabled)), (.data[]? | select(.type == "SYSTEM" and .is_enabled))).name // empty
      | select(test("^[A-Za-z0-9.-]+$"))' 2>/dev/null
}

SEVALLA_JQ='
  '"${JQ_T-}"'
  def phase: if . == "waiting" then "queued" elif . == "inProgress" then "building" elif . == "success" then "ready"
    elif . == "failed" then "failed" elif . == "cancelled" or . == "skipped" then "canceled" else null end;
  def msg: (.commit_message // null) | if . == null or . == "" then null else split("\n")[0] end;
  def repo_of: (.repo_url // "") as $u | .git_type as $g
    | ($u | sub("^(https?|ssh)://"; "") | sub("^git@"; "") | sub("/$"; "") | sub("\\.git$"; "")) as $p
    | if $p == "" then null
      elif $p | test("^github\\.com[:/]") then $p | sub("^github\\.com[:/]"; "")
      elif $p | test("^(gitlab\\.com|bitbucket\\.org)[:/]") then $p | sub(":"; "/")
      elif ($p | test("^[^/:.]+/[^:]+$")) then (if $g == "gitlab" then "gitlab.com/" + $p elif $g == "bitbucket" then "bitbucket.org/" + $p else $p end)
      else null end;
'

sevalla_has() {
  local n="$1" l ids
  case "$n" in ''|*[[:cntrl:]]*) return 1 ;; esac
  l="$(sevalla_apps)" || return 2
  ids="$(printf '%s' "$l" | jq -r --arg n "$n" '.[] | select(.id == $n or .name == $n) | .id')"
  [ -n "$ids" ] || return 1
  [ "$(printf '%s\n' "$ids" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Sevalla applications are named \"$n\"; use the id: $(printf '%s' "$ids" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$ids"
}

# sevalla_row <list entry>: one row of the list.
sevalla_row() {
  local entry="$1" id app d dom="" err=""
  id="$(printf '%s' "$entry" | jq -r '.id')"
  sevalla_valid "$id" || return 0
  if ! app="$(sevalla_app "$id" 2>&1)"; then err="$app"; app='{}'; fi
  if ! d="$(sevalla_deployments "$id" 2>&1)"; then err="${err:-$d}"; d='[]'; fi
  [ -n "$err" ] || dom="$(sevalla_domain "$id")"
  d="$(printf '%s' "$d" | jq -c '[.[0], (first(.[] | select(.status == "success")) // null)]')"
  printf '%s\n%s\n%s\n' "$entry" "$app" "$d" | jq -nc --arg err "$err" --arg dom "$dom" "$SEVALLA_JQ"'
    input as $e | input as $a | input as $d
    | ($d[0]) as $new | ($d[1]) as $live
    | {name:($a.name // $e.name), id:$e.id,
       auto:(if $a.source == null then null elif $a.source != "privateGit" then false else ($a.auto_deploy == true) end),
       deployable:($err == ""), paused:($a.is_suspended == true),
       repo:($a | repo_of), ref:($a.default_branch // null), domain:(if $dom == "" then null else $dom end),
       url:(if $dom == "" then null else "https://" + $dom end), dashboardUrl:"https://app.sevalla.com",
       lastAt:(($new.created_at // null) | t), liveAt:(($live.finished_at // $live.created_at // null) | t),
       lastState:($new.status // null), lastSha:($live.commit_sha // null),
       lastMsg:(if $live then ($live | msg) else null end),
       fetchError:(if $err == "" then null else $err end), phase:(($new.status // null) | phase),
       latestId:($new.id // null)}'
}

sevalla_json() {
  local apps tmpd lim n=0 entry rows pids=()
  local _SEVALLA_KEY=""; _SEVALLA_KEY="$(sevalla_key)" || die "Could not list Sevalla applications"
  apps="$(sevalla_apps)" || die "Could not list Sevalla applications"
  # Three reads per application, four applications at a time (DEPLOYS_PARALLEL), a file each.
  tmpd="$(mktemp -d)"; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    n=$((n + 1))
    sevalla_row "$entry" > "$tmpd/$n" &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -c '.[]')
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$rows" | jq -s -c 'sort_by(.name | ascii_downcase)'
}

# ---------- auto-deploy ----------

sevalla_off_edit() {
  local f tmp lk="" rc=0; f="$(sevalla_config_dir)/sevalla-off.json"; mkdir -p "$(sevalla_config_dir)"
  [ -s "$f" ] || (umask 077; echo '{}' > "$f")
  if declare -F file_lock >/dev/null && file_lock "$f" 60; then lk=1; fi
  tmp="$(umask 077; mktemp "$f.XXXXXX")"
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; rc=1; }
  [ -z "$lk" ] || file_unlock "$f"
  return "$rc"
}

sevalla_off_one() {
  local id a
  id="$(sevalla_has "$1")" || die "Sevalla application $1 not found"
  a="$(sevalla_app "$id")" || die "Sevalla: could not read $1"
  if [ "$(printf '%s' "$a" | jq -r '.auto_deploy == true')" != true ]; then echo "Sevalla: $1 had auto-deploy off already."; return 0; fi
  sevalla_call PATCH "applications/$id" '{"auto_deploy":false}' >/dev/null \
    || die "Sevalla: could not change $1"
  sevalla_off_edit --arg i "$id" --argjson t "$(date +%s)" '.[$i] = {offAt:$t}' \
    || echo "Sevalla: sevalla-off.json could not be written; switch $1 back on by hand if needed" >&2
  echo "Sevalla: auto-deploy of $1 is off."
}
sevalla_off() {
  if [ "${1:-}" = --all ]; then
    local ids i bad=0
    ids="$(sevalla_apps | jq -r '.[].id')" || die "Sevalla: could not list the applications"
    for i in $ids; do ( sevalla_off_one "$i" ) || bad=$((bad + 1)); done
    [ "$bad" = 0 ] || die "$bad Sevalla applications could not be switched off (see above); the others are done"
    echo "Done. No Sevalla application deploys on push any more."
    return 0
  fi
  sevalla_off_one "${1:-}"
}

# sevalla_on <id|name>|--all [--dry-run] [--json]: --all switches on what `off` switched off.
sevalla_on() {
  local target="" dry=0 js=0 x id ids a name on rec items='[]' bad=0
  for x in "$@"; do case "$x" in --dry-run) dry=1 ;; --json) js=1 ;; "") ;; *) target="$x" ;; esac; done
  [ -n "$target" ] || die "Usage: deploys sevalla autodeploy-on <application>|--all [--dry-run]"
  if [ "$target" = --all ]; then
    ids="$(jq -r 'keys[]' "$(sevalla_config_dir)/sevalla-off.json" 2>/dev/null)" || ids=""
  else ids="$(sevalla_has "$target")" || die "Sevalla application $target not found"; fi
  [ -n "$ids" ] || { [ "$dry" = 1 ] || { echo "Sevalla: nothing to switch back on (this tool has switched nothing off)."; return 0; }; }
  for id in $ids; do
    sevalla_valid "$id" || continue
    if ! a="$(sevalla_app "$id")"; then
      bad=$((bad + 1)); items="$(printf '%s' "$items" | jq -c --arg i "$id" '. + [{name:$i, id:$i, action:"skip", reason:"could not be read"}]')"; continue
    fi
    name="$(printf '%s' "$a" | jq -r '.name')"
    on="$(printf '%s' "$a" | jq -r '.auto_deploy == true')"
    if [ "$on" = true ]; then
      rec='{"action":"already","reason":"auto-deploy is on"}'
      [ "$dry" = 1 ] || sevalla_off_edit --arg i "$id" 'del(.[$i])' || true
    else
      rec='{"action":"on","reason":"auto-deploy is off"}'
      if [ "$dry" = 0 ]; then
        if sevalla_call PATCH "applications/$id" '{"auto_deploy":true}' >/dev/null; then
          sevalla_off_edit --arg i "$id" 'del(.[$i])' || echo "Sevalla: sevalla-off.json could not be updated" >&2
        else bad=$((bad + 1)); rec='{"action":"skip","reason":"Sevalla refused the change"}'; fi
      fi
    fi
    items="$(printf '%s' "$items" | jq -c --arg n "$name" --arg i "$id" --argjson r "$rec" '. + [{name:$n, id:$i} + $r]')"
  done
  if [ "$js" = 1 ]; then
    printf '%s' "$items" | jq -c --argjson d "$([ "$dry" = 1 ] && echo true || echo false)" \
      '{provider:"sevalla", dryRun:$d, items:., on:(map(select(.action == "on")) | length), skipped:(map(select(.action == "skip")) | length)}'
  else
    printf '%s' "$items" | jq -r --arg d "$dry" '.[] | "Sevalla: \(.name): "
      + (if .action == "on" then (if $d == "1" then "would switch auto-deploy on" else "auto-deploy is back on" end)
         elif .action == "already" then "auto-deploy is on already" else "skipped, \(.reason)" end)'
  fi
  [ "$bad" = 0 ] || return 1
}
sevalla_cli_on() { sevalla_on "$@"; }

# ---------- deploys ----------

# deploy-json <id> [--sha S] [--no-cache]: the head of the default branch, or that commit.
sevalla_deploy_json() {
  local id="${1:-}" sha="" nocache=false lock="" out
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Sevalla cannot deploy a preview from here" ;;
      --no-cache) nocache=true ;;
      --sha) shift; sha="${1:-}"; [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "Sevalla needs the full 40-character commit id after --sha" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <application id> [--sha S] [--no-cache]" ;;
    esac; shift
  done
  sevalla_valid "$id" || die "Sevalla: \"$id\" is not an application id"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "sevalla-$id")" || exit 1; fi
  # Read first: a key or an id that is refused ends here, before anything could start.
  sevalla_app "$id" >/dev/null || { rm -f "$lock"; die "Sevalla: could not read $id"; }
  if ! out="$(start_post sevalla_call POST "applications/$id/deployments" "$(jq -nc --arg s "$sha" --argjson c "$nocache" \
      '(if $s == "" then {} else {commit_sha:$s} end) + (if $c then {skip_build_cache:true} else {} end)')")"; then
    start_unlock "$lock"; die "Sevalla: starting a deploy of $id failed"
  fi
  printf '%s' "$out" | jq -ce "$SEVALLA_JQ"'select(.id) | {id, url:null, state:(.status // "waiting"), phase:((.status // "waiting") | phase)}' 2>/dev/null \
    || die "Sevalla answered without a deployment; look at the list before starting another"
}

# One TSV line of one deployment (or "none").
sevalla_tsv() { jq -r "$SEVALLA_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase)\t\(.status)" end'; }

sevalla_status() {
  local a="${1:-}" d="${2:-}" one
  sevalla_valid "$a" && sevalla_valid "$d" || die "Usage: status <application id> <deployment id>"
  one="$(sevalla_call GET "applications/$a/deployments/$d")" || die "Sevalla: could not read deployment $d of $a"
  printf '%s' "$one" | jq -ce 'select(.id)' >/dev/null 2>&1 || die "Sevalla answered without deployment $d"
  printf '%s\n' "$one" | sevalla_tsv
}

sevalla_latest() {
  sevalla_valid "${1:-}" || die "Sevalla: \"${1:-}\" is not an application id"
  local l
  l="$(sevalla_deployments "$1")" || die "Sevalla: could not read the deployments of $1"
  printf '%s' "$l" | jq -c '.[0] // null' | sevalla_tsv
}

sevalla_cancel() {
  local a="${1:-}" d="${2:-}" l st
  sevalla_valid "$a" && { [ -z "$d" ] || sevalla_valid "$d"; } || die "Usage: cancel <application> [<deployment id>]"
  l="$(sevalla_deployments "$a")" || die "Sevalla: could not read the deployments of $a"
  [ -n "$d" ] || d="$(printf '%s' "$l" | jq -r 'first(.[] | select(.status == "waiting" or .status == "inProgress") | .id) // empty')"
  [ -n "$d" ] || die "Sevalla: nothing is building for $a"
  st="$(printf '%s' "$l" | jq -r --arg d "$d" 'first(.[] | select(.id == $d) | .status) // empty')"
  case "$st" in waiting|inProgress) ;; *) die "Sevalla: deployment $d is not building" ;; esac
  sevalla_call POST "applications/$a/deployments/$d/cancel" >/dev/null || die "Sevalla: could not cancel $d"
  jq -nc --arg i "$d" '{id:$i, state:"cancelled", phase:"canceled"}'
}

# Sevalla picks the target itself: the newest successful deployment of a different commit.
sevalla_rollback_target() {
  local id="${1:-}" want="${2:-}" l out
  sevalla_valid "$id" && { [ -z "$want" ] || sevalla_valid "$want"; } || die "Usage: rollback <application> [<deployment id>]"
  l="$(sevalla_deployments "$id")" || die "Sevalla: could not read the deployments of $id"
  out="$(printf '%s' "$l" | jq -c "$SEVALLA_JQ"'[.[] | select(.status == "success")] as $ok
    | (first($ok[] | select(.commit_sha != $ok[0].commit_sha)) // null) as $t
    | if $t == null then empty else {id:$t.id, sha:$t.commit_sha, createdAt:($t.created_at | t), wasLive:true, liveId:$ok[0].id} end')"
  [ -n "$out" ] || die "Sevalla: no successful deployment of an earlier commit to go back to"
  [ -z "$want" ] || [ "$want" = "$(printf '%s' "$out" | jq -r .id)" ] \
    || die "Sevalla can only roll back to the previous commit ($(printf '%s' "$out" | jq -r .id)), not to a deployment you choose"
  printf '%s\n' "$out"
}

sevalla_rollback() {
  local id="${1:-}" out lock=""
  sevalla_valid "$id" || die "Sevalla: \"$id\" is not an application id"
  sevalla_rollback_target "$id" "${2:-}" >/dev/null || exit 1
  if declare -F start_lock >/dev/null; then lock="$(start_lock "sevalla-$id")" || exit 1; fi
  if ! out="$(start_post sevalla_call POST "applications/$id/deployments/rollback")"; then
    start_unlock "$lock"; die "Sevalla: the rollback of $id failed"
  fi
  printf '%s' "$out" | jq -ce "$SEVALLA_JQ"'select(.id) | {id, state:"rolled back", phase:((.status // "waiting") | phase)}' 2>/dev/null \
    || die "Sevalla answered without a deployment; look at the list"
}

# sevalla_logs <application id> [lines] [deployment id | --runtime]: the end of a log.
sevalla_logs() {
  local a="${1:-}" n="${2:-200}" d="${3:-}" l out path from
  sevalla_valid "$a" || die "Sevalla: \"$a\" is not an application id"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  [ "$n" -le 5000 ] || n=5000
  if [ "$d" = --runtime ]; then path="applications/$a/runtime-logs?limit=$n"
  else
    [ -z "$d" ] || sevalla_valid "$d" || die "Sevalla: \"$d\" is not a deployment id"
    l="$(sevalla_deployments "$a")" || die "Sevalla: could not read the deployments of $a"
    [ -n "$d" ] && [ "$d" != latest ] || d="$(printf '%s' "$l" | jq -r '.[0].id // empty')"
    [ -n "$d" ] || die "Sevalla: $a has no deployments yet"
    sevalla_valid "$d" || die "Sevalla: \"$d\" is not a deployment id"
    # Without "from" Sevalla answers with the last hour only: ask from the start of the deployment.
    from="$(printf '%s' "$l" | jq -r --arg d "$d" 'first(.[] | select(.id == $d) | .created_at) // empty | @uri')"
    [ -n "$from" ] || from="$(sevalla_call GET "applications/$a/deployments/$d" | jq -r '.created_at // empty | @uri')"
    path="applications/$a/deployments/$d/logs?limit=$n${from:+&from=$from}"
  fi
  out="$(sevalla_call GET "$path")" || die "Sevalla: could not read the log of $a"
  # No control characters from the log reach the terminal.
  printf '%s' "$out" | jq -r 'if type == "array" then .[] | .message // empty | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "") else error("no log") end' 2>/dev/null \
    || die "Sevalla answered without a log"
}

sevalla_history() {
  local n="${2:-20}" l
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  sevalla_valid "${1:-}" || die "Sevalla: \"${1:-}\" is not an application id"
  l="$(sevalla_deployments "$1")" || die "Sevalla: could not read the deployments of $1"
  printf '%s' "$l" | jq -r --argjson n "$n" "$SEVALLA_JQ"'.[:$n][] | [(.created_at | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"),
      ((.commit_sha // "") | .[0:7]), .type,
      ((.created_at | t) as $x | (.finished_at | t) as $y | if $x and $y then "\($y - $x)s" else null end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

sevalla_url() {
  local id="${1:-}" dom
  sevalla_valid "$id" || die "Sevalla: \"$id\" is not an application id"
  if [ "${2:-}" != --dashboard ]; then
    dom="$(sevalla_domain "$id")"
    [ -z "$dom" ] || { echo "https://$dom"; return 0; }
  fi
  echo "https://app.sevalla.com"
}

# ---------- setup ----------

sevalla_setup_hint() { echo "pbpaste | deploys sevalla set-key"; }

sevalla_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys sevalla set-key"
  key_shape_ok "$key" || die "That does not look like a Sevalla token"
  ( SEVALLA_API_TOKEN="$key"; key_of() { printf '%s' "$SEVALLA_API_TOKEN"; }; sevalla_apps >/dev/null ) \
    || die "Sevalla did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$SEVALLA_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Sevalla token saved and working."
}

sevalla_doctor() {
  local src="missing" ok=false err="" n=null e
  if [ -n "${SEVALLA_API_TOKEN:-}" ]; then src="env"
  elif [ -n "${SEVALLA_API_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$SEVALLA_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(sevalla_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"sevalla", key:$src, keyOk:$ok,
      error:(if $err == "" then null else $err end), apps:$n, expiresAt:null, rateLimit:null}'
}
