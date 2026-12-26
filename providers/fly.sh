#!/bin/bash
# providers/fly.sh — the Fly.io provider for `deploys` (opt-in: deploys providers enable fly).
#
# Fly.io has no build-on-push of its own: `fly deploy` (or your CI) builds and ships an image.
# What the Machines API (api.machines.dev) can do from here is read the apps and their machines
# and restart the running machines on the image they already have. So "deploy" here means
# "restart the running machines", never "build new code" (docs/providers/fly.md).
#
# Contract (docs/PROVIDERS.md): fly_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: FLY_API_TOKEN (a deploy or org token), else the keychain item deploy-center-fly.
# The token goes to curl on stdin (lib/http.sh), never as an argument. Organization: FLY_ORG, else
# "fly_org" in <config>/fly.json, else "personal".

FLY_KEYCHAIN="deploy-center-fly${KC_SUFFIX:-}"
FLY_API="${FLY_API:-https://api.machines.dev/v1}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$FLY_API" in https://*) ;; *) echo "Fly.io: FLY_API must be an https:// address; it is not used" >&2; FLY_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _fly_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_fly_h" ] || . "$_fly_h"; unset _fly_h; }

fly_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

fly_key() {
  local k=""
  # Read once per list (fly_json): its parallel reads must not each ask the keychain.
  if [ -n "${_FLY_KEY:-}" ]; then printf '%s' "$_FLY_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of fly)" || k=""
  elif [ -n "${FLY_API_TOKEN:-}" ]; then k="$FLY_API_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$FLY_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Fly.io token. Create one with: fly tokens create org   then: pbpaste | deploys fly set-key (or set FLY_API_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# The organization whose apps are listed.
fly_org() {
  local o="${FLY_ORG:-}" f
  if [ -z "$o" ]; then f="$(fly_config_dir)/fly.json"; [ ! -f "$f" ] || o="$(jq -r '.org // empty' "$f" 2>/dev/null)" || { echo "Fly.io: $f is not valid JSON" >&2; return 1; }; fi
  o="${o:-personal}"
  case "$o" in *[!A-Za-z0-9_-]*) echo "Fly.io: \"$o\" is not an organization slug" >&2; return 1 ;; esac
  printf '%s' "$o"
}

# fly_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
# In a subshell, so http_call's die returns 1 here; its "Error: " is dropped.
fly_call() {
  local k e rc=0 fix="pbpaste | deploys fly set-key"
  declare -F http_call >/dev/null || { echo "Fly.io: lib/http.sh is missing" >&2; return 1; }
  k="$(fly_key)" || return 1
  [ -z "${FLY_API_TOKEN:-}" ] || fix="check FLY_API_TOKEN in the environment"
  # A token made by `fly tokens create` starts with "FlyV1 " and goes in as it is.
  local auth="Authorization: Bearer $k"
  case "$k" in "FlyV1 "*) auth="Authorization: $k" ;; esac
  # shellcheck disable=SC2034  # read by http_call
  local HTTP_AUTH="$auth" HTTP_FIX="$fix"
  e="$(mktemp)"
  ( http_call "Fly.io" "$1" "$FLY_API$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# Fly app names are lowercase letters, digits and dashes.
fly_valid() { case "$1" in ''|-*|*[!a-z0-9-]*) return 1 ;; esac; }

