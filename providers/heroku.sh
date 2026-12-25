#!/bin/bash
# providers/heroku.sh — the Heroku provider for `deploys` (opt-in: deploys providers enable heroku).
#
# Heroku builds from `git push heroku`, the GitHub integration or a CI that uses the Build API.
# From here the Platform API (api.heroku.com) can read apps and releases, restart the dynos, go
# back to an earlier release and read the log of the newest build. So "deploy" here means
# "restart the dynos on the release that is live"; it never builds new code and takes no commit
# (docs/providers/heroku.md).
#
# Contract (docs/PROVIDERS.md): heroku_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
# A deploy id here is a release id: status follows that release, and while its dynos are still
# starting (or have crashed) the phase says so.
#
# Key: HEROKU_API_KEY (an authorization from `heroku authorizations:create`, ideally with an
# expiry), else the keychain item deploy-center-heroku. It goes to curl on stdin, never as an argument.

HEROKU_KEYCHAIN="deploy-center-heroku${KC_SUFFIX:-}"
HEROKU_API="${HEROKU_API:-https://api.heroku.com}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$HEROKU_API" in https://*) ;; *) echo "Heroku: HEROKU_API must be an https:// address; it is not used" >&2; HEROKU_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F curl_cfg_quote >/dev/null || { _he_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_he_h" ] || . "$_he_h"; unset _he_h; }

heroku_key() {
  local k=""
  # Read once per list (heroku_json): its parallel reads must not each ask the keychain.
  if [ -n "${_HEROKU_KEY:-}" ]; then printf '%s' "$_HEROKU_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of heroku)" || k=""
  elif [ -n "${HEROKU_API_KEY:-}" ]; then k="$HEROKU_API_KEY"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$HEROKU_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Heroku key. Create one with: heroku authorizations:create -d deploy-center -e 31536000   then: pbpaste | deploys heroku set-key (or set HEROKU_API_KEY)" >&2; return 1; }
  printf '%s' "$k"
}

# FEA-078: {"remaining":N,"resetAt":null} from the RateLimit-Remaining header of a header file
# curl wrote (-D); null when there is none. Heroku sends no reset time.
heroku_ratelimit() {
  tr -d '\r' < "$1" 2>/dev/null | awk -F': *' 'tolower($1) == "ratelimit-remaining" && $2 ~ /^[0-9]+$/ { r = $2 }
    END { if (r == "") print "null"; else printf "{\"remaining\":%s,\"resetAt\":null}\n", r }'
}

