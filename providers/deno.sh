#!/bin/bash
# providers/deno.sh — the Deno Deploy provider for `deploys` (opt-in: deploys providers enable deno).
#
# Deno Deploy builds from its GitHub integration (or `deno deploy`). Its public API (console.deno.com/api/v2,
# the one the official @deno/sandbox SDKs call) reads apps, their revisions, build logs and timelines and
# cancels a running build. It has no call that builds a repo, redeploys or promotes a revision (a deploy
# uploads the files themselves), so this provider starts and rolls back nothing (docs/providers/deno.md).
# Deploy Classic and its v1 API (api.deno.com/v1), which this provider spoke before, were shut down.
# Contract (docs/PROVIDERS.md): deno_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: DENO_DEPLOY_TOKEN (an organization token), else the keychain item deploy-center-deno.
# The token goes to curl on stdin (lib/http.sh), never as an argument. The organization is the token's;
# DENO_DEPLOY_ORG (or "org" in <config>/deno.json) is only its name in console links.

DENO_KEYCHAIN="deploy-center-deno${KC_SUFFIX:-}"
DENO_API="${DENO_API:-https://console.deno.com/api/v2}"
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
  [ -n "$k" ] || { echo "No Deno Deploy token. Create an organization token in the Deno Deploy console, then: pbpaste | deploys deno set-key (or set DENO_DEPLOY_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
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

# The organization's name in console links; empty when not set. The old value was a UUID, which the console's
# addresses do not take, so that one is left out too.
deno_org() {
  local o="${DENO_DEPLOY_ORG:-}" f
  if [ -z "$o" ]; then f="$(deno_config_dir)/deno.json"; [ ! -f "$f" ] || o="$(jq -r '.org // empty' "$f" 2>/dev/null)" || o=""; fi
  case "$o" in *[!a-z0-9-]*|????????-????-????-????-????????????) o="" ;; esac
  printf '%s' "$o"
}
deno_console() {  # deno_console <app>
  local o; o="$(deno_org)"
  if [ -n "$o" ]; then echo "https://console.deno.com/$o/$1"; else echo "https://console.deno.com/"; fi
}

