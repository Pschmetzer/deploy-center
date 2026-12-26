#!/bin/bash
# providers/deno.sh — the Deno Deploy provider for `deploys` (opt-in: deploys providers enable deno).
#
# Deno Deploy builds from the GitHub integration or `deno deploy`. From here its v2 API (console.deno.com/api/v2)
# can read the apps of one organization with their revisions and build logs, and cancel a build. It has no call
# that redeploys or promotes an existing revision, so nothing is started from here (docs/providers/deno.md).
# Written from Deno's own client (@deno/sandbox 0.13.2), not checked against a live account.
# Contract (docs/PROVIDERS.md): deno_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: DENO_DEPLOY_TOKEN, else the keychain item deploy-center-deno. The token goes to curl on stdin
# (lib/http.sh), never as an argument. An organization token (ddo_…) needs no organization; any other one needs
# DENO_DEPLOY_ORG, else "org" in <config>/deno.json.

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
  [ -n "$k" ] || { echo "No Deno Deploy token. Create an organization access token in the Deno Deploy dashboard, then: pbpaste | deploys deno set-key (or set DENO_DEPLOY_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# The organization a token that is not an organization token works in ("" without one).
deno_org() {
  local o="${DENO_DEPLOY_ORG:-}" f
  if [ -z "$o" ]; then f="$(deno_config_dir)/deno.json"; [ ! -f "$f" ] || o="$(jq -r '.org // empty' "$f" 2>/dev/null)"; fi
  case "$o" in *[!A-Za-z0-9_-]*) echo "Deno Deploy: \"$o\" is not an organization id" >&2; return 1 ;; esac
  printf '%s' "$o"
}

# deno_call METHOD PATH: the answer on stdout; on failure the reason on stderr, rc 1.
# HTTP_HEADERS, HTTP_ACCEPT and HTTP_MAX_TIME of the caller go through to http_call.
deno_call() {
  local k o e rc=0 fix="pbpaste | deploys deno set-key"
  declare -F http_call >/dev/null || { echo "Deno Deploy: lib/http.sh is missing" >&2; return 1; }
  k="$(deno_key)" || return 1
  o="$(deno_org)" || return 1
  [ -z "${DENO_DEPLOY_TOKEN:-}" ] || fix="check DENO_DEPLOY_TOKEN in the environment"
  case "$k" in
    ddo_*) o="" ;;
    *) [ -n "$o" ] || { echo "Deno Deploy: this is not an organization token (ddo_…), so set DENO_DEPLOY_ORG or {\"org\":\"<id>\"} in $(deno_config_dir)/deno.json" >&2; return 1; } ;;
  esac
  # shellcheck disable=SC2034  # read by http_call
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix" HTTP_EXTRA="${o:+X-Deno-Org: $o}"
  e="$(mktemp)"
  ( http_call "Deno Deploy" "$1" "$DENO_API$2" "" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# App slugs are lowercase letters, digits and dashes; a revision id is letters and digits.
deno_valid() { case "$1" in ''|-*|*[!a-z0-9-]*) return 1 ;; esac; }
deno_valid_id() { case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac; }