# heroku_call METHOD PATH [BODY] [RANGE]: the answer on stdout; on failure a reason on stderr, rc 1.
# Own curl code (the API needs its own Accept header and a Range for lists). The key goes to curl on
# stdin; a body goes through a file of our own (0600). Reads are repeated after a 429, a 5xx or no
# answer; a write only after a 429 (which means it was not taken).
heroku_call() {
  local method="$1" path="$2" body="${3:-}" range="${4:-}" key qkey out code try err bodyf="" msg hint="" fix="pbpaste | deploys heroku set-key"
  key="$(heroku_key)" || return 1
  # The key goes into a curl config line: a quote or line break in it (a paste mistake in the environment)
  # must not add directives, so it is escaped, and a control character is refused without a call.
  qkey="$(curl_cfg_quote "$key")" || { echo "Heroku: the key has a line break or control character in it (a paste mistake?): set it again without" >&2; return 1; }
  [ -z "${HEROKU_API_KEY:-}" ] || fix="check HEROKU_API_KEY in the environment"
  local args=(-sS --compressed -A "deploy-center-cli" --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 -X "$method" -H "Accept: application/vnd.heroku+json; version=3" -K -)
  [ -z "$range" ] || args+=(-H "Range: $range")
  if [ -n "$body" ]; then bodyf="$(mktemp)"; printf '%s' "$body" > "$bodyf"; args+=(-H "Content-Type: application/json" --data-binary "@$bodyf"); fi
  # The headers are needed for Retry-After: a file of our own when the caller gave none.
  local hdr="${HEROKU_HEADERS:-}" ownhdr="" wait=""
  [ -n "$hdr" ] || { hdr="$(mktemp)"; ownhdr="$hdr"; }
  args+=(-D "$hdr")
  err="$(mktemp)"
  # Ctrl-C or kill: the temp files (a body can hold an environment value) go too, then the signal's exit status.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  # (single quotes: the handler runs inside this function, where the locals are still set)
  trap 'rm -f "$err" "$bodyf" "$ownhdr"; exit 130' INT
  trap 'rm -f "$err" "$bodyf" "$ownhdr"; exit 143' TERM
  for try in 1 2 3; do
    out="$(printf 'header = "Authorization: Bearer %s"\n' "$qkey" | curl "${args[@]}" -w '\n%{http_code}' "$HEROKU_API$path" 2>"$err")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    case "$code" in
      429) wait="$(http_retry_after "$hdr" 2>/dev/null)"
           # Over a minute asked for: not worth waiting here, the 429 is reported as it is.
           if [ -n "$wait" ] && [ "$wait" -gt 60 ]; then break; fi
           [ "$try" -lt 3 ] && { sleep "${wait:-$((try * 3))}"; continue; } ;;
      5*|000) [ "$method" = GET ] && [ "$try" -lt 3 ] && { sleep $((try * 2 + RANDOM % 3)); continue; } ;;
    esac
    break
  done
  [ "$code" != 000 ] || out="$(tail -n 1 "$err")"
  rm -f "$err" ${bodyf:+"$bodyf"} ${ownhdr:+"$ownhdr"}
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  if [[ "$code" != 2* ]]; then
    msg="$(printf '%s' "$out" | jq -r '.message // empty' 2>/dev/null)" || msg=""
    [ -n "$msg" ] || msg="$(printf '%s' "$out" | tr '\n\r\t' '   ' | cut -c1-200)"
    case "$code" in
      000) hint=" (no answer from Heroku: network or timeout)" ;;
      401) hint=" (the Heroku key is wrong or expired: $fix)" ;;
      403) hint=" (the key may not do this)" ;;
      404) hint=" (not found: renamed or deleted?)" ;;
      422) hint=" (Heroku refused it)" ;;
      429) hint=" (rate limit: try again in a while)" ;;
      5*) hint=" (Heroku had a problem: try again later)" ;;
    esac
    echo "Heroku $method ${path%%\?*} -> HTTP $code$hint${msg:+: $msg}" >&2
    return 1
  fi
  printf '%s' "$out"
}

# Heroku app names: lowercase letters, digits and dashes.
heroku_valid() { case "$1" in ''|-*|*[!a-z0-9-]*) return 1 ;; esac; }

# Every app: Heroku sends 200 per answer and, for more, status 206 with a Next-Range header
# ("id ]<uuid>..; max=200"), which goes back as the Range of the next call (the same one twice ends the read with a reason).
heroku_apps() {
  local out range="" hf pf next rc outer="${HEROKU_HEADERS:-}"
  hf="$(mktemp)"; pf="$(mktemp)"
  while :; do
    : > "$hf"; rc=0
    out="$(HEROKU_HEADERS="$hf" heroku_call GET /apps "" "$range")" || rc=$?
    [ -z "$outer" ] || cp "$hf" "$outer"   # the caller (doctor) reads the rate limit from the last answer, a failed one too
    [ "$rc" = 0 ] || { rm -f "$hf" "$pf"; return 1; }
    printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { rm -f "$hf" "$pf"; echo "Heroku answered without an app list" >&2; return 1; }
    printf '%s\n' "$out" >> "$pf"   # pages go to a file: a long list must not travel as one argument
    next="$(tr -d '\r' < "$hf" | awk 'tolower($1) == "next-range:" { $1 = ""; sub(/^ +/, ""); print }' | tail -n 1)"
    [ -n "$next" ] || break
    case "$next" in *[!A-Za-z0-9\ \]\[.\;=,:_-]*) rm -f "$hf" "$pf"; echo "Heroku sent a Next-Range that cannot be used" >&2; return 1 ;; esac
    [ "$next" != "$range" ] || { rm -f "$hf" "$pf"; echo "Heroku repeats a Next-Range; not all apps were read" >&2; return 1; }
    range="$next"
  done
  jq -sc 'add' "$pf"; rc=$?
  rm -f "$hf" "$pf"
  return "$rc"
}

# heroku_web_url <app>: the app's address from GET /apps/<app> (one call, not the whole app list); empty when unknown.
heroku_web_url() {
  local a
  a="$(heroku_call GET "/apps/$1")" || return 1
  printf '%s' "$a" | jq -r 'if type == "object" then .web_url // empty else empty end' 2>/dev/null | sed 's#/*$##'
}

