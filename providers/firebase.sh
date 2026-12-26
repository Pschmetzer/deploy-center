#!/bin/bash
# providers/firebase.sh — the Firebase Hosting provider for `deploys` (opt-in: deploys providers enable firebase).
#
# Firebase Hosting has no build service: `firebase deploy` (or your CI) uploads the files and
# makes a new version live. What the Hosting REST API can do from here is read the sites, their
# live releases and versions, and make an existing version live again. So:
#   deploy    = release the newest finished version, newer than the live one, that was live before (roll forward after a rollback)
#   rollback  = release the version that was live before
# It never uploads files and builds nothing (docs/providers/firebase.md).
#
# Contract (docs/PROVIDERS.md): firebase_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
# A deploy id is a release id of the live channel.
#
# Access token: FIREBASE_ACCESS_TOKEN or GOOGLE_OAUTH_ACCESS_TOKEN (OAuth, valid for an hour), or a
# command that prints one: FIREBASE_ACCESS_TOKEN_CMD='gcloud auth print-access-token' (deploys asks it
# each time, so nothing expires), else the keychain item deploy-center-firebase. It goes to curl on stdin.
# Project: FIREBASE_PROJECT, else "project" in <config>/firebase.json.

FIREBASE_KEYCHAIN="deploy-center-firebase${KC_SUFFIX:-}"
FIREBASE_API="${FIREBASE_API:-https://firebasehosting.googleapis.com/v1beta1}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$FIREBASE_API" in https://*) ;; *) echo "Firebase: FIREBASE_API must be an https:// address; it is not used" >&2; FIREBASE_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _fb_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_fb_h" ] || . "$_fb_h"; unset _fb_h; }

firebase_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

firebase_key() {
  local k=""
  # Read once per list (firebase_json): its parallel reads must not each ask the keychain.
  if [ -n "${_FIREBASE_KEY:-}" ]; then printf '%s' "$_FIREBASE_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of firebase)" || k=""
  elif [ -n "${FIREBASE_ACCESS_TOKEN:-}" ]; then k="$FIREBASE_ACCESS_TOKEN"
  elif [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ]; then k="$GOOGLE_OAUTH_ACCESS_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$FIREBASE_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Firebase access token. Set FIREBASE_ACCESS_TOKEN_CMD='gcloud auth print-access-token' (or FIREBASE_ACCESS_TOKEN), or: gcloud auth print-access-token | deploys firebase set-key" >&2; return 1; }
  printf '%s' "$k"
}

# The Google Cloud / Firebase project id: lowercase letters, digits and dashes.
firebase_project() {
  local p="${FIREBASE_PROJECT:-}" f
  if [ -z "$p" ]; then f="$(firebase_config_dir)/firebase.json"; [ ! -f "$f" ] || p="$(jq -r '.project // empty' "$f" 2>/dev/null)"; fi
  [ -n "$p" ] || { echo "No Firebase project. Set FIREBASE_PROJECT=<project id> (or put {\"project\":\"<id>\"} in $(firebase_config_dir)/firebase.json)" >&2; return 1; }
  case "$p" in *[!a-z0-9-]*) echo "Firebase: \"$p\" is not a project id" >&2; return 1 ;; esac
  printf '%s' "$p"
}