# jq helpers. A machine state is mapped to a phase; stopped, suspended and archived machines are normal
# on Fly (autostop), so they count as ready. A state not listed here has no phase, never "ready".
# https://fly.io/docs/machines/machine-states/
FLY_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif . == "failed" or . == "launch_failed" then "failed"
    elif test("^(creating|created|starting|restarting|replacing|updating|stopping|migrating|launching)$") then "building"
    elif test("^(destroying|destroyed|replaced|migrated)$") then "canceled"
    elif test("^(started|stopped|suspending|suspended|archived)$") then "ready"
    else null end;
  # A stopped machine is normal (autostop) unless its last exit was a crash nobody asked for.
  def crashed: (.state == "stopped") and ([(.events // [])[] | select(.type == "exit")] | max_by(.timestamp // 0)
      | (.request.exit_event // empty) | (.requested_stop != true) and ((.exit_code // 0) != 0 or .oom_killed == true)) // false;
  # A started machine whose health check is critical does not serve: failed, not ready.
  def unhealthy: (.state == "started") and ([(.checks // [])[] | select(.status == "critical")] | length > 0);
  def mphase: if crashed or unhealthy then "failed" else (.state | phase) end;
  def live: map(select((.state // "") | test("^(destroying|destroyed|replaced|migrated)$") | not));
'

fly_meta() {
  printf '{"id":"fly","label":"Fly.io","noun":"app","deployMeans":"restart","defaultOn":false,"keyEnv":["FLY_API_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n' "$FLY_KEYCHAIN"
}

fly_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && fly_key >/dev/null 2>&1; }

fly_apps() {
  local org out
  org="$(fly_org)" || return 1
  out="$(fly_call GET "/apps?org_slug=$org")" || return 1
  printf '%s' "$out" | jq -e '.apps | type == "array"' >/dev/null 2>&1 || { echo "Fly.io answered without an app list" >&2; return 1; }
  printf '%s' "$out"
}

fly_machines() {  # fly_machines <app>: the machines as a JSON array
  local out
  out="$(fly_call GET "/apps/$1/machines")" || return 1
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Fly.io answered without a machine list for $1" >&2; return 1; }
  printf '%s' "$out"
}

fly_has() {
  fly_valid "$1" || return 1
  local o
  o="$(has_call fly_call GET "/apps/$1")" || return $?
  printf '%s' "$o" | jq -er '.name // empty' || return 1
}

fly_json() {
  local _FLY_KEY=""; _FLY_KEY="$(fly_key 2>/dev/null)" || _FLY_KEY=""
  local apps name ms rows="" row tmpd lim n=0 pids=()
  apps="$(fly_apps)" || die "Could not list Fly.io apps"
  # One call (or two) per item, four items at a time (DEPLOYS_PARALLEL): a file each, read once at the end.
  par_tmp tmpd; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    (
      if ms="$(fly_machines "$name" 2>&1)"; then row="$(printf '%s' "$ms" | jq -c --arg n "$name" '{name:$n, ms:.}')"
      else row="$(jq -nc --arg n "$name" --arg e "$ms" '{name:$n, ms:[], err:$e}')"; fi
      printf '%s\n' "$row" > "$tmpd/$n"
    ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(printf '%s' "$apps" | jq -r '.apps[].name')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  printf '%s' "$rows" | jq -s "$FLY_JQ"'
    map(. as $a | ($a.ms | live) as $m
      | ($m | sort_by(.updated_at // "") | last // {}) as $new
      | ([$m[] | mphase]) as $ph
      | ([$m[] | select(.state == "started")] | length) as $up
      | ([$m[] | select(.state == "stopped" or .state == "suspended" or .state == "archived") | select(crashed | not)] | length) as $idle
      # deploy restarts the running machines, or starts the stopped ones (autostop is normal on Fly,
      # an app that is all stopped is not "paused"): with neither there is nothing it can do.
      | {name:$a.name, id:$a.name, auto:false, deployable:($up > 0 or $idle > 0),
         paused:false,
         repo:null, ref:null, domain:($a.name + ".fly.dev"), url:("https://" + $a.name + ".fly.dev"),
         dashboardUrl:("https://fly.io/apps/" + $a.name),
         lastAt:($new.updated_at | t), lastState:($new.state // null), lastSha:null,
         lastMsg:([(($new.config.metadata.fly_release_version // null) | if . then "release v\(.)" else empty end),
                   ($new.image_ref // {} | if (.repository // "") != "" then "image \(.repository):\(.tag // ((.digest // "") | .[0:19]))" else empty end)] | if length > 0 then join(", ") else null end),
         fetchError:(.err // null),
         phase:(if .err then null elif ($ph | length) == 0 then null
                elif ($ph | index("failed")) then "failed" elif ($ph | index("building")) then "building"
                elif any($ph[]; . == null) then null
                elif ($ph | index("canceled")) and (($ph | unique | length) == 1) then "canceled" else "ready" end),
         latestId:($new.id // null)})
    | sort_by(.name | ascii_downcase)'
}

# Fly has no push-build to switch off: an app deploys when `fly deploy` runs.
fly_off() { die "Fly.io cannot turn auto-deploy off: change the workflow that runs \`fly deploy\`, or turn auto-deploy off in the app's deployment settings in the dashboard"; }
fly_cancel() { die "Fly.io cannot cancel a restart from here"; }
fly_rollback() { die "Fly.io cannot roll back from here: use \`fly releases\` and \`fly deploy --image <earlier image>\`"; }
fly_logs() { die "Fly.io cannot show logs from here: use \`fly logs -a $1\`$(log_page fly "${1:-}")"; }

# The API's wait takes at most 60 s: a longer FLY_WAIT_SECS asks again. curl waits 15 s longer, so a
# slow start is not read as "no answer" and asked again.
fly_wait_started() {  # fly_wait_started <app> <machine> <seconds>
  local left="$3" t out
  while :; do
    t="$left"; [ "$t" -le 60 ] || t=60
    out="$(HTTP_MAX_TIME=$((t + 15)) fly_call GET "/apps/$1/machines/$2/wait?state=started&timeout=$t" 2>&1)" && return 0
    left=$((left - t)); [ "$left" -gt 0 ] || { printf '%s\n' "$out"; return 1; }
  done
}

# Started is not healthy: waits until no health check of the machine is failing. No checks, or the
# machine cannot be read: nothing to wait for.
fly_checks_pass() {  # fly_checks_pass <app> <machine> <seconds>
  local end=$((SECONDS + $3)) m
  while :; do
    m="$(fly_call GET "/apps/$1/machines/$2" 2>/dev/null)" || return 0
    printf '%s' "$m" | jq -e 'any(.checks[]?; .status != "passing")' >/dev/null 2>&1 || return 0
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 3
  done
}

# fly_deploy_json <app>: restart the machines that are running, one after another, on the image
# they have. The id is the first machine; its state is what `status` follows.
fly_deploy_json() {
  local app="${1:-}" ms ids first id lock="" n=0 done_="" out verb=restart group="" waitsecs
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --group) shift; group="${1:-}"
        case "$group" in ''|*[!A-Za-z0-9_.-]*) die "Fly.io: --group needs a process group name (letters, digits, - _ .)" ;; esac ;;
      --preview) die "Fly.io cannot deploy a preview from here" ;;
      --sha) die "Fly.io cannot deploy a given commit from here: it restarts the image the machines have" ;;
      --no-cache) die "Fly.io cannot build without a cache from here: it restarts the image the machines have" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <app> [--group <process group>]" ;;
    esac; shift
  done
  # How long one machine may take to start again: FLY_WAIT_SECS, 1 to 600 (default 60).
  waitsecs="${FLY_WAIT_SECS:-60}"
  case "$waitsecs" in ''|*[!0-9]*) die "FLY_WAIT_SECS must be a number of seconds (1 to 600)" ;; esac
  [ "$waitsecs" -ge 1 ] && [ "$waitsecs" -le 600 ] || die "FLY_WAIT_SECS must be a number of seconds (1 to 600)"
  fly_valid "$app" || die "Fly.io: \"$app\" is not an app name"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "fly-$app")" || exit 1; fi
  ms="$(fly_machines "$app")" || { rm -f "$lock"; die "Fly.io: could not read the machines of $app"; }
  # --group: only the machines of that process group (web, worker, cron ...), not the whole app.
  if [ -n "$group" ]; then
    ms="$(printf '%s' "$ms" | jq -c --arg g "$group" 'map(select((.config.metadata.fly_process_group // "") == $g))')"
    [ "$(printf '%s' "$ms" | jq 'length')" != 0 ] || { rm -f "$lock"; die "Fly.io: $app has no machine in the process group \"$group\""; }
  fi
  ids="$(printf '%s' "$ms" | jq -r '.[] | select(.state == "started") | .id')"
  # Autostop leaves an idle app with every machine stopped: then start those (not the crashed ones).
  if [ -z "$ids" ]; then
    verb=start
    ids="$(printf '%s' "$ms" | jq -r "$FLY_JQ"'.[] | select(.state == "stopped" or .state == "suspended" or .state == "archived") | select(crashed | not) | .id')"
  fi
  [ -n "$ids" ] || { rm -f "$lock"; die "Fly.io: $app has no running or stopped machine to restart"; }
  first="$(printf '%s\n' "$ids" | head -n 1)"
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    case "$id" in *[!A-Za-z0-9]*) rm -f "$lock"; die "Fly.io: odd machine id \"$id\"" ;; esac
    if ! out="$(start_post fly_call POST "/apps/$app/machines/$id/$verb" 2>&1)"; then
      start_unlock "$lock"; die "Fly.io: ${verb}ing machine $id of $app failed${done_:+ (restarted before: $done_)}: $out"
    fi
    done_="${done_:+$done_ }$id"; n=$((n + 1))
    # The next one only when this one runs again: restarting all at once could leave nothing serving.
    if ! out="$(fly_wait_started "$app" "$id" "$waitsecs" 2>&1)"; then
      die "Fly.io: machine $id of $app did not start again (restarted: $done_); the others were left running: $out"
    fi
    fly_checks_pass "$app" "$id" "$waitsecs" || { die "Fly.io: machine $id of $app runs, but its health checks do not pass (restarted: $done_); the others were left running"; }
  done <<< "$ids"
  echo "Fly.io: ${verb}ed $n machine(s) of $app on the image they have (no new build)" >&2
  local cfg="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"
  { mkdir -p "$cfg" && printf '%s\n' "$done_" > "$cfg/fly-restart-$app"; } 2>/dev/null || true
  jq -nc --arg id "$first" --arg u "https://$app.fly.dev" --argjson n "$n" \
    '{id:$id, url:$u, state:"restarting", phase:"building", machines:$n}'
}

# One TSV line from a machine: <id> <phase> <state>.
fly_tsv() { jq -r "$FLY_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(mphase // "")\t\(.state)" end'; }

fly_status() {
  local app="$1" d="${2:-}" m
  fly_valid "$app" && [ -n "$d" ] || die "Usage: status <app> <machine id>"
  case "$d" in *[!A-Za-z0-9]*) die "Fly.io: odd machine id \"$d\"" ;; esac
  m="$(fly_call GET "/apps/$app/machines/$d")" || die "Fly.io: could not read machine $d"
  printf '%s' "$m" | jq -e 'type == "object" and has("id") and has("state")' >/dev/null 2>&1 || die "Fly.io answered without a machine for $d"
  # The id of a restart stands for every machine it restarted: ready only when all of them are.
  local rest o line worst
  rest="$(cat "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/fly-restart-$app" 2>/dev/null)" || rest=""
  worst="$(printf '%s\n' "$m" | fly_tsv)"
  case "$rest " in "$d "*)
    for o in ${rest#"$d"}; do
      case "$o" in *[!A-Za-z0-9]*) continue ;; esac
      case "$(printf '%s' "$worst" | cut -f2)" in failed) break ;; esac
      line="$(fly_call GET "/apps/$app/machines/$o" | fly_tsv)" || die "Fly.io: could not read machine $o"
      case "$(printf '%s' "$line" | cut -f2)" in
        failed) worst="$d$(printf '\t%s\t%s' failed "$(printf '%s' "$line" | cut -f3)")" ;;
        building) worst="$d$(printf '\t%s\t%s' building "$(printf '%s' "$line" | cut -f3)")" ;;
        "") worst="$d$(printf '\t\t%s' "$(printf '%s' "$line" | cut -f3)")" ;;
      esac
    done ;;
  esac
  printf '%s\n' "$worst"
}
fly_cli_status() {
  fly_valid "${1:-}" && [ -n "${2:-}" ] || die "Usage: status <app> <machine id>"
  case "$2" in *[!A-Za-z0-9]*) die "Fly.io: odd machine id \"$2\"" ;; esac
  fly_call GET "/apps/$1/machines/$2" || die "Fly.io: could not read machine $2"
}

fly_latest() {
  local ms
  fly_valid "$1" || die "Fly.io: \"$1\" is not an app name"
  ms="$(fly_machines "$1")" || die "Fly.io: could not read the machines of $1"
  printf '%s' "$ms" | jq -c "$FLY_JQ"'live | sort_by(.updated_at // "") | last // null' | fly_tsv
}
fly_cli_latest() {
  fly_valid "${1:-}" || die "Fly.io: \"${1:-}\" is not an app name"
  fly_machines "$1" || die "Fly.io: could not read the machines of $1"
}

fly_url() {
  fly_valid "$1" || die "Fly.io: \"$1\" is not an app name"
  if [ "${2:-}" = --dashboard ]; then echo "https://fly.io/apps/$1"; else echo "https://$1.fly.dev"; fi
}

fly_setup_hint() { echo "fly tokens create org, then: pbpaste | deploys fly set-key   (or set FLY_API_TOKEN; FLY_ORG names the organization, default personal)"; }

fly_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys fly set-key"
  key_shape_ok "$key" || die "That does not look like a Fly.io token"   # "FlyV1 <token>" has one space and is fine
  ( FLY_API_TOKEN="$key"; key_of() { printf '%s' "$FLY_API_TOKEN"; }; fly_apps >/dev/null ) || die "Fly.io did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$FLY_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Fly.io token saved and working."
}

fly_doctor() {
  local src="missing" ok=false err="" n=null e org=""
  org="$(fly_org 2>/dev/null)" || org=""
  if [ -n "${FLY_API_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${FLY_API_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$FLY_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ] && [ -n "$org" ]; then
    e="$(mktemp)"
    if n="$(fly_apps 2>"$e" | jq '.apps | length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --arg org "$org" \
    '{provider:"fly", key:$src, keyOk:$ok, org:(if $org == "" then null else $org end),
      error:(if $err == "" then null else $err end), apps:$n, expiresAt:null, rateLimit:null}'
}