# The newest releases of an app, newest first.
heroku_releases() {  # heroku_releases <app> [n]
  local out
  out="$(heroku_call GET "/apps/$1/releases" "" "version ..; order=desc,max=${2:-10}")" || return 1
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Heroku answered without a release list for $1" >&2; return 1; }
  printf '%s' "$out"
}

HEROKU_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif . == "pending" then "building"
    elif . == "succeeded" then "ready"
    elif . == "failed" then "failed"
    else null end;
  def sha: ((.description // "") | capture("^Deploy (?<s>[0-9a-f]{7,40})$")? | .s) // null;
  # rb_from($all; $i): the index of the release whose code release $i runs. A rollback release has no sha of its
  # own ("Rollback to v5"): follow it to v5 (and on, if v5 is one too); null when v5 is not among $all.
  def rb_from($all; $i): (($all[$i].description // "") | (capture("^Roll ?back to v(?<v>[0-9]+)"; "i") | .v | tonumber) // null) as $v
    | if $v == null then $i else ([$all | to_entries[] | select(.value.version == $v and .key > $i) | .key][0]) as $j
      | if $j == null then null else rb_from($all; $j) end end;
'

heroku_meta() {
  printf '{"id":"heroku","label":"Heroku","noun":"app","deployMeans":"restart","defaultOn":false,"keyEnv":["HEROKU_API_KEY"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":false,"rollback":true,"logs":true,"preview":false}}\n' "$HEROKU_KEYCHAIN"
}

heroku_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && heroku_key >/dev/null 2>&1; }

heroku_has() {
  local o
  heroku_valid "$1" || return 1
  o="$(has_call heroku_call GET "/apps/$1")" || return $?
  printf '%s' "$o" | jq -er '.name // empty' || return 1
}

heroku_json() {
  local _HEROKU_KEY=""; _HEROKU_KEY="$(heroku_key 2>/dev/null)" || _HEROKU_KEY=""
  local apps name rel rows="" row tmpd lim n=0 pids=()
  apps="$(heroku_apps)" || die "Could not list Heroku apps"
  # One call (or two) per item, four items at a time (DEPLOYS_PARALLEL): a file each, read once at the end.
  par_tmp tmpd; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    (
      if rel="$(heroku_releases "$name" 10 2>&1)"; then
        # Ten releases without one that has code and succeeded (config changes): look further back once.
        if printf '%s' "$rel" | jq -e 'length >= 10 and all(.[]; .status != "succeeded" or .slug == null)' >/dev/null 2>&1; then
          more="$(heroku_releases "$name" 200 2>/dev/null)" && rel="$more"
        fi
        row="$(jq -nc --arg n "$name" --argjson r "$rel" '{name:$n, rel:$r}')"
      else row="$(jq -nc --arg n "$name" --arg e "$rel" '{name:$n, rel:[], err:$e}')"; fi
      printf '%s\n' "$row" > "$tmpd/$n"
    ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -r '.[].name')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  # The app list through a file, not --argjson: a large account would pass the argument size limit.
  jq -n --slurpfile appsf <(printf '%s' "$apps") --slurpfile rows <(printf '%s' "$rows") "$HEROKU_JQ"'($appsf[0] // []) as $apps |
    ($rows | map({(.name): .}) | add // {}) as $by
    | [$apps[] | . as $a | ($by[$a.name] // {rel:[]}) as $x | ($x.rel[0] // {}) as $new
      | ([$x.rel[] | select(.status == "succeeded")][0] // {}) as $live
      # The code that is live: from the current release (a rollback followed to where it went), not the newest
      # deploy that succeeded, which after a rollback is the one rolled back from.
      | ((($x.rel | map(.current == true) | index(true)) // ([$x.rel[] | .status == "succeeded"] | index(true))) as $li
         | if $li == null then null else rb_from($x.rel; $li) end) as $from
      | (if $from == null then null else ([$x.rel[$from:][] | select(.status == "succeeded") | sha | select(. != null)][0] // null) end) as $lsha
      | {name:$a.name, id:$a.name, auto:null, deployable:true, paused:($a.maintenance // false),
         repo:null, ref:null,
         domain:(($a.web_url // "") | sub("^https?://";"") | sub("/.*$";"") | if . == "" then null else . end),
         url:($a.web_url // null | if . then rtrimstr("/") else null end),
         dashboardUrl:("https://dashboard.heroku.com/apps/" + $a.name),
         lastAt:($new.created_at | t), lastState:($new.status // null),
         lastSha:$lsha, lastMsg:($live.description // null),
         fetchError:($x.err // null), phase:(if $x.err then null else ($new.status | phase) end),
         latestId:($new.id // null)}]
    | sort_by(.name | ascii_downcase)'
}

heroku_off() { die "Heroku cannot turn auto-deploy off from here: disconnect GitHub in the app's Deploy tab"; }
heroku_cancel() { die "Heroku cannot cancel a release from here"; }

# One TSV line from a release: its phase, made worse by what the dynos do. A release that
# succeeded while the dynos are still starting is still building, and crashed dynos are a failure.
heroku_line() {  # heroku_line <app> <release json>
  local rel="$2" ph dy st
  ph="$(printf '%s' "$rel" | jq -r "$HEROKU_JQ"'.status | phase // ""')"
  st="$(printf '%s' "$rel" | jq -r '.status')"
  if [ "$ph" = ready ]; then
    dy="$(heroku_call GET "/apps/$1/dynos" 2>/dev/null)" || dy=""
    if ! printf '%s' "$dy" | jq -es '.[0] | type == "array"' >/dev/null 2>&1; then ph=building; st="dynos unknown"   # not read is not "up"
    else
      if printf '%s' "$dy" | jq -e '[.[] | select(.type != "run")] | any(.[]; .state == "crashed")' >/dev/null 2>&1; then ph=failed; st="crashed"
      elif printf '%s' "$dy" | jq -e '[.[] | select(.type != "run")] | any(.[]; .state == "starting" or .state == "restarting")' >/dev/null 2>&1; then ph=building; st="starting"
      else
        # Just restarted: the old dynos may still say "up". Done only when every dyno is newer than the
        # newest one from before (Heroku's times on both sides, so this Mac's clock does not matter).
        local mark="" mid="" mat=""
        mark="$(cat "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/heroku-restart-$1" 2>/dev/null)" || mark=""
        read -r mid mat <<< "$mark"
        if [ -n "$mat" ] && [ "$mid" = "$(printf '%s' "$rel" | jq -r .id)" ] \
          && printf '%s' "$dy" | jq -e --arg t "$mat" 'any(.[]; (.created_at // "") != "" and .created_at <= $t)' >/dev/null 2>&1; then ph=building; st="restarting"; fi
      fi
    fi
  fi
  printf '%s' "$rel" | jq -r --arg ph "$ph" --arg st "$st" '"\(.id)\t\($ph)\t\($st)"'
}

heroku_status() {
  local app="$1" d="${2:-}" r
  heroku_valid "$app" && [ -n "$d" ] || die "Usage: status <app> <release id>"
  case "$d" in *[!A-Za-z0-9-]*) die "Heroku: \"$d\" is not a release id" ;; esac
  r="$(heroku_call GET "/apps/$app/releases/$d")" || die "Heroku: could not read release $d"
  printf '%s' "$r" | jq -e 'type == "object" and has("id") and has("status")' >/dev/null 2>&1 || die "Heroku answered without a release for $d"
  heroku_line "$app" "$r"
}
heroku_cli_status() {
  heroku_valid "${1:-}" && [ -n "${2:-}" ] || die "Usage: status <app> <release id>"
  case "$2" in *[!A-Za-z0-9-]*) die "Heroku: \"$2\" is not a release id" ;; esac
  heroku_call GET "/apps/$1/releases/$2" || die "Heroku: could not read release $2"
}

heroku_latest() {
  local rel
  heroku_valid "$1" || die "Heroku: \"$1\" is not an app name"
  rel="$(heroku_releases "$1" 1)" || die "Heroku: could not read the releases of $1"
  rel="$(printf '%s' "$rel" | jq -c '.[0] // empty')"
  [ -n "$rel" ] || { printf 'none\t\tnone\n'; return 0; }
  heroku_line "$1" "$rel"
}
heroku_cli_latest() {
  local rel
  heroku_valid "${1:-}" || die "Heroku: \"${1:-}\" is not an app name"
  rel="$(heroku_releases "$1" 1)" || die "Heroku: could not read the releases of $1"
  printf '%s' "$rel" | jq '.[0] // null'
}

# heroku_deploy_json <app>: restart all dynos (the release that is live stays). The id is that release.
heroku_deploy_json() {
  local app="${1:-}" rel id lock="" url
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Heroku cannot deploy a preview from here" ;;
      --sha) die "Heroku cannot deploy a given commit from here: it restarts the release that is live" ;;
      --no-cache) die "Heroku cannot build without a cache from here: it restarts the release that is live" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <app>" ;;
    esac; shift
  done
  heroku_valid "$app" || die "Heroku: \"$app\" is not an app name"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "heroku-$app")" || exit 1; fi
  rel="$(heroku_releases "$app" 5)" || { rm -f "$lock"; die "Heroku: could not read the releases of $app"; }
  id="$(printf '%s' "$rel" | jq -r '([.[] | select(.current == true)][0] // .[0] // {}).id // empty')"
  [ -n "$id" ] || { rm -f "$lock"; die "Heroku: $app has no release yet; there is nothing to restart"; }
  local before cfg="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"
  before="$(heroku_call GET "/apps/$app/dynos" 2>/dev/null | jq -r '[.[].created_at // empty] | max // empty' 2>/dev/null)" || before=""
  start_post heroku_call DELETE "/apps/$app/dynos" >/dev/null || { start_unlock "$lock"; die "Heroku: could not restart the dynos of $app"; }
  [ -z "$before" ] || { mkdir -p "$cfg" && printf '%s %s\n' "$id" "$before" > "$cfg/heroku-restart-$app"; } 2>/dev/null || true
  echo "Heroku: restarting the dynos of $app (same release, no new build)" >&2
  url="$(heroku_web_url "$app" 2>/dev/null)" || url=""
  jq -nc --arg id "$id" --arg u "$url" '{id:$id, url:(if $u == "" then null else $u end), state:"restarting", phase:"building"}'
}

# heroku_history <app> [n]: the last n releases as a table for `deploys history`. TRIGGER is read
# from the description (deploy, rollback, config, addon, restart, other); the description itself
# is not printed (it can name config vars). LIVE marks the current release.
heroku_history() {
  local n="${2:-20}" rel
  heroku_valid "$1" || die "Not a Heroku app name: $1"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  rel="$(heroku_releases "$1" "$n")" || die "Heroku: could not read the releases of $1"
  printf '%s' "$rel" | jq -r "$HEROKU_JQ"'.[] | (.description // "") as $d
    | [(.created_at | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"), ((sha // "") | .[0:7]),
       (if .version then "v\(.version)" else "" end),
       (if ($d | test("^Deploy ")) then "deploy" elif ($d | test("^Roll ?back"; "i")) then "rollback"
        elif ($d | test("config var"; "i")) then "config" elif ($d | test("^(Attach|Detach|Update) "; "")) then "addon"
        elif ($d | test("restart"; "i")) then "restart" else "other" end),
       (if .current == true then "yes" else "" end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tRELEASE\tTRIGGER\tLIVE\n'; cat) | table
}

# heroku_rollback_target <app>: the release a rollback goes back to (reads only), as
# {id, sha, createdAt, wasLive, liveId, version}: the next older release that succeeded and has code, after
# the one that is live. heroku_rollback uses it, so `deploys rollback --dry-run` names the same one.
heroku_rollback_target() {
  local app="${1:-}" rel t
  heroku_valid "$app" || die "Heroku: \"$app\" is not an app name"
  rel="$(heroku_releases "$app" 20)" || die "Heroku: could not read the releases of $app"
  t="$(printf '%s' "$rel" | jq -c "$HEROKU_JQ"'(map(.current == true) | index(true)) as $c
    | ($c // ([.[] | .status == "succeeded"] | index(true))) as $live
    | . as $all
    # a rollback release says where it went ("Rollback to v5"): go on from there, not from the release it left
    | def from($i): (($all[$i].description // "") | (capture("^Roll ?back to v(?<v>[0-9]+)"; "i") | .v | tonumber) // null) as $v
        | if $v == null then $i else ([$all | to_entries[] | select(.value.version == $v and .key > $i) | .key][0]) as $j
          | if $j == null then ([$all | to_entries[] | select((.value.version // 0) > $v) | .key] | last // $i) else from($j) end end;
      if $live == null then empty else .[$live] as $l | ([.[(from($live) + 1):][] | select(.status == "succeeded" and .slug != null)][0] // empty)
      | {id, sha:sha, createdAt:(.created_at | t), wasLive:true, liveId:($l.id // null), version} end')"
  [ -n "$t" ] || die "Heroku: $app has no earlier release to go back to"
  printf '%s\n' "$t"
}

# Back to the release before the one that is live (heroku_rollback_target). Heroku makes it a new release
# (a new version number).
heroku_rollback() {
  local app="$1" target id v out lock=""
  if declare -F start_lock >/dev/null; then heroku_valid "$app" || die "Heroku: \"$app\" is not an app name"; lock="$(start_lock "heroku-$app")" || exit 1; fi
  if [ -n "${2:-}" ]; then
    heroku_valid "$app" || die "Heroku: \"$app\" is not an app name"
    case "$2" in -*|*[!A-Za-z0-9-]*) rm -f "$lock"; die "Not a release id or version: $2" ;; esac
    id="${2#v}"; v="$id"
  else
    target="$(heroku_rollback_target "$app")" || { rm -f "$lock"; exit 1; }
    id="$(printf '%s' "$target" | jq -r .id)"; v="$(printf '%s' "$target" | jq -r '.version // "?"')"
  fi
  out="$(start_post heroku_call POST "/apps/$app/releases" "$(jq -nc --arg r "$id" '{release:$r}')")" || { start_unlock "$lock"; die "Heroku: could not roll $app back"; }
  printf '%s' "$out" | jq -c --arg a "$app" --arg v "$v" "$HEROKU_JQ"'{id, state:(.status // "pending"), phase:((.status // "pending") | phase), version:.version,
    message:"Heroku: \($a) is going back to \(if ($v | test("^[0-9]+$")) then "v" else "release " end)\($v) (a new release)"}' 2>/dev/null || die "Heroku answered without a release for the rollback"
}

# heroku_logs <app> <lines> [ignored]: the end of the newest build's log (builds made through the
# Build API: `git push`, the GitHub integration, a CI). The runtime log is `heroku logs`.
heroku_logs() {
  local app="$1" lines="${2:-200}" b id r
  heroku_valid "$app" || die "Heroku: \"$app\" is not an app name"
  # jq's .[-0:] is the whole array, and 08 is no number to $((…)): 0 is refused, the rest read in base 10.
  case "$lines" in ''|*[!0-9]*) die "Usage: logs <app> <lines>" ;; esac
  lines=$((10#$lines)); [ "$lines" -gt 0 ] || die "lines must be a number, 1 or more"
  b="$(heroku_call GET "/apps/$app/builds" "" "created_at ..; order=desc,max=1")" || die "Heroku: could not read the builds of $app"
  id="$(printf '%s' "$b" | jq -r 'if type == "array" then .[0].id // empty else empty end' 2>/dev/null)"
  [ -n "$id" ] || die "Heroku: $app has no build with a log (it was deployed by container or has not been built yet)"
  r="$(heroku_call GET "/apps/$app/builds/$id/result")" || die "Heroku: could not read the log of build $id"
  printf '%s' "$r" | jq -r --argjson n "$lines" '(.lines // []) | map((.line // "") | rtrimstr("\n")) | .[-$n:] | .[]'
}

heroku_url() {
  local u
  heroku_valid "$1" || die "Heroku: \"$1\" is not an app name"
  if [ "${2:-}" = --dashboard ]; then echo "https://dashboard.heroku.com/apps/$1"; return 0; fi
  u="$(heroku_web_url "$1")" || die "Heroku: could not read $1"
  echo "${u:-https://$1.herokuapp.com}"
}

heroku_setup_hint() { echo "heroku authorizations:create -d deploy-center -e 31536000, then: pbpaste | deploys heroku set-key   (or set HEROKU_API_KEY)"; }

heroku_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the key in: pbpaste | deploys heroku set-key"
  key_shape_ok "$key" || die "That does not look like a Heroku key"
  ( HEROKU_API_KEY="$key"; key_of() { printf '%s' "$HEROKU_API_KEY"; }; heroku_apps >/dev/null ) || die "Heroku did not accept that key; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$HEROKU_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The key works, but could not be saved in the keychain"
  echo "Heroku key saved and working."
}

heroku_doctor() {
  local src="missing" ok=false err="" n=null e h rl=null
  if [ -n "${HEROKU_API_KEY:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${HEROKU_API_KEY_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$HEROKU_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"; h="$(mktemp)"
    if n="$(HEROKU_HEADERS="$h" heroku_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rl="$(heroku_ratelimit "$h")"; rm -f "$e" "$h"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --argjson rl "${rl:-null}" \
    '{provider:"heroku", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end), apps:$n, expiresAt:null, rateLimit:$rl,
      warning:(if ($rl != null and $rl.remaining < 450) then "rate limit nearly used up: \($rl.remaining) of about 4500 requests left this hour" else null end)}'
}