firebase_valid() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# firebase_call METHOD PATH: the answer on stdout; on failure the reason on stderr, rc 1.
firebase_call() {
  local k e rc=0 fix="refresh the token: gcloud auth print-access-token | deploys firebase set-key (it lasts an hour; FIREBASE_ACCESS_TOKEN_CMD avoids that)"
  declare -F http_call >/dev/null || { echo "Firebase: lib/http.sh is missing" >&2; return 1; }
  k="$(firebase_key)" || return 1
  # shellcheck disable=SC2034  # read by http_call
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  e="$(mktemp)"
  ( http_call "Firebase" "$1" "$FIREBASE_API$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

FIREBASE_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif test("^(CREATED|CLONING)$") then "building"
    elif . == "FINALIZED" then "ready"
    elif . == "ABANDONED" then "failed"
    elif test("^(DELETED|EXPIRED)$") then "canceled"
    else null end;
  def sid: (.name // "") | split("/") | last;
  def rid: (.name // "") | split("/") | last;
  def line: if . == null then "none\t\tnone" else "\(rid)\t\(.version.status | phase // "")\t\(.version.status // "?")" end;
'

firebase_meta() {
  printf '{"id":"firebase","label":"Firebase Hosting","noun":"site","deployMeans":"release","defaultOn":false,"keyEnv":["FIREBASE_ACCESS_TOKEN","GOOGLE_OAUTH_ACCESS_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":false,"rollback":true,"logs":false,"preview":false}}\n' "$FIREBASE_KEYCHAIN"
}

firebase_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && firebase_project >/dev/null 2>&1 && firebase_key >/dev/null 2>&1; }

firebase_sites() {
  local p out pf tok="" prev=""
  p="$(firebase_project)" || return 1
  pf="$(mktemp)"
  while :; do
    out="$(firebase_call GET "/projects/$p/sites?pageSize=100${tok:+&pageToken=$tok}")" || { rm -f "$pf"; return 1; }
    printf '%s' "$out" | jq -e '(.sites // []) | type == "array"' >/dev/null 2>&1 || { rm -f "$pf"; echo "Firebase answered without a site list" >&2; return 1; }
    printf '%s\n' "$out" >> "$pf"   # pages go to a file, not into one argument
    tok="$(printf '%s' "$out" | jq -r '.nextPageToken // ""')"
    [ -n "$tok" ] || break
    case "$tok" in *[!A-Za-z0-9._~-]*) rm -f "$pf"; echo "Firebase sent a page token that cannot be used" >&2; return 1 ;; esac
    [ "$tok" != "$prev" ] || { rm -f "$pf"; echo "Firebase repeats a page token; not all sites were read" >&2; return 1; }
    prev="$tok"
  done
  jq -sc '{sites: (map(.sites // []) | add)}' "$pf"; n=$?
  rm -f "$pf"
  return "$n"
}

# The newest releases of the live channel of a site, newest first, as a JSON array.
firebase_releases() {  # firebase_releases <site> [n]
  local out
  firebase_valid "$1" || { echo "Firebase: \"$1\" is not a site id" >&2; return 1; }
  out="$(firebase_call GET "/sites/$1/channels/live/releases?pageSize=${2:-5}")" || return 1
  printf '%s' "$out" | jq -ce '(.releases // []) | select(type == "array")' || { echo "Firebase answered without a release list for $1" >&2; return 1; }
}

firebase_has() {
  local p o
  firebase_valid "$1" || return 1
  p="$(firebase_project)" || return 2
  o="$(has_call firebase_call GET "/projects/$p/sites/$1")" || return $?
  printf '%s' "$o" | jq -er "$FIREBASE_JQ"'select((.name // "") != "") | sid' || return 1
}

firebase_json() {
  local _FIREBASE_KEY=""; _FIREBASE_KEY="$(firebase_key 2>/dev/null)" || _FIREBASE_KEY=""
  local sites p s rel rows="" row tmpd lim n=0 pids=()
  p="$(firebase_project)" || die "Firebase: no project"
  sites="$(firebase_sites)" || die "Could not list Firebase Hosting sites"
  # One call (or two) per item, four items at a time (DEPLOYS_PARALLEL): a file each, read once at the end.
  par_tmp tmpd; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    n=$((n + 1))
    (
      # 50, as many as a deploy looks at: nothingNewer below must agree with it.
      if rel="$(firebase_releases "$s" 50 2>&1)"; then row="$(jq -nc --arg s "$s" --argjson r "$rel" '{site:$s, rel:$r}')"
      else row="$(jq -nc --arg s "$s" --arg e "$rel" '{site:$s, rel:[], err:$e}')"; fi
      printf '%s\n' "$row" > "$tmpd/$n"
    ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(printf '%s' "$sites" | jq -r "$FIREBASE_JQ"'(.sites // [])[] | sid')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  jq -n --argjson sites "$sites" --arg p "$p" --slurpfile rows <(printf '%s' "$rows") "$FIREBASE_JQ"'
    ($rows | map({(.site): .}) | add // {}) as $by
    | [($sites.sites // [])[] | . as $s | ($s | sid) as $id | ($by[$id] // {rel:[]}) as $x | ($x.rel[0] // {}) as $new
      # A deploy releases a finished version that is newer than the live one and was live before. Without one the
      # app hides its deploy actions (deployable stays true: rollback needs it). Unsure counts as "there is one".
      | ($new.version.name // "") as $live | ($new.version.createTime // "") as $lt
      | ([$x.rel[] | .version // empty
          | select(.name != $live and (.status // "FINALIZED") == "FINALIZED" and (.createTime == null or .createTime > $lt))] | length == 0) as $none
      | {name:$id, id:$id, auto:false, deployable:true, nothingNewer:($x.err == null and $none), paused:false, repo:null, ref:null,
         domain:(($s.defaultUrl // "") | sub("^https?://";"") | sub("/.*$";"") | if . == "" then null else . end),
         url:($s.defaultUrl // null),
         dashboardUrl:("https://console.firebase.google.com/project/" + $p + "/hosting/sites/" + $id),
         lastAt:(($new.releaseTime // $new.version.createTime) | t), lastState:($new.version.status // null),
         lastSha:null, lastMsg:($new.message // null),
         fetchError:($x.err // null), phase:(if $x.err then null else ($new.version.status | phase) end),
         releaseType:($new.type // null), latestId:($new | if .name then rid else null end)}]
    | sort_by(.name | ascii_downcase)'
}

firebase_off() { die "Firebase Hosting cannot turn auto-deploy off: it deploys only when you or your CI run \`firebase deploy\`"; }
firebase_cancel() { die "Firebase Hosting cannot cancel a release from here"; }
firebase_logs() { die "Firebase Hosting cannot show logs from here: the deploy log is in your CI or \`firebase deploy\`"; }

# Make a version live: POST to the releases of the live channel.
firebase_release() {  # firebase_release <site> <version name: sites/<s>/versions/<v>>
  firebase_call POST "/sites/$1/channels/live/releases?versionName=$2"
}

# The newest finished version of a site that is not the live one.
firebase_deploy_json() {
  local site="${1:-}" lock="" live vs new out rels
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Firebase Hosting cannot deploy a preview from here: preview channels are made with \`firebase hosting:channel:deploy\`" ;;
      --sha) die "Firebase Hosting cannot deploy a given commit from here: it releases a version that already exists" ;;
      --no-cache) die "Firebase Hosting cannot build: it releases a version that already exists" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <site>" ;;
    esac; shift
  done
  firebase_valid "$site" || die "Firebase: \"$site\" is not a site id"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "firebase-$site")" || exit 1; fi
  # The live channel's releases: the live version, and every version that was ever live. A version
  # only a preview channel got (firebase hosting:channel:deploy) is finished too, but never goes live here.
  rels="$(firebase_releases "$site" 50)" || { rm -f "$lock"; die "Firebase: could not read the live release of $site"; }
  live="$(printf '%s' "$rels" | jq -r '.[0].version.name // empty')"
  vs="$(firebase_call GET "/sites/$site/versions?pageSize=100")" || { rm -f "$lock"; die "Firebase: could not read the versions of $site"; }
  # Only a finished version that is newer than the live one and was live before counts: after a rollback, the one that was live before.
  new="$(printf '%s' "$vs" | jq -r --arg l "$live" --argjson rels "$rels" '(.versions // []) as $v | (([$v[] | select(.name == $l) | .createTime][0]) // "") as $lt
      | ([$rels[] | .version.name // empty]) as $was
      | [$v[] | select(.status == "FINALIZED" and .name != $l and (.createTime // "") > $lt) | select(.name as $n | $was | index($n))]
      | sort_by(.createTime) | last.name // empty' 2>/dev/null)" \
    || { rm -f "$lock"; die "Firebase answered without a version list for $site"; }
  [ -n "$new" ] || { rm -f "$lock"; die "Firebase: $site has no finished version newer than the live one that was live before; nothing to roll forward to (upload with \`firebase deploy\`; a preview channel's version is not put live)"; }
  echo "Firebase: releasing an existing version of $site (nothing is built or uploaded)" >&2
  out="$(start_post firebase_release "$site" "$new")" || { start_unlock "$lock"; die "Firebase did not release $new for $site"; }
  printf '%s' "$out" | jq -ce --arg u "https://$site.web.app" "$FIREBASE_JQ"'select(type == "object" and (.name // "") != "")
    | {id:rid, url:$u, state:(.version.status // "CLONING"), phase:((.version.status // "CLONING") | phase)}' \
    || { rm -f "$lock"; die "Firebase answered without a release for $site"; }
}

firebase_status() {
  local site="$1" d="${2:-}" r
  firebase_valid "$site" && firebase_valid "$d" || die "Usage: status <site> <release id>"
  r="$(firebase_call GET "/sites/$site/channels/live/releases/$d")" || die "Firebase: could not read release $d"
  printf '%s' "$r" | jq -e 'type == "object" and ((.name // "") != "")' >/dev/null 2>&1 || die "Firebase answered without a release for $d"
  printf '%s\n' "$r" | jq -r "$FIREBASE_JQ"'line'
}
firebase_cli_status() {
  firebase_valid "${1:-}" && firebase_valid "${2:-}" || die "Usage: status <site> <release id>"
  firebase_call GET "/sites/$1/channels/live/releases/$2" || die "Firebase: could not read release $2"
}

firebase_latest() {
  local rel
  rel="$(firebase_releases "$1" 1)" || die "Firebase: could not read the releases of $1"
  printf '%s' "$rel" | jq -r "$FIREBASE_JQ"'.[0] // null | line'
}
firebase_cli_latest() {
  local rel
  rel="$(firebase_releases "${1:-}" 1)" || die "Firebase: could not read the releases of ${1:-}"
  printf '%s' "$rel" | jq '.[0] // null'
}

# firebase_cli_previews <site>: the preview channels, newest release first:
# [{id, pr, branch, url, phase, at, expiresAt}]. The GitHub action names a channel pr<n>-<branch>;
# other channels keep pr and branch null. Only reads; the live channel is left out.
firebase_cli_previews() {
  local site="${1:-}" out pf tok="" n=0
  firebase_valid "$site" || die "Usage: deploys firebase previews <site>"
  pf="$(mktemp)"
  while :; do
    out="$(firebase_call GET "/sites/$site/channels?pageSize=100${tok:+&pageToken=$tok}")" || { rm -f "$pf"; exit 1; }
    printf '%s' "$out" | jq -e '(.channels // []) | type == "array"' >/dev/null 2>&1 || { rm -f "$pf"; die "Firebase answered without a channel list for $site"; }
    printf '%s\n' "$out" >> "$pf"
    tok="$(printf '%s' "$out" | jq -r '.nextPageToken // ""')"
    [ -n "$tok" ] || break
    case "$tok" in *[!A-Za-z0-9._~-]*) rm -f "$pf"; die "Firebase sent a page token that cannot be used" ;; esac
    n=$((n + 1)); [ "$n" -lt 5 ] || { echo "Firebase: more than 500 preview channels on $site; the list stops here" >&2; break; }
  done
  jq -s "$FIREBASE_JQ"'[.[].channels // [] | .[] | (.name // "" | split("/") | last) as $id | select($id != "live" and $id != "")
    | ([$id | capture("^pr(?<n>[0-9]+)-(?<b>.+)$")][0] // null) as $m
    | {id:$id, pr:($m.n // null | if . then tonumber else null end), branch:($m.b // null), url:(.url // null),
       phase:(.release.version.status // null | phase), at:((.release.releaseTime // .updateTime // .createTime) | t),
       expiresAt:(.expireTime | t)}] | sort_by(-(.at // 0))' "$pf"
  rm -f "$pf"
}

# firebase_history <site> [n]: the last n releases of the live channel as a table for
# `deploys history`. Firebase knows no commit: VERSION names the version a release put live,
# TRIGGER is the release type (deploy, rollback, site_disable).
firebase_history() {
  local n="${2:-20}" rel
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  rel="$(firebase_releases "$1" "$n")" || die "Firebase: could not read the releases of $1"
  printf '%s' "$rel" | jq -r "$FIREBASE_JQ"'.[] | [((.releaseTime // .version.createTime) | t | if . then strftime("%Y-%m-%d %H:%M") else null end),
      (.version.status // "?"), ((.version.name // "") | split("/") | last | .[0:12]), ((.type // "") | ascii_downcase)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tVERSION\tTRIGGER\n'; cat) | table
}

# Back to the version that was live before: the next older release with another finished version.
# firebase_rollback_target <site>: the version a rollback makes live again (reads only), as
# {id, sha, createdAt, wasLive, liveId, version}: the next older release of the live channel with another
# finished version. Every release of the live channel was live once. firebase_rollback uses it.
firebase_rollback_target() {
  local site="${1:-}" rel t
  rel="$(firebase_releases "$site" 50)" || die "Firebase: could not read the releases of $site"
  t="$(printf '%s' "$rel" | jq -c "$FIREBASE_JQ"'.[0] as $l | ($l.version.name // "") as $live
    # after a rollback: search behind the release that first put this version live
    | (if .[0].type == "ROLLBACK" then ([to_entries[] | select(.key > 0 and .value.type != "ROLLBACK" and .value.version.name == $live) | .key][0] // length) else 0 end) as $o
    | [.[($o + 1):][] | select(.version.name != $live and .version.status == "FINALIZED")][0] // empty
    | {id:(.version.name | split("/") | last), sha:null, createdAt:((.releaseTime // .version.createTime) | t), wasLive:true,
       liveId:(($live | split("/") | last) | if . == "" then null else . end), version:.version.name}')"
  [ -n "$t" ] || die "Firebase: $site has no earlier version to go back to"
  printf '%s\n' "$t"
}

# firebase_rollback_lookup <id> <deploy>: the named deploy as {sha, createdAt} for `rollback --dry-run`; nothing when a rollback cannot go there.
firebase_rollback_lookup() {
  local out
  firebase_valid "$1" || die "Not a Firebase site: $1"
  case "$2" in -*|*[!A-Za-z0-9_-]*) die "Not a version id: $2" ;; esac
  out="$(firebase_call GET "/sites/$1/versions?pageSize=100")" || die "Firebase: could not read the versions of $1"
  printf '%s' "$out" | jq -c --arg v "sites/$1/versions/$2" "$FIREBASE_JQ"'[.versions[]? | select(.name == $v and .status == "FINALIZED")][0] // empty
    | {sha:null, createdAt:(.createTime | t)}'
}

# Back to the version that was live before (firebase_rollback_target).
firebase_rollback() {
  local site="$1" target ver out lock=""
  firebase_valid "$site" || die "Not a Firebase site: $site"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "firebase-$site")" || exit 1; fi
  if [ -n "${2:-}" ]; then
    case "$2" in -*|*[!A-Za-z0-9_-]*) rm -f "$lock"; die "Not a version id: $2" ;; esac
    ver="sites/$site/versions/$2"
    # There is no read of one version: it is looked up in the list. One older than the list is left to Firebase.
    out="$(firebase_call GET "/sites/$site/versions?pageSize=100")" || { rm -f "$lock"; die "Firebase: could not read the versions of $site"; }
    printf '%s' "$out" | jq -e --arg v "$ver" 'all(.versions[]?; .name != $v or .status == "FINALIZED")' >/dev/null \
      || { rm -f "$lock"; die "Firebase: version $2 of $site is not finished (FINALIZED), it cannot go live"; }
  else
    target="$(firebase_rollback_target "$site")" || { rm -f "$lock"; exit 1; }
    ver="$(printf '%s' "$target" | jq -r .version)"
  fi
  out="$(start_post firebase_release "$site" "$ver")" || { start_unlock "$lock"; die "Firebase did not roll $site back"; }
  printf '%s' "$out" | jq -ce --arg t "${ver##*/}" "$FIREBASE_JQ"'select(type == "object" and (.name // "") != "")
    | {id:rid, state:(.version.status // "CLONING"), phase:((.version.status // "CLONING") | phase), message:"Firebase: going back to version \($t)"}' \
    || die "Firebase answered without a release for the rollback"
}

firebase_url() {
  local u p
  firebase_valid "$1" || die "Firebase: \"$1\" is not a site id"
  if [ "${2:-}" = --dashboard ]; then local fp; fp="$(firebase_project)" || exit 1; echo "https://console.firebase.google.com/project/$fp/hosting/sites/$1"; return 0; fi
  # The one site (GET /projects/<p>/sites/<site>), not every page of the site list.
  p="$(firebase_project)" || die "Firebase: no project"
  u="$(firebase_call GET "/projects/$p/sites/$1")" || die "Firebase: could not read $1"
  u="$(printf '%s' "$u" | jq -r 'if type == "object" then .defaultUrl // empty else empty end' 2>/dev/null)" || u=""
  echo "${u:-https://$1.web.app}"
}

firebase_setup_hint() { echo "export FIREBASE_PROJECT=<project id> and FIREBASE_ACCESS_TOKEN_CMD='gcloud auth print-access-token'"; }

firebase_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: gcloud auth print-access-token | deploys firebase set-key"
  key_shape_ok "$key" || die "That does not look like an access token"
  firebase_project >/dev/null || die "Set the project first: export FIREBASE_PROJECT=<project id>"
  ( FIREBASE_ACCESS_TOKEN="$key"; key_of() { printf '%s' "$FIREBASE_ACCESS_TOKEN"; }; firebase_sites >/dev/null ) || die "Firebase did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$FIREBASE_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Firebase access token saved and working (it lasts about an hour; FIREBASE_ACCESS_TOKEN_CMD asks for a fresh one each time)."
}

firebase_doctor() {
  local src="missing" ok=false err="" n=null e p=""
  p="$(firebase_project 2>/dev/null)" || p=""
  if [ -n "${FIREBASE_ACCESS_TOKEN:-}" ] || [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN:-}" ]; then src="env"
  elif [ -n "${FIREBASE_ACCESS_TOKEN_CMD:-}" ] || [ -n "${GOOGLE_OAUTH_ACCESS_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$FIREBASE_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ] && [ -n "$p" ]; then
    e="$(mktemp)"
    if n="$(firebase_sites 2>"$e" | jq '(.sites // []) | length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --arg p "$p" \
    '{provider:"firebase", key:$src, keyOk:$ok, project:(if $p == "" then null else $p end),
      error:(if $err == "" then null else $err end), sites:$n, expiresAt:null, rateLimit:null}'
}