# shellcheck disable=SC2016  # the $ are jq variables
DENO_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif .status == "queued" then "queued"
    elif .status == "building" then "building"
    elif .status == "succeeded" then "ready"
    elif .status == "skipped" or (.status == "failed" and (.failure_reason == "cancelled" or .failure_reason == "skipped")) then "canceled"
    elif .status == "failed" then "failed"
    else null end;
  # The domain of the production timeline, the one without a partition.
  def proddomain: [.[] | select((.context.slug // "" | ascii_downcase) == "production" and ((.partition // {}) | length) == 0)
    | .domains[]?.domain | select(type == "string" and test("^[A-Za-z0-9.-]+$"))] | first // null;
'

# deno_pages <path with limit>: every entry of a list, following the Link header's cursor (20 pages at most).
deno_pages() {
  local path="$1" q="" out pages="" n=0 cur prev="" HTTP_HEADERS
  HTTP_HEADERS="$(mktemp)"
  while :; do
    : > "$HTTP_HEADERS"
    out="$(deno_call GET "$path$q")" || { rm -f "$HTTP_HEADERS"; return 1; }
    printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { rm -f "$HTTP_HEADERS"; echo "Deno Deploy answered without a list for ${path%%\?*}" >&2; return 1; }
    pages="$pages$(printf '%s' "$out" | jq -c '.')"$'\n'  # joined through stdin below: --argjson is capped near 128 KiB
    cur="$(tr -d '\r' < "$HTTP_HEADERS" | grep -i '^link:' | tr ',' '\n' | grep 'rel="\{0,1\}next' | sed -n 's/.*[?&]cursor=\([^&>]*\).*/\1/p' | head -n 1)"
    case "$cur" in ''|*[!A-Za-z0-9._~%=-]*) break ;; esac
    [ "$cur" != "$prev" ] || break
    n=$((n + 1)); [ "$n" -lt 20 ] || break
    prev="$cur"; q="&cursor=$cur"
  done
  rm -f "$HTTP_HEADERS"
  printf '%s' "$pages" | jq -cs 'add // []'
}

deno_apps() { deno_pages "/apps?limit=100"; }

# deno_revisions <app> [n]: newest first (20 unless n is given)
deno_revisions() {
  local out
  out="$(deno_call GET "/apps/$1/revisions?limit=${2:-20}")" || return 1
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Deno Deploy answered without a revision list for $1" >&2; return 1; }
  printf '%s' "$out" | jq -c 'sort_by(.created_at // "") | reverse'
}

# The production domain of an app, "" when it has none or the timelines could not be read.
deno_domain() {
  local out
  out="$(deno_call GET "/apps/$1/timelines" 2>/dev/null)" || return 0
  printf '%s' "$out" | jq -r "$DENO_JQ"'proddomain // empty' 2>/dev/null || true
}

# deno_history <app> [n]: the last n revisions as a table for `deploys history`.
deno_history() {
  local n="${2:-20}" revs
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  deno_valid "$1" || die "Deno Deploy: \"$1\" is not an app name"
  revs="$(deno_revisions "$1" "$n")" || die "Deno Deploy: could not read the revisions of $1"
  printf '%s' "$revs" | jq -r "$DENO_JQ"'.[] | [(.created_at | t | if . then strftime("%Y-%m-%d %H:%M") else "-" end), phase // "-", (.id // "-" | gsub("[^A-Za-z0-9_-]"; ""))] | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tREVISION\n'; cat) | table
}

deno_meta() {
  printf '{"id":"deno","label":"Deno Deploy","noun":"app","deployMeans":"rebuild","defaultOn":false,"keyEnv":["DENO_DEPLOY_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":true,"rollback":false,"logs":true,"preview":false,"deploy":false}}\n' "$DENO_KEYCHAIN"
}

deno_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && deno_key >/dev/null 2>&1; }

deno_has() {
  deno_valid "$1" || return 1
  local l id
  l="$(deno_apps)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select(.slug == $n) | .slug' | head -n 1)"
  [ -n "$id" ] || return 1
  printf '%s\n' "$id"
}