# App slugs are lowercase letters, digits and dashes; a revision id is letters, digits, "-" and "_".
deno_valid() { case "$1" in ''|-*|*[!a-z0-9-]*) return 1 ;; esac; }
deno_valid_id() { case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# shellcheck disable=SC2016  # the $ are jq variables
DENO_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif . == "succeeded" then "ready"
    elif . == "failed" then "failed"
    elif . == "queued" then "queued"
    elif . == "building" then "building"
    elif . == "skipped" then "canceled"
    else null end;
  def when: if type == "string" then t else null end;
  # A build someone asked to cancel ends as "failed": it is a canceled one.
  def state: if (.cancellation_requested_at // null) != null and .status == "failed" then "canceled" else (.status // null) end;
  def rphase: if (.cancellation_requested_at // null) != null and .status == "failed" then "canceled" else (.status | phase) end;
'

deno_meta() {
  printf '{"id":"deno","label":"Deno Deploy","noun":"app","defaultOn":false,"keyEnv":["DENO_DEPLOY_TOKEN"],"keychain":"%s","noDeploy":true,"caps":{"off":false,"sha":false,"cancel":true,"rollback":false,"logs":true,"preview":false}}\n' "$DENO_KEYCHAIN"
}

deno_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && deno_key >/dev/null 2>&1; }

# deno_apps: every app as one array, 100 per page; the next page is named by the Link header's cursor.
deno_apps() {
  local out pages="" cursor="" prev="" hdr n=0
  hdr="$(umask 077; mktemp)"
  while :; do
    : > "$hdr"
    local HTTP_HEADERS="$hdr"
    : "$HTTP_HEADERS"   # read by http_call
    out="$(deno_call GET "/apps?limit=100${cursor:+&cursor=$cursor}")" || { rm -f "$hdr"; return 1; }
    printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { rm -f "$hdr"; echo "Deno Deploy answered without an app list" >&2; return 1; }
    pages="$pages$(printf '%s' "$out" | jq -c '.')"$'\n'  # joined through stdin below: --argjson is capped near 128 KiB
    # Only the cursor is taken from the next link: the key never follows an address from an answer.
    cursor="$(tr -d '\r' < "$hdr" | grep -i '^link:' | grep -o '<[^>]*>;[[:space:]]*rel="next"' | sed -n 's/.*[?&]cursor=\([A-Za-z0-9._%=+-]*\).*/\1/p' | head -n 1)"
    n=$((n + 1))
    [ -n "$cursor" ] && [ "$cursor" != "$prev" ] && [ "$n" -lt 50 ] || break
    prev="$cursor"
  done
  rm -f "$hdr"
  printf '%s' "$pages" | jq -cs 'add // []'
}

deno_revisions() {  # deno_revisions <app> [n]: newest first (20 unless n is given)
  local out
  out="$(deno_call GET "/apps/$1/revisions?limit=${2:-20}")" || return 1
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Deno Deploy answered without a revision list for $1" >&2; return 1; }
  printf '%s' "$out" | jq -c 'sort_by(.created_at // "") | reverse'
}

# The production domain of an app, a custom one before *.deno.net; empty when there is none.
deno_domain() {  # deno_domain <app>
  local out
  out="$(deno_call GET "/apps/$1/timelines")" || return 1
  printf '%s' "$out" | jq -r '[.[]? | select((.context.slug // "") == "production" or .slug == "production") | .domains[]?.domain
      | strings | select(test("^[A-Za-z0-9.-]+$"))] | (map(select(test("\\.deno\\.(net|dev)$") | not)) + .)[0] // empty'
}

deno_history() {
  local n="${2:-20}" rev
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  deno_valid "$1" || die "Deno Deploy: \"$1\" is not an app name"
  rev="$(deno_revisions "$1" "$n")" || die "Deno Deploy: could not read the revisions of $1"
  printf '%s' "$rev" | jq -r "$DENO_JQ"'.[] | (.created_at | when) as $c | (.build_finished_at | when) as $f
    | [(if $c then ($c | strftime("%Y-%m-%d %H:%M")) else "-" end), (state // "-"), "-",
       (if $c and $f then "\($f - $c)s" else "-" end)] | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTOOK\n'; cat) | table
}

deno_has() {
  deno_valid "$1" || return 1
  local l id
  l="$(deno_apps)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select(.slug == $n or .id == $n) | .slug' | head -n 1)"
  [ -n "$id" ] || return 1
  printf '%s\n' "$id"
}

deno_json() {
  local _DENO_KEY=""; _DENO_KEY="$(deno_key 2>/dev/null)" || _DENO_KEY=""
  local apps name rows="" tmpd lim n=0 pids=() org
  apps="$(deno_apps)" || die "Could not list Deno Deploy apps"
  org="$(deno_org)"
  # Two calls per app, four apps at a time (DEPLOYS_PARALLEL): a file each, read once at the end.
  par_tmp tmpd; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r name; do
    deno_valid "$name" || continue
    n=$((n + 1))
    (
      err=""; warn=""
      revs="$(deno_revisions "$name" 2>&1)" || { err="$revs"; revs='[]'; }
      dom="$(deno_domain "$name" 2>/dev/null)" || { dom=""; warn="the domains could not be read"; }
      printf '%s' "$revs" | jq -c --arg n "$name" --arg e "$err" --arg w "$warn" --arg d "$dom" --arg org "$org" '{name:$n, revs:., err:$e, warn:$w, domain:$d, org:$org}' > "$tmpd/$n"
    ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -r '.[].slug')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  printf '%s' "$rows" | jq -s "$DENO_JQ"'
    map(.revs[0] as $new | (first(.revs[] | select(.status == "succeeded")) // null) as $live
      | {name, id:.name, auto:null, deployable:false, paused:false, repo:null, ref:null,
         domain:(if .domain == "" then null else .domain end), url:(if .domain == "" then null else "https://\(.domain)" end),
         dashboardUrl:(if .org == "" then "https://console.deno.com/" else "https://console.deno.com/\(.org)/\(.name)" end),
         lastAt:($new.created_at | when), liveAt:($live | if . then (.build_finished_at // .created_at | when) else null end),
         lastState:($new | if . then state else null end), lastSha:null, lastMsg:null,
         fetchError:(if .err == "" then null else .err end), fetchWarn:(if .warn == "" then null else .warn end),
         phase:($new | if . then rphase else null end), latestId:($new.id // null)})
    | sort_by(.name | ascii_downcase)'
}

deno_off() { die "Deno Deploy cannot turn auto-deploy off from here: change the Git integration in the console"; }
deno_rollback() { die "Deno Deploy cannot roll back from here: its API has no call for it, promote an earlier revision in the console"; }
# The API's deploy call uploads the files themselves; it cannot build a repo or redeploy a revision.
deno_deploy_json() { die "Deno Deploy cannot start a deploy from here: its API takes uploaded files only; push to the branch, or run deno deploy"; }

# deno_cancel <app> <revision id>: stop a revision that is still queued or building.
deno_cancel() {
  local p="${1:-}" d="${2:-}" m st
  deno_valid "$p" && deno_valid_id "$d" || die "Usage: cancel <app> <revision id>"
  m="$(deno_call GET "/revisions/$d")" || die "Deno Deploy: could not read revision $d"
  st="$(printf '%s' "$m" | jq -r '.status // empty')"
  [ -n "$st" ] || die "Deno Deploy answered without a revision for $d"
  case "$st" in queued|building) ;; *) die "Deno Deploy: revision $d is $st; only one that is queued or building can be cancelled" ;; esac
  # The id must belong to this app: it is one of the app's own revisions.
  [ "$(deno_revisions "$p" 100 | jq --arg d "$d" 'any(.id == $d)' 2>/dev/null)" = true ] || die "Deno Deploy: revision $d is not a revision of $p; nothing was cancelled"
  deno_call POST "/revisions/$d/cancel" '{}' >/dev/null || die "Deno Deploy: could not cancel revision $d"
  jq -nc --arg i "$d" '{id:$i, state:"cancelling", phase:"canceled", message:"Deno Deploy is cancelling \($i)"}'
}

# deno_logs <app> [lines] [revision id]: the end of a build log (the newest revision by default).
# The API streams one JSON object per line ({timestamp, level, message}), also as "data: {…}" events.
deno_logs() {
  local p="${1:-}" n="${2:-200}" d="${3:-}" out revs
  deno_valid "$p" || die "Deno Deploy: \"$p\" is not an app name"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  if [ -z "$d" ]; then
    revs="$(deno_revisions "$p")" || die "Deno Deploy: could not read the revisions of $p"
    d="$(printf '%s' "$revs" | jq -r '.[0].id // empty')"
    [ -n "$d" ] || die "Deno Deploy: $p has no revisions yet"
  fi
  deno_valid_id "$d" || die "Deno Deploy: odd revision id \"$d\""
  out="$(deno_call GET "/revisions/$d/build_logs")" || die "Deno Deploy: could not read the build log of $d"
  printf '%s\n' "$out" | sed 's/^data:[[:space:]]*//' | grep -v -e '^$' -e '^event:' -e '^id:' -e '^:' \
    | jq -Rr 'fromjson? // {message: .} | if type == "object" then (.message // "") else tostring end
      | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")' | tail -n "$n"
}

# One TSV line from a revision: <id> <phase> <state>.
deno_tsv() { jq -r "$DENO_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(rphase)\t\(state)" end'; }

deno_status() {
  local p="${1:-}" d="${2:-}" m
  deno_valid "$p" && [ -n "$d" ] || die "Usage: status <app> <revision id>"
  deno_valid_id "$d" || die "Deno Deploy: odd revision id \"$d\""
  m="$(deno_call GET "/revisions/$d")" || die "Deno Deploy: could not read revision $d"
  printf '%s' "$m" | jq -e 'type == "object" and has("id") and has("status")' >/dev/null 2>&1 || die "Deno Deploy answered without a revision for $d"
  printf '%s\n' "$m" | deno_tsv
}
deno_cli_status() {
  deno_valid "${1:-}" && deno_valid_id "${2:-}" || die "Usage: status <app> <revision id>"
  deno_call GET "/revisions/$2" || die "Deno Deploy: could not read revision $2"
}

deno_latest() {
  local revs
  deno_valid "${1:-}" || die "Deno Deploy: \"${1:-}\" is not an app name"
  revs="$(deno_revisions "$1")" || die "Deno Deploy: could not read the revisions of $1"
  printf '%s' "$revs" | jq -c '.[0] // null' | deno_tsv
}
deno_cli_latest() {
  deno_valid "${1:-}" || die "Deno Deploy: \"${1:-}\" is not an app name"
  deno_revisions "$1" || die "Deno Deploy: could not read the revisions of $1"
}

deno_url() {
  deno_valid "${1:-}" || die "Deno Deploy: \"${1:-}\" is not an app name"
  if [ "${2:-}" = --dashboard ]; then deno_console "$1"; return; fi
  local d; d="$(deno_domain "$1")" || die "Deno Deploy: could not read the domains of $1"
  if [ -n "$d" ]; then echo "https://$d"; else deno_console "$1"; fi
}

deno_setup_hint() { echo "create an organization token in the Deno Deploy console, then: pbpaste | deploys deno set-key   (or set DENO_DEPLOY_TOKEN)"; }

deno_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys deno set-key"
  key_shape_ok "$key" || die "That does not look like a Deno Deploy token"
  ( DENO_DEPLOY_TOKEN="$key"; key_of() { printf '%s' "$DENO_DEPLOY_TOKEN"; }; deno_apps >/dev/null ) || die "Deno Deploy did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$DENO_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Deno Deploy token saved and working."
}

deno_doctor() {
  local src="missing" ok=false err="" n=null e org=""
  org="$(deno_org)"
  if [ -n "${DENO_DEPLOY_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${DENO_DEPLOY_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$DENO_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(deno_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --arg org "$org" \
    '{provider:"deno", key:$src, keyOk:$ok, org:(if $org == "" then null else $org end),
      error:(if $err == "" then null else $err end), projects:$n, expiresAt:null, rateLimit:null}'
}