deno_json() {
  local _DENO_KEY=""; _DENO_KEY="$(deno_key 2>/dev/null)" || _DENO_KEY=""
  local apps name revs dom row rows="" tmpd lim n=0 pids=()
  apps="$(deno_apps)" || die "Could not list Deno Deploy apps"
  # Two calls per app, four apps at a time (DEPLOYS_PARALLEL): a file each, read once at the end.
  par_tmp tmpd; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r name; do
    deno_valid "$name" || continue
    n=$((n + 1))
    (
      if revs="$(deno_revisions "$name" 2>&1)"; then dom="$(deno_domain "$name")"; row="$(printf '%s' "$revs" | jq -c --arg n "$name" --arg d "$dom" '{name:$n, revs:., domain:$d}')"
      else row="$(jq -nc --arg n "$name" --arg e "$revs" '{name:$n, revs:[], domain:"", err:$e}')"; fi
      printf '%s\n' "$row" > "$tmpd/$n"
    ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -r '.[].slug // empty')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  printf '%s' "$rows" | jq -s "$DENO_JQ"'
    map(. as $p | ($p.revs | first // null) as $new
      | (if $p.domain == "" then null else $p.domain end) as $d
      | {name:$p.name, id:$p.name, auto:null, deployable:false, paused:false,
         repo:null, ref:null, domain:$d, url:(if $d then "https://" + $d else null end),
         dashboardUrl:"https://console.deno.com",
         lastAt:($new.created_at | t), lastState:($new.status // null), lastSha:null, lastMsg:null,
         fetchError:($p.err // null),
         phase:(if $p.err then null else ($new | phase) end),
         latestId:($new.id // null)})
    | sort_by(.name | ascii_downcase)'
}

# Deno Deploy's v2 API has no call for these.
deno_off() { die "Deno Deploy cannot turn auto-deploy off from here: change the Git integration in the dashboard"; }
deno_rollback() { die "Deno Deploy cannot roll back from here: promote the earlier revision in the dashboard"; }
deno_deploy_json() { die "Deno Deploy cannot deploy from here: its API has no redeploy. Push to the repository or run \"deno deploy\""; }

# deno_cancel <app> <revision>: cancels a build and prints {id, state, phase, message}. A revision does not name its
# app, so it must be in the app's list.
deno_cancel() {
  local p="${1:-}" d="${2:-}" revs out
  deno_valid "$p" && deno_valid_id "$d" || die "Usage: cancel <app> <revision id>"
  revs="$(deno_revisions "$p" 100)" || die "Deno Deploy: could not read the revisions of $p; nothing was canceled"
  [ "$(printf '%s' "$revs" | jq --arg id "$d" 'any(.id == $id)')" = true ] || die "Deno Deploy: revision $d is not one of $p; nothing was canceled"
  out="$(deno_call POST "/revisions/$d/cancel")" || die "Deno Deploy: could not cancel revision $d"
  printf '%s' "$out" | jq -e 'type == "object" and has("id")' >/dev/null 2>&1 || die "Deno Deploy answered without a revision for the cancel of $d"
  printf '%s' "$out" | jq -c --arg i "$d" '{id:$i, state:(.status // "canceling"), phase:"canceled", message:"Deno Deploy is cancelling \($i)"}'
}

# deno_logs <app> [lines] [revision id]: the end of a build log (the newest revision by default).
# The API sends the log as server-sent events ("data: {timestamp, level, message, step}").
deno_logs() {
  local p="${1:-}" n="${2:-200}" d="${3:-}" out revs
  local -x HTTP_ACCEPT="text/event-stream" HTTP_MAX_TIME=20  # read by http_call
  deno_valid "$p" || die "Deno Deploy: \"$p\" is not an app name"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  if [ -z "$d" ]; then
    revs="$(HTTP_ACCEPT=application/json deno_revisions "$p")" || die "Deno Deploy: could not read the revisions of $p"
    d="$(printf '%s' "$revs" | jq -r '.[0].id // empty')"
    [ -n "$d" ] || die "Deno Deploy: $p has no revisions yet"
  fi
  deno_valid_id "$d" || die "Deno Deploy: odd revision id \"$d\""
  out="$(deno_call GET "/revisions/$d/build_logs")" || die "Deno Deploy: could not read the build log of $d"
  printf '%s\n' "$out" | tr -d '\r' | sed -n 's/^data: \{0,1\}//p' | jq -Rr 'fromjson? // {message: .} | if type == "object" then (.message // "") else tostring end
    | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")' | tail -n "$n"
}

# One TSV line from a revision: <id> <phase> <state>.
deno_tsv() { jq -r "$DENO_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(phase)\t\(.status)" end'; }

deno_status() {
  local p="$1" d="${2:-}" m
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
  deno_valid "$1" || die "Deno Deploy: \"$1\" is not an app name"
  revs="$(deno_revisions "$1")" || die "Deno Deploy: could not read the revisions of $1"
  printf '%s' "$revs" | jq -c '.[0] // null' | deno_tsv
}
deno_cli_latest() {
  deno_valid "${1:-}" || die "Deno Deploy: \"${1:-}\" is not an app name"
  deno_revisions "$1" || die "Deno Deploy: could not read the revisions of $1"
}

deno_url() {
  local d=""
  deno_valid "$1" || die "Deno Deploy: \"$1\" is not an app name"
  [ "${2:-}" = --dashboard ] || d="$(deno_domain "$1")"
  if [ -n "$d" ]; then echo "https://$d"; else echo "https://console.deno.com"; fi
}

deno_notice() { echo "Note: since Deno Deploy's v2 API, Deploy Center lists apps, build logs and can cancel a build; it cannot start a deploy or roll back (no such call)."; }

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
  org="$(deno_org 2>/dev/null)" || org=""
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
