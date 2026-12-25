# shellcheck shell=bash
# shellcheck disable=SC2154  # CONFIG_DIR, USER and the helpers come from `deploys`.
# Render, through an API key: RENDER_API_KEY, or the macOS keychain (`deploys render set-key`).
# Sourced by `deploys`; the contract is in docs/PROVIDERS.md. A service's id is its srv-/crn- id.

# Run on its own, without deploys: lib/http.sh's helper for how many reads run at once (deploys has the full one).
declare -F parallel_limit >/dev/null || parallel_limit() { printf '%s' "${DEPLOYS_PARALLEL:-$1}"; }
declare -F par_fn >/dev/null || {
  PAR_FNS=(); par_fn() { PAR_FNS=(${PAR_FNS[@]+"${PAR_FNS[@]}"} "$@"); }
  # shellcheck disable=SC2163  # export -f of each function par_fn named
  xargs_par() { ( local f; for f in ${PAR_FNS[@]+"${PAR_FNS[@]}"}; do export -f "$f"; done; exec xargs "$@" ); }
}
_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
RENDER_API="https://api.render.com/v1"
RENDER_KEYCHAIN_SERVICE="deploy-center-render"
# The name the key was stored under before Deploy Center had its own. Still read, and removed by forget-key.
RENDER_LEGACY_KEYCHAIN_SERVICE="render-api-key"
export RENDER_KEYCHAIN_SERVICE RENDER_LEGACY_KEYCHAIN_SERVICE

render_meta() {
  printf '%s\n' '{"id":"render","label":"Render","noun":"service","defaultOn":true,"keyEnv":["RENDER_API_KEY"],"keychain":"deploy-center-render","auth":"API key","runtimeLogs":true,"onDryRun":true,"caps":{"off":true,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":false}}'
}

render_key() {
  # On a server or in CI there is no keychain: the key may come from the environment (key_of).
  key_of render && return 0
  # A configured key that does not work is said, never silently replaced by the old keychain item.
  [ -z "${RENDER_API_KEY:-}${RENDER_API_KEY_CMD:-}" ] || die "Render: RENDER_API_KEY or RENDER_API_KEY_CMD is set but gave no usable key (see above)"
  security find-generic-password -a "$USER" -s "$RENDER_LEGACY_KEYCHAIN_SERVICE" -w 2>/dev/null \
    || { if declare -F keychain_broken >/dev/null && keychain_broken render; then
           die "Render: the keychain could not be read (locked, or no access from here: launchd, SSH). Unlock it (security unlock-keychain) or set RENDER_API_KEY"
         fi
         die "No Render API key. Create one at dashboard.render.com > Account Settings > API Keys, then: deploys render set-key"; }
}
# render_key_safe: the key, refused when it holds a quote, backslash or control character: it goes
# into a header line of curl's config (-K -), where such a character would end the line or add a
# directive. key_of checks the environment; this also covers the old keychain item and a _CMD.
render_key_safe() {
  local k; k="$(render_key)" || return 1
  case "$k" in *[\"\\]*|*[[:cntrl:]]*) echo "Error: the Render key has a character that cannot be in a key (quote, backslash or line break)." >&2; return 1 ;; esac
  printf '%s\n' "$k"
}

# Whether a key is there. In a subshell: render_key ends with `die` (exit) when there is none,
# and an exit inside an `if` ends the whole script, not only the test.
render_ready() { ( render_key ) >/dev/null 2>&1; }

# How long to wait after a 429 (try 1 or 2): Render's Retry-After in seconds from the header
# file curl wrote (-D), the same rule as http_call: up to 60 s is waited out, more is "stop" (the
# 429 is reported as it is, not cut short and run into the next one). Without one 3 s, then 6 s.
render_wait() {
  local s
  s="$(tr -d '\r' < "$2" 2>/dev/null | awk -F': *' 'tolower($1) == "retry-after" && $2 ~ /^[0-9]+$/ { print substr($2, 1, 9); exit }')"
  [ -n "$s" ] || s=$(( $1 * 3 + RANDOM % 3 ))
  [ "$s" -le 60 ] || s=stop
  echo "$s"
}
par_fn render_wait

# The key goes to curl on stdin so it never shows in the process list.
render_call() {
  local method="$1" path="$2" body="${3:-}" key out code
  key="$(render_key_safe)" || exit 1
  # A hung connection must not hang the app: 10 s to connect, 60 s in all.
  local args=(-sS --compressed -A "deploy-center-cli" --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 -X "$method" -H "Accept: application/json" -K -)
  # The body through a file (0600), not --data on the command line: it can hold an environment
  # variable's value, and `ps` shows every argument to every account on this Mac.
  local try err hdr w bodyf=""; err="$(mktemp)"; hdr="$(mktemp)"
  if [ -n "$body" ]; then bodyf="$(mktemp)"; printf '%s' "$body" > "$bodyf"; args+=(-H "Content-Type: application/json" --data-binary "@$bodyf"); fi
  args+=(-D "$hdr")
  # Ctrl-C or kill: the temp files (a body can hold an environment value) go too, then the signal's exit status.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  # (single quotes: the handler runs inside this function, where the locals are still set)
  trap 'rm -f "$err" "$hdr" "$bodyf"; exit 130' INT
  trap 'rm -f "$err" "$hdr" "$bodyf"; exit 143' TERM
  for try in 1 2 3; do
    : > "$hdr"
    # A curl failure (no network, timeout) is code 000 here, not a silent stop under set -e.
    out="$(printf 'header = "Authorization: Bearer %s"\n' "$key" | curl "${args[@]}" -w '\n%{http_code}' "$RENDER_API$path" 2>"$err")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    # 429 (rate limit), 5xx and network errors: wait and ask again. Only reads are repeated:
    # a POST that timed out may have started a build already.
    case "$code" in
      429) if [ "$try" -lt 3 ]; then w="$(render_wait "$try" "$hdr")"; [ "$w" != stop ] || break; sleep "$w"; continue; fi ;;
      5*|000) [ "$method" = GET ] && [ "$try" -lt 3 ] && { sleep $((try * 2 + RANDOM % 3)); continue; } ;;
    esac
    break
  done
  [ "$code" != 000 ] || out="$(tail -n 1 "$err")"
  # The doctor asks for the headers (rate limit) with RENDER_HEADERS=<file>.
  [ -z "${RENDER_HEADERS:-}" ] || cp "$hdr" "$RENDER_HEADERS" 2>/dev/null || true
  rm -f "$err" "$hdr" ${bodyf:+"$bodyf"}
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  if [[ "$code" != 2* ]]; then
    local hint="" fix="deploys render set-key"
    [ -n "${RENDER_API_KEY:-}" ] && fix="check RENDER_API_KEY in the environment"
    case "$code" in 000) hint=" (no answer: network or timeout)";; 401|403) hint=" (the Render key is wrong or expired: $fix)";; 404) hint=" (not found: renamed or deleted?)";; 429) hint=" (rate limit, asked ${try:-3} time(s): try again in a minute)";; 5*) hint=" (Render had a problem${try:+, asked $try times}: try again later)";; esac
    # One line of at most 200 characters: a proxy's HTML page must not fill the screen.
    local msg; msg="$(printf '%s' "$out" | jq -r '.message // .error // empty' 2>/dev/null | head -n 1)" || msg=""
    [ -n "$msg" ] || msg="$out"
    die "Render $method $path -> HTTP $code$hint: $(printf '%s' "$msg" | tr '\r\n\t' '   ' | cut -c1-200)"
  fi
  printf '%s' "$out"
}

# render_services [<extra query>]: every service, all pages.
render_services() {
  local q="${1:-}" cursor="" page all="[]" prev=""
  while :; do
    # `|| return`: inside $(...) set -e is off, and a failed page used to loop here for ever.
    page="$(render_call GET "/services?limit=100${q:+&$q}${cursor:+&cursor=$(jq -rn --arg c "$cursor" '$c|@uri')}")" || return 1
    echo "$page" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Render: a page of the services is not a list" >&2; return 1; }
    all="$(jq -s '.[0] + .[1]' <(echo "$all") <(echo "$page"))"
    [ "$(echo "$page" | jq 'length')" -lt 100 ] && break
    cursor="$(echo "$page" | jq -r '.[-1].cursor // empty')"
    # No cursor on the last row: asking again with none would start over, and over, for ever.
    [ -n "$cursor" ] || break
    # The same cursor twice: a host that ignores it would hand out the same page for ever, and the
    # list so far is not the whole list. A reason, never a silent hole.
    [ "$cursor" != "$prev" ] || { echo "Render: the service list repeats a page; not all services were read" >&2; return 1; }
    prev="$cursor"
  done
  echo "$all" | jq '[.[].service]'
}

# The services' ids and names for render_id_of, kept DEPLOYS_RENDER_NAME_TTL seconds (default 60,
# 0 = never kept): deploy, logs, url and watch (every 6 s) then do not page through every service
# each time. Lists (render_json) always ask Render. A name not in the kept list is asked for again.
render_names() {
  local f="$CONFIG_DIR/render-names.json" ttl="${DEPLOYS_RENDER_NAME_TTL:-60}" now m list
  now="$(date +%s)"
  if [ "${1:-}" != --fresh ] && [ "$ttl" -gt 0 ] 2>/dev/null && [ -s "$f" ]; then
    m="$(mtime "$f" 2>/dev/null)" || m=0
    if [ $(( now - ${m:-0} )) -lt "$ttl" ] && jq -e 'type == "array"' "$f" >/dev/null 2>&1; then cat "$f"; return 0; fi
  fi
  list="$(render_services | jq -c '[.[] | {id, name}]')" || return 1
  if [ "$ttl" -gt 0 ] 2>/dev/null && [ -d "$CONFIG_DIR" ]; then
    (umask 077; printf '%s\n' "$list" > "$f.$$" && mv "$f.$$" "$f") 2>/dev/null || rm -f "$f.$$"
  fi
  printf '%s\n' "$list"
}

render_auto() { echo '(.autoDeployTrigger // (if .autoDeploy=="yes" then "commit" else "off" end))'; }

render_id_of() {
  local name="$1" id
  # An id goes into URL paths as it is: letters, digits, _ and - only.
  case "$name" in srv-*|crn-*) case "$name" in *[!A-Za-z0-9_-]*) die "Render: \"$name\" is not a service id";; esac; echo "$name"; return;; esac
  id="$(render_names | jq -r --arg n "$name" '.[] | select(.name==$n) | .id')" || exit 1
  # Not in the kept list: it may be new or renamed a moment ago.
  [ -n "$id" ] || id="$(render_names --fresh | jq -r --arg n "$name" '.[] | select(.name==$n) | .id')" || exit 1
  [ -n "$id" ] || die "No Render service named \"$name\". See: deploys render list"
  # Two services may share a name (in different projects): never pick one at random.
  [ "$(echo "$id" | wc -l | tr -d ' ')" = 1 ] || die "Several Render services are named \"$name\" ($(echo "$id" | tr '\n' ' ')). Use the srv- id."
  echo "$id"
}

render_has() {
  local l has='any(.[]; .name == $n)'
  case "$1" in
    srv-*|crn-*) ;;
    *) l="$(render_names)" || return 2
      # Not in the kept list: read it fresh here, so that a failed read is "could not look" (2), not "no such service".
      printf '%s' "$l" | jq -e --arg n "$1" "$has" >/dev/null 2>&1 \
        || { l="$(render_names --fresh)" || return 2; printf '%s' "$l" | jq -e --arg n "$1" "$has" >/dev/null 2>&1 || return 1; } ;;
  esac
  render_id_of "$1"
}

# render-off.json {id: when it was turned off}, render-off-mode.json {id: the trigger it had before};
# rewritten one at a time (the guard and a manual `off` must not lose each other's change).
render_state_edit() {  # render_state_edit <file> <jq args…>
  local f="$CONFIG_DIR/$1" tmp lk="" rc=0; shift
  [ -f "$f" ] || (umask 077; echo '{}' > "$f")
  tmp="$(mktemp "$f.XXXXXX")" || return 1
  if declare -F file_lock >/dev/null && file_lock "$f" 60; then lk=1; fi
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; rc=1; }
  [ -z "$lk" ] || file_unlock "$f"
  return "$rc"
}

render_off_one() {  # <id> <name> [<trigger it has now>]
  local mode="${3:-}"
  [ -n "$mode" ] || mode="$(render_call GET "/services/$1" 2>/dev/null | jq -r "$(render_auto)" 2>/dev/null)" || mode=""
  # Already off (by hand): not ours to turn on again later with --all.
  [ "$mode" != off ] || { echo "Render: $2 does not deploy on push already"; return 0; }
  render_call PATCH "/services/$1" '{"autoDeployTrigger":"off"}' >/dev/null
  # When it was turned off, so a later push-triggered build can be told apart from earlier ones.
  render_state_edit render-off.json --arg id "$1" '.[$id] = (.[$id] // (now|floor))' \
    || echo "Render: $2 is off, but render-off.json could not be written" >&2
  case "$mode" in commit|checksPass) render_state_edit render-off-mode.json --arg id "$1" --arg m "$mode" '.[$id] = $m' || true ;; esac
  echo "Render: $2 no longer deploys on push"
}

# render_off <service>|--all
# Auto-deploy "On Commit" again.
render_on_one() {
  # What it was before (On Commit, or only after the CI checks passed); On Commit when not known.
  # A file that is there but cannot be read is no "On Commit": that would deploy commits whose CI failed. The
  # service stays off and the files stay, so the setting it had is not lost.
  local mode mf="$CONFIG_DIR/render-off-mode.json"; mode=""
  if [ -s "$mf" ]; then
    mode="$(jq -re --arg id "$1" 'if type == "object" then (.[$id] // "") else error("no object") end' "$mf" 2>/dev/null)" \
      || { echo "Render: $mf is damaged, so how $2 deployed before is unknown; it stays off (fix or remove the file)" >&2; return 1; }
  fi
  [ "$mode" = checksPass ] || mode=commit
  render_call PATCH "/services/$1" "{\"autoDeployTrigger\":\"$mode\"}" >/dev/null || return 1
  # On again: forget when and how it was switched off.
  local f
  for f in render-off.json render-off-mode.json; do
    [ ! -f "$CONFIG_DIR/$f" ] || render_state_edit "$f" --arg id "$1" 'del(.[$id])' || true
  done
  echo "Render: $2 deploys on push again"
}
# FEA-110: what `autodeploy-on` would do, without changing anything (reads only). Items are
# "name<TAB>id<TAB>action<TAB>reason" on stdin (action on|skip|already); --json prints
# {provider, dryRun:true, items:[{name, id, action, reason}], on, skipped}, otherwise one line each.
render_on_plan() {  # [--json]
  local items; items="$(jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t")
    | {name:.[0], id:.[1], action:.[2], reason:(if (.[3] // "") == "" then null else .[3] end)})')" || return 1
  if [ "${1:-}" = --json ]; then
    jq -nc --argjson i "$items" '{provider:"render", dryRun:true, items:$i,
      on:($i | map(select(.action == "on")) | length), skipped:($i | map(select(.action != "on")) | length)}'
  else
    echo "$items" | jq -r '.[] | if .action == "on" then "Render: would turn on \(.name) (pushes build again)"
      else "Render: \(.name) \(.action)\(if .reason then ": \(.reason)" else "" end)" end'
    echo "Dry run: nothing changed."
  fi
}

render_on() {
  local dry="" j="" a args=()
  for a in "$@"; do case "$a" in --dry-run) dry=1 ;; --json) j=--json ;; *) args+=("$a") ;; esac; done
  # `deploys <p> autodeploy-on … --json` takes --json off the line and sets its json=1.
  [ "${json:-0}" != 1 ] || j=--json
  if [ -n "$dry" ]; then render_on_dry "${args[0]:-}" $j; return; fi
  set -- "${args[@]+"${args[@]}"}"
  local target="${1:-}" bad=0 todo id name
  [ -n "$target" ] || die "Give a service name or --all"
  if [ "$target" = "--all" ]; then
    # Only what this tool turned off: switching on the others would start new build costs.
    local all mine; all="$(render_services)" || exit 1
    mine="$(cat "$CONFIG_DIR/render-off.json" 2>/dev/null)"; [ -n "$mine" ] || mine='{}'
    todo="$(printf '%s' "$all" | jq -r --argjson m "$mine" '.[] | select(('"$(render_auto)"') == "off" and $m[.id] != null) | "\(.id)\t\(.name)"')"
    printf '%s' "$all" | jq -r --argjson m "$mine" '.[] | select(('"$(render_auto)"') == "off" and $m[.id] == null)
      | "Render: \(.name) stays off (not turned off by this tool; switch it on by its name)"'
    while IFS=$'\t' read -r id name; do
      [ -n "$id" ] || continue; ( render_on_one "$id" "$name" ) || bad=$((bad + 1))
    done <<< "$todo"
    [ "$bad" = 0 ] || die "$bad Render service$([ "$bad" = 1 ] || echo s) could not be switched on (see above); the others are done"
    echo "Done. What this tool had turned off deploys on push again."
  else
    id="$(render_id_of "$target")" || exit 1
    render_on_one "$id" "$target"
  fi
}
render_cli_autodeploy_on() { render_on "$@"; }

render_on_dry() {  # <service>|--all [--json]
  local target="$1" list id
  [ -n "$target" ] || die "Give a service name or --all"
  if [ "$target" = --all ]; then list="$(render_services)" || exit 1
  else id="$(render_id_of "$target")" || exit 1; list="$(render_call GET "/services/$id" | jq -c '[.]')" || exit 1; fi
  local mine modes; mine="$(cat "$CONFIG_DIR/render-off.json" 2>/dev/null)"; [ -n "$mine" ] || mine='{}'
  modes="$(jq -c 'objects' "$CONFIG_DIR/render-off-mode.json" 2>/dev/null)" || modes=""; [ -n "$modes" ] || modes='{}'
  echo "$list" | jq -r --arg all "$target" --argjson m "$mine" --argjson md "$modes" '.[] | ('"$(render_auto)"') as $a
    | if $a == "off" and $all == "--all" and $m[.id] == null then [.name, .id, "skip", "not turned off by this tool"]
      elif $a == "off" then [.name, .id, "on", (if $md[.id] == "checksPass" then "auto-deploy After CI checks pass" else "auto-deploy On Commit" end)]
      elif $all == "--all" then empty else [.name, .id, "already", "auto-deploy is \($a)"] end | @tsv' \
    | render_on_plan "${2:-}"
}

render_off() {
  local target="${1:-}" bad todo id name
  [ -n "$target" ] || die "Give a service name or --all"
  if [ "$target" = "--all" ]; then
    local mode
    bad=0; todo="$(render_services | jq -r '.[] | ('"$(render_auto)"') as $a | select($a != "off") | "\(.id)\t\($a)\t\(.name)"')"
    while IFS=$'\t' read -r id mode name; do
      [ -n "$id" ] || continue; ( render_off_one "$id" "$name" "$mode" ) || bad=$((bad + 1))
    done <<< "$todo"
    [ "$bad" = 0 ] || die "$bad Render service$([ "$bad" = 1 ] || echo s) could not be switched off (see above); the others are done"
    echo "Done. No Render service deploys on push any more."
  else
    id="$(render_id_of "$target")" || exit 1
    render_off_one "$id" "$target"
  fi
}

# Raw Render states to the shared phase (docs/PROVIDERS.md). A deactivated deploy was replaced
# before it went live: it ends like a cancelled one. Unknown or none: null.
RENDER_PHASE='def rphase: if . == null then null
  elif . == "created" or . == "queued" then "queued"
  elif . == "build_in_progress" or . == "update_in_progress" or . == "pre_deploy_in_progress" then "building"
  elif . == "live" or . == "succeeded" then "ready"
  elif . == "build_failed" or . == "update_failed" or . == "pre_deploy_failed" then "failed"
  elif . == "canceled" or . == "deactivated" then "canceled" else null end;'

# The key comes from a 0600 file the caller wrote once, so twenty services do not mean
# twenty keychain reads (or twenty permission prompts).
render_last_of() {
  local id="$1" out="$2" key
  # The id goes into a URL path: only what a Render id is made of.
  case "$id" in ""|*[!A-Za-z0-9_-]*) echo "Render: skipped a service id with odd characters" >&2; return 0 ;; esac
  # Whatever goes wrong, the service is written down as "not known", never left out: a missing
  # record would read as "never deployed" and make the service look changed.
  last_fail() { jq -nc --arg k "$id" --arg e "$1" '{key:$k, value:{fetchError:$e}}' > "$out/$id.json"; }
  key="$(cat "$3" 2>/dev/null)"; [ -n "$key" ] || { last_fail "no Render key"; return 0; }
  # Eight of these run at once: this is where Render's rate limit (429) hits. Wait and ask again.
  # Like render_call: a time limit (a hung service must not hold one of the eight slots, and so
  # the whole list), and 5xx or no answer asked again too.
  local raw code try w body limit=10 hdr="$out/$id.hdr"
  fetch_deploys() {
    case "$1" in ""|*[!0-9]*) set -- 10 ;; esac
    for try in 1 2 3; do
      : > "$hdr"
      raw="$(printf 'header = "Authorization: Bearer %s"\n' "$key" \
        | curl -sS --compressed -A "deploy-center-cli" --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 -K - -D "$hdr" -w '\n%{http_code}' -H "Accept: application/json" "https://api.render.com/v1/services/$id/deploys?limit=$1")" || raw=$'\n000'
      code="${raw##*$'\n'}"
      case "$code" in
        429) if [ "$try" -lt 3 ]; then w="$(render_wait "$try" "$hdr")"; [ "$w" != stop ] || break; sleep "$w"; continue; fi ;;
        5*|000) [ "$try" -lt 3 ] && { sleep $((try * 2 + RANDOM % 3)); continue; } ;;
      esac
      break
    done
  }
  fetch_deploys "$limit"
  if [[ "$code" != 2* ]]; then
    case "$code" in
      000) last_fail "no answer from Render (network or timeout), asked 3 times" ;;
      401|403) last_fail "HTTP $code: the Render key is wrong or expired" ;;
      429) last_fail "HTTP 429: Render's rate limit, asked 3 times" ;;
      5*) last_fail "HTTP $code: Render had a problem, asked 3 times" ;;
      *) last_fail "HTTP $code" ;;
    esac
    return 0
  fi
  body="${raw%$'\n'*}"
  # The ten newest all failed or were cancelled: what is live is further back. Without it the
  # service would look never deployed (and so changed).
  if printf '%s' "$body" | jq -e 'type == "array" and length >= 10 and ([.[].deploy | select(.status == "live")] | length == 0)' >/dev/null 2>&1; then
    fetch_deploys 50
    [[ "$code" != 2* ]] || body="${raw%$'\n'*}"
  fi
  # A deploy that built but failed at start: the reason Render gives (one events call, only then), for the app's row.
  # (render_json adds failReason afterwards: the events call needs functions this child does not have.)
  local fr=""
  printf '%s' "$body" \
    | jq -c --arg id "$id" --arg fr "$fr" 'def t: (. // null) | if . then ((try (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})?$") | (.d + "Z" | fromdateiso8601) - (if (.z // "Z") == "Z" then 0 else (.z | (if startswith("-") then -1 else 1 end) * ((.[1:3] | tonumber) * 3600 + (.[-2:] | tonumber) * 60)) end)) catch null) // null) else null end;
        [.[].deploy] as $d | ($d[0] // {}) as $new | (($d | map(select(.status=="live")) | .[0]) // {}) as $live
        # The status is the newest attempt (a failure shows), the commit is what is live: a failed
        # deploy of the newest commit must not make the project look up to date.
        | {key:$id, value:{lastAt:(($new.finishedAt // $new.createdAt) | t), lastState:$new.status,
                           lastSha:($live.commit.id // null), lastMsg:($live.commit.message // null | if . then split("\n")[0] else null end), liveAt:(($live.finishedAt // $live.createdAt) | t),
                           latestId:($new.id // null), latestSha:($new.commit.id // null), failReason:(if $fr == "" then null else $fr end)}}' \
    > "$out/$id.json" 2>/dev/null || last_fail "unreadable answer"
  [ -s "$out/$id.json" ] || last_fail "empty answer"
}
par_fn render_last_of

# render_fail_reasons <lasts json>: failReason of every service whose newest deploy is update_failed (one events call each).
render_fail_reasons() {
  local out="$1" sid nid fr
  while IFS=$'\t' read -r sid nid; do
    [ -n "$sid" ] || continue
    fr="$(render_failure_line "$sid" "$nid" 2>/dev/null | sed 's/^runtime failure: //' | head -n 1)" || fr=""
    [ -z "$fr" ] || out="$(jq -c --arg i "$sid" --arg f "$fr" '.[$i].failReason = $f' <<<"$out")"
  done < <(printf '%s' "$out" | jq -r 'to_entries[] | select(.value.lastState == "update_failed" and .value.latestId) | [.key, .value.latestId] | @tsv' 2>/dev/null)
  printf '%s' "$out"
}

render_json() {
  local list tmp kf lasts
  list="$(render_services | jq '[.[] | {id, name, type, paused:(.suspended=="suspended"),
    auto:('"$(render_auto)"' != "off"), deployable:(.suspended!="suspended" and .type!="cron_job"),
    url:(.serviceDetails.url // null),
    dashboardUrl:(.dashboardUrl // null),
    domain:((.serviceDetails.url // "") | sub("^https?://";"") | if . == "" then null else . end),
    repo:((.repo // "") | '"$GITHOST_SLUG_JQ"' | if . == "" then null else . end),
    rootDir:(.rootDir // "" | if . == "" then null else . end),
    ref:(.branch // null)}] | sort_by((.name // "") | ascii_downcase)')" || exit 1
  tmp="$(mktemp -d)"; kf="$tmp/key"
  # Also on Ctrl-C or kill: the folder holds the key.
  if declare -F trap_fn >/dev/null 2>&1; then trap_fn exit_rmrf "$tmp"
  else RENDER_TMP="$tmp"; trap 'rm -rf "$RENDER_TMP"' EXIT; fi
  # The key file goes on every way out: a failed key read or xargs must not leave it behind.
  if ! (umask 077; render_key_safe > "$kf"); then rm -rf "$tmp"; exit 1; fi
  echo "$list" | jq -r '.[].id' | xargs_par -r -P "$(parallel_limit 8)" -n 1 bash -c 'render_last_of "$2" "$0" "$1"' "$tmp" "$kf" || true
  rm -f "$kf"
  lasts="$(cat_all "$tmp"/*.json | jq -s 'from_entries' 2>/dev/null)" || lasts=""
  rm -rf "$tmp"
  # Never an empty --argjson (a `:-` default of {} keeps its backslash under macOS bash 3.2).
  # Every service then still shows; without its record each one says so in fetchError.
  local lost=false
  if [ -z "$lasts" ] || ! printf '%s' "$lasts" | jq -e 'type == "object"' >/dev/null 2>&1; then lasts='{}'; lost=true; fi
  lasts="$(render_fail_reasons "$lasts")"
  echo "$list" | jq --argjson l "$lasts" --argjson lost "$lost" "$RENDER_PHASE"'map({lastAt:null, lastState:null, lastSha:null, lastMsg:null, fetchError:null}
    + . + ($l[.id] // (if $lost then {fetchError:"the deploys could not be read"} else {} end)) | . + {phase:(.lastState | rphase)})'
}

# render_deploy_json <service> [--sha <commit>] [--clear-cache]
# render_sha_on_branch <service json> <sha>: a commit of a fork or another branch would go live under the
# service's name. Not checkable (not GitHub, no gh, not reachable): said, and deployed.
render_sha_on_branch() {
  local repo ref st e
  repo="$(printf '%s' "$1" | jq -r '(.repo // "") | (capture("github\\.com[/:](?<r>[^/]+/[^/]+?)(\\.git)?/?$") | .r) // empty')" || repo=""
  ref="$(printf '%s' "$1" | jq -r '.branch // "main"')"
  [ -n "$repo" ] && [ "${DEPLOYS_RENDER_ANY_SHA:-}" != 1 ] || return 0
  type -P gh >/dev/null 2>&1 || { echo "Render: could not check that ${2:0:7} is on $repo $ref (no gh); deploying it" >&2; return 0; }
  e="$(mktemp)"
  if ! st="$(gh api "repos/$repo/compare/$ref...$2" --jq .status 2>"$e")" || [ -z "$st" ]; then
    if grep -qE 'HTTP (404|422)' "$e"; then rm -f "$e"; die "Render: GitHub does not know ${2:0:7} in $repo $ref: a fork's commit or a typo. Deploy without --sha, or set DEPLOYS_RENDER_ANY_SHA=1 if this is meant"; fi
    rm -f "$e"; echo "Render: could not check that ${2:0:7} is on $repo $ref (GitHub not reachable); deploying it" >&2; return 0
  fi
  rm -f "$e"
  case "$st" in
    identical|behind) return 0 ;;
    *) die "Render: ${2:0:7} is not on $repo $ref ($st): a fork or another branch would go live. Deploy without --sha, or set DEPLOYS_RENDER_ANY_SHA=1 if this is meant" ;;
  esac
}
render_deploy_json() {
  local id sha="" cc="" lock body out
  local name="${1:?service}" svc
  id="$(render_id_of "$name")" || exit 1; shift || true
  while [ $# -gt 0 ]; do case "$1" in --sha) sha="${2:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{4,40}$ ]] || die "--sha needs a commit hash (4 to 40 hex characters)"; shift;; --clear-cache|--no-cache) cc=1;; --preview) die "Render cannot deploy a preview";; "") ;; *) die "Unknown option $1. Usage: deploy-json <service> [--sha <commit>] [--no-cache]";; esac; shift; done
  # Production waits for its approvals (two-person rule); the commit checked is the one deployed.
  # Render has no deploy for cron jobs (HTTP 400): they run the latest commit by themselves.
  svc="$(render_call GET "/services/$id")" || exit 1
  echo "$svc" | jq -e 'type == "object"' >/dev/null 2>&1 || die "Render: the answer for $name is not a service (nothing was started): $(printf '%s' "$svc" | head -c 200)"
  [ "$(echo "$svc" | jq -r '.type // ""')" != cron_job ] || die "Render cron jobs cannot be deployed; $name runs the latest commit on its next schedule."
  if team_on; then
    # By its name, as the shared config knows it, also when it was given by its srv- id.
    name="$(echo "$svc" | jq -r --arg n "$name" '.name // $n')"
    sha="$(team_gate render "$name" "$(echo "$svc" | jq -r '(.repo // "") | '"$GITHOST_SLUG_JQ"'')" \
      "$(echo "$svc" | jq -r '.branch // "main"')" "$sha")" || exit 1
  fi
  [ -z "$sha" ] || render_sha_on_branch "$svc" "$sha" || exit 1
  lock="$(start_lock "render-$id")" || exit 1
  body="$(jq -nc --arg sha "$sha" --arg cc "$cc" '(if $sha != "" then {commitId:$sha} else {} end) + (if $cc != "" then {clearCache:"clear"} else {} end)')"
  out="$(start_post render_call POST "/services/$id/deploys" "$body")" || { start_unlock "$lock"; exit 1; }
  # A 2xx without a deploy id (an empty body, a proxy's page) is not a started deploy: said, not printed as nothing.
  echo "$out" | jq -e '.id' >/dev/null 2>&1 || { rm -f "$lock"; die "Render answered without a deploy id: the deploy of $name may not have started. Check: deploys render latest $name"; }
  echo "$out" | jq --arg s "$id" "$RENDER_PHASE"'{id, serviceId:$s, url:null, state:.status, phase:(.status | rphase)}'
}

# deployId<TAB>phase<TAB>raw state. The service id is resolved by the caller (lookup).
render_status() {
  # Into a variable: an empty answer or a proxy's page must fail here, not print nothing and exit 0
  # (`watch` reads the first line only).
  local j
  case "${1:-}" in ''|*[!A-Za-z0-9_-]*) die "Render: \"${1:-}\" is not a service id" ;; esac
  case "${2:-}" in ''|*[!A-Za-z0-9_-]*) die "Render: \"${2:-}\" is not a deploy id" ;; esac
  j="$(render_call GET "/services/$1/deploys/$2")" || return 1
  echo "$j" | jq -e 'type == "object" and .id' >/dev/null 2>&1 || { echo "Render: no deploy in the answer for ${2}" >&2; return 1; }
  echo "$j" | jq -r "$RENDER_PHASE"'"\(.id)\t\(.status | rphase // "")\t\(.status // "?")"'
}

# The newest deploy. Render has no previews: --preview changes nothing (the newest is the only kind).
render_latest() {
  case "${1:-}" in ''|*[!A-Za-z0-9_-]*) echo "Render: \"${1:-}\" is not a service id" >&2; return 1 ;; esac
  local j; j="$(render_call GET "/services/${1:?service id}/deploys?limit=1")" || return 1
  echo "$j" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Render: the answer is not a deploy list" >&2; return 1; }
  echo "$j" | jq -r "$RENDER_PHASE"'.[0].deploy // null | if . == null then "none\t\tnone" else "\(.id)\t\(.status | rphase // "")\t\(.status // "?")" end'
}

render_cancel() {
  case "${1:-}" in ''|*[!A-Za-z0-9_-]*) die "Render: \"${1:-}\" is not a service id" ;; esac
  case "${2:-}" in ''|*[!A-Za-z0-9_-]*) die "Render: \"${2:-}\" is not a deploy id" ;; esac
  render_call POST "/services/${1:?service id}/deploys/${2:?deploy id}/cancel" '{}' | jq "$RENDER_PHASE"'{id, state:.status, phase:(.status | rphase)}'
}

# Back to the deploy that was live before the current one.
# render_rollback_target <service>: the deploy a rollback would go back to, as JSON {id, sha, createdAt (epoch s),
# wasLive, liveId}; reads only. render_rollback uses it, so `deploys rollback <p> --dry-run` names the same one.
render_rollback_target() {
  local id t
  id="$(render_id_of "${1:?service}")" || exit 1
  local list; list="$(render_call GET "/services/$id/deploys?limit=100")" || exit 1
  # No live deploy among the newest 100: the newest deactivated one may be what an earlier rollback left; refuse.
  printf '%s' "$list" | jq -e 'any(.[]?; .deploy.status == "live")' >/dev/null 2>&1 \
    || die "Render: the live deploy of ${1} is not among the newest 100; nothing was rolled back (name the deploy to go back to)"
  t="$(printf '%s' "$list" | jq -c "${JQ_T-}"'[.[].deploy | select(.status=="live")][0] as $live | ($live.commit.id // "") as $cur
      # behind the oldest deploy of the live commit: after a rollback the newer, broken one is not a way back
      | [.[].deploy] as $all
      | ([$all | to_entries[] | select(if $cur == "" then .value.id == $live.id else (.value.commit.id // "") == $cur end) | .key] | last // 0) as $o
      # A service built from an image has no commit: any earlier deactivated deploy is a way back.
      | [$all[$o:][] | select(.status=="deactivated" and ($cur == "" or (.commit.id // "") != $cur))][0] as $t
      | if $t == null then empty else {id:$t.id, sha:($t.commit.id // null), createdAt:(($t.finishedAt // $t.createdAt) | t),
          wasLive:true, liveId:($live.id // null)} end')"
  [ -n "$t" ] || die "No earlier live deploy to roll back to"
  echo "$t"
}

render_rollback() {
  local id prev
  id="$(render_id_of "${1:?service}")" || exit 1
  if [ -n "${2:-}" ]; then
    case "$2" in *[!A-Za-z0-9_-]*) die "Not a deploy id: $2" ;; esac
    prev="$2"
  else prev="$(render_rollback_target "$1" | jq -r .id)" || exit 1; fi
  [ -n "$prev" ] || die "No earlier live deploy to roll back to"
  # Held until it goes stale: a second click must not roll back one step further.
  local lock="" out
  if declare -F start_lock >/dev/null; then lock="$(start_lock "render-$id")" || exit 1; fi
  out="$(start_post render_call POST "/services/$id/rollback" "{\"deployId\":\"$prev\"}")" || { start_unlock "$lock"; exit 1; }
  printf '%s' "$out" | jq --arg s "$id" "$RENDER_PHASE"'{id, serviceId:$s, state:.status, phase:(.status | rphase)}'
}

# render_logs <service> <lines> [deployId]
# The workspace (owner) of a service never changes: read once, then kept in render-owners.json.
render_owner_of() {
  local id="$1" f="$CONFIG_DIR/render-owners.json" o t
  o="$(jq -r --arg i "$id" '.[$i] // empty' "$f" 2>/dev/null)"
  if [ -z "$o" ]; then
    o="$(render_call GET "/services/$id" | jq -r '.ownerId // empty')" || return 1
    [ -n "$o" ] || return 1
    t="$(mktemp "$CONFIG_DIR/.owners.XXXXXX")" \
      && { jq --arg i "$id" --arg o "$o" '. + {($i): $o}' "$f" 2>/dev/null || jq -n --arg i "$id" --arg o "$o" '{($i): $o}'; } > "$t" \
      && mv "$t" "$f" || rm -f "$t"
  fi
  printf '%s\n' "$o"
}

# render_logs <service> <lines> [deployId | --runtime]: a build log, or with --runtime (FEA-022,
# FEA-093) the running service's own log (type=app, the last hour) instead.
render_logs() {
  local id n="$2" did="${3:-}" owner win="" page all='[]' got=0 lim more next type=build
  # The count goes into the paging and into jq: a number, 1 or more.
  case "$n" in ''|*[!0-9]*|0) die "lines must be a number, 1 or more";; esac
  [ "$did" != --runtime ] || { type=app; did=""; }
  id="$(render_id_of "$1")" || exit 1; owner="$(render_owner_of "$id")" || die "Render: could not read the owner of $1 (needed for its logs)"
  # Render's logs have no deploy filter: the deploy's own time window stands in for it.
  case "$did" in ''|dep-[a-z0-9]*) ;; *) die "Render: \"$did\" is not a deploy id (dep-...)";; esac
  case "$did" in *[!a-z0-9-]*) die "Render: \"$did\" is not a deploy id (dep-...)";; esac
  # Without a time window Render's log API answers for the last hour only, so an older build's log came back
  # empty: the newest deploy's window is used. https://api-docs.render.com/reference/list-logs
  if [ -z "$did" ] && [ "$type" = build ]; then
    did="$(render_call GET "/services/$id/deploys?limit=1" | jq -r '.[0].deploy.id // empty')" || return 1
    case "$did" in *[!a-z0-9-]*) did="" ;; esac
  fi
  if [ -n "$did" ]; then
    local dep state
    dep="$(render_call GET "/services/$id/deploys/$did")" || return 1
    win="$(jq -r '"&startTime=\(.createdAt | @uri)" + (if .finishedAt then "&endTime=\(.finishedAt | @uri)" else "" end)' <<< "$dep")"
    state="$(jq -r '.status // ""' <<< "$dep")"
    case "$state" in pre_deploy_failed|update_failed) render_deploy_logs "$id" "$owner" "$n" "$did" "$state" "$dep"; return ;; esac
  fi
  # The logs API answers at most 100 lines a question: more come page by page, newest first,
  # through the next window it names (hasMore, nextStartTime, nextEndTime). Without those, it stops.
  while [ "$got" -lt "$n" ]; do
    lim=$((n - got)); [ "$lim" -le 100 ] || lim=100
    page="$(render_call GET "/logs?ownerId=$owner&resource=$id&type=$type&limit=$lim&direction=backward$win")" || { [ "$got" -gt 0 ] && break; return 1; }
    all="$(jq -cs '.[0] + (.[1].logs // [])' <(printf '%s' "$all") <(printf '%s' "$page"))" || return 1
    got="$(jq 'length' <<< "$all")"
    more="$(jq -r '.hasMore // false' <<< "$page")"
    next="$(jq -r 'if .nextStartTime and .nextEndTime then "&startTime=\(.nextStartTime | @uri)&endTime=\(.nextEndTime | @uri)" else empty end' <<< "$page")"
    [ "$more" = true ] && [ -n "$next" ] && [ "$(jq '.logs // [] | length' <<< "$page")" -gt 0 ] || break
    win="$next"
  done
  [ "${more:-}" != true ] || [ "$got" -ge "$n" ] || echo "Render: the log was cut after $got lines; there are more" >&2
  jq -r --argjson n "$n" '.[:$n] | reverse | .[] | (if env.DEPLOYS_LOG_STAMP == "1" and .timestamp then .timestamp + " " else "" end) + .message' <<< "$all" | sed $'s/\x1b\\[[0-9;]*m//g'
}

# render_failure_line <service id> <deploy id>: "runtime failure: <oom|crash|health-check|evicted|timeout> (<detail>)" from the
# deploy_ended event of that deploy (reason.failure: nonZeroExit, evicted, timedOut, ...); nothing when it names none.
render_failure_line() {
  (render_call GET "/services/$1/events?limit=100") 2>/dev/null | jq -r --arg d "$2" '
    [.[]? | .event // . | select(.type == "deploy_ended" and .details.deployId == $d)][0].details.reason.failure // empty
    | (if type == "object" then . else {} end) as $f
    | (if $f.nonZeroExit != null then ($f.nonZeroExit | tonumber? // 1) as $c | (if $c == 134 or $c == 137 then "oom (exit \($c))" else "crash (exit \($c))" end)
       elif $f.evicted != null then "evicted (out of memory or disk)"
       elif $f.oomKilled != null then "oom (killed)"
       elif $f.timedOut != null then "health-check (timed out)"
       elif ($f | length) > 0 then "crash (\($f | keys[0]))" else empty end)
    | "runtime failure: " + .' 2>/dev/null || true
}

# A failure after the build (pre_deploy_failed, update_failed): its output is in the app log, not the
# build log. Lines of running instances carry an "instance" label (request logs, with people's data):
# they are dropped, except for update_failed, where the new instance's output (a crash is often not level error) is the cause.
render_deploy_logs() {  # <service id> <owner> <lines> <deploy id> <status> <deploy json>
  local id="$1" owner="$2" n="$3" did="$4" state="$5" dep="$6" start="" end="" win page all='[]' pages=0 more next out=""
  if [ "$state" = pre_deploy_failed ]; then
    # The window of the command itself, from the service's events; else the whole deploy.
    start="$( (render_call GET "/services/$id/events?limit=100") 2>/dev/null \
      | jq -r --arg d "$did" '[.[].event | select(.type == "pre_deploy_started" and .details.deployId == $d) | .timestamp][0] // empty' 2>/dev/null)" || start=""
  fi
  [ -n "$start" ] || start="$(jq -r '.createdAt // empty' <<< "$dep")"
  end="$(jq -r '.finishedAt // empty' <<< "$dep")"
  win="&startTime=$(jq -rn --arg t "$start" '$t | @uri')${end:+&endTime=$(jq -rn --arg t "$end" '$t | @uri')}"
  # Capped by pages, not by lines kept: the running instance's lines fill most of each page.
  while [ "$pages" -lt 20 ] && [ "$(jq 'length' <<< "$all")" -lt "$n" ]; do
    pages=$((pages + 1))
    page="$( (render_call GET "/logs?ownerId=$owner&resource=$id&type=app&limit=100&direction=backward$win") 2>/dev/null)" || break
    all="$(jq -cs --arg s "$state" '.[0] + [.[1].logs // [] | .[] | (.labels // [] | map({(.name): .value}) | add // {}) as $l
             | select($l.instance == null or $s == "update_failed")]' <(printf '%s' "$all") <(printf '%s' "$page"))" || break
    more="$(jq -r '.hasMore // false' <<< "$page")"
    next="$(jq -r 'if .nextStartTime and .nextEndTime then "&startTime=\(.nextStartTime | @uri)&endTime=\(.nextEndTime | @uri)" else empty end' <<< "$page")"
    [ "$more" = true ] && [ -n "$next" ] || break
    win="$next"
  done
  out="$(jq -r --argjson n "$n" '.[:$n] | reverse | .[].message' <<< "$all" | sed $'s/\x1b\\[[0-9;]*m//g')"
  # The reason Render gives for the end of a failed deploy comes first, as a line error-kind knows.
  [ "$state" != update_failed ] || render_failure_line "$id" "$did"
  if [ -n "$out" ]; then printf '%s\n' "$out"; return 0; fi
  local what="Pre-Deploy-Befehl" cmd
  [ "$state" != update_failed ] || what="Deploy (update_failed)"
  cmd="$( (render_call GET "/services/$id") 2>/dev/null | jq -r '.serviceDetails.preDeployCommand // .serviceDetails.envSpecificDetails.preDeployCommand // empty' 2>/dev/null)" || cmd=""
  if [ "$state" = pre_deploy_failed ]; then printf '%s fehlgeschlagen (Exit 1), Log nicht abrufbar\n' "$what"
  else printf '%s fehlgeschlagen, Log nicht abrufbar\n' "$what"; fi
  [ -z "$cmd" ] || printf 'preDeployCommand: %s\n' "$cmd"
}

# render_env_names <service id>: [{key, targets}] of the service's environment variables. The answer carries the values
# ([{envVar:{key,value}, cursor}]): only the key is taken, in the same pipe, so no value is kept (lib/envdiff.sh).
# A Render service has one environment: every name counts as production (render_env_single keeps env-diff from
# comparing it with a preview that does not exist). At most 5 pages of 100.
render_env_single() { :; }
render_env_names() {
  local id="${1:?service id}" cursor="" page names="[]" n=0 last
  case "$id" in *[!A-Za-z0-9_-]*) die "Render: \"$id\" is not a service id" ;; esac
  while :; do
    # A cut list would be reported as missing variables: fail instead.
    [ "$n" -lt 20 ] || { echo "Render: $id has more than 2000 variables; not read in full" >&2; return 1; }
    page="$(render_call GET "/services/$id/env-vars?limit=100${cursor:+&cursor=$(jq -rn --arg c "$cursor" '$c|@uri')}" \
      | jq -c 'if type == "array" then {k:[.[] | .envVar.key // .key | select(type == "string")], c:(last.cursor // "")} else error("not a list") end')" || return 1
    names="$(jq -c --argjson p "$page" '. + ($p.k | map({key:., targets:["production"]}))' <<<"$names")"
    last="$(jq -r '.k | length' <<<"$page")"; cursor="$(jq -r '.c' <<<"$page")"; n=$((n + 1))
    [ "$last" -ge 100 ] && [ -n "$cursor" ] || break
  done
  printf '%s\n' "$names"
}

render_url() {
  local svc id; id="$(render_id_of "$1")" || exit 1; svc="$(render_call GET "/services/$id")"
  if [ "${2:-}" = "--dashboard" ]; then echo "$svc" | jq -r '.dashboardUrl // empty'
  else echo "$svc" | jq -r '.serviceDetails.url // .dashboardUrl // empty'; fi
}

render_set_key() {
  local key
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  # A key copied with a CR (Windows) or spaces around it: trimmed; spaces, quotes or a backslash inside are refused.
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the key in: pbpaste | deploys render set-key"
  key_shape_ok "$key" || die "That does not look like a Render API key"
  # Tried first, saved only when Render takes it: a typo must not replace a working key.
  ( RENDER_API_KEY="$key" render_call GET "/services?limit=1" >/dev/null ) || die "Render did not accept that key; nothing was saved"
  # Sent to `security -i` on stdin, so the key is never an argument anyone can see.
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "$USER" "$RENDER_KEYCHAIN_SERVICE" "$key" | security -i >/dev/null \
    || die "The key works, but could not be saved in the keychain"
  echo "Render key saved and working."
}

# Whether a key is there and where from, without reading it into a variable. printf, not jq.
render_key_source() {
  if [ -n "${RENDER_API_KEY:-}" ]; then echo environment
  elif [ -n "${RENDER_API_KEY_CMD:-}" ]; then echo command
  elif security find-generic-password -a "$USER" -s "$RENDER_KEYCHAIN_SERVICE" -w >/dev/null 2>&1 \
    || security find-generic-password -a "$USER" -s "$RENDER_LEGACY_KEYCHAIN_SERVICE" -w >/dev/null 2>&1; then echo keychain
  else echo none; fi
}

# {"remaining":N,"limit":N|null,"resetAt":<Unix s>|null} from the Ratelimit-* headers of a header file curl wrote (-D);
# null when there are none. A reset below 10^9 is seconds from now, else a Unix time.
render_ratelimit() {
  tr -d '\r' < "$1" 2>/dev/null | awk -F': *' -v now="$(date +%s)" '
    { n = tolower($1) } n == "ratelimit-remaining" && $2 ~ /^[0-9]+$/ { r = $2 }
    n == "ratelimit-limit" && $2 ~ /^[0-9]+/ { l = $2 + 0 }
    n == "ratelimit-reset" && $2 ~ /^[0-9]+$/ { t = $2 + 0; if (t < 1000000000) t += now }
    END { if (r == "") print "null"; else printf "{\"remaining\":%s,\"limit\":%s,\"resetAt\":%s}\n", r, (l == "" ? "null" : l), (t == "" ? "null" : t) }'
}

render_doctor() {
  local src k=false ok=null; src="$(render_key_source)"; [ "$src" = none ] || k=true
  # Asked once, as the other providers do: a key that is there is not yet a key that works.
  local e="" why="" h rl=""
  if [ "$k" = true ]; then
    h="$(mktemp)"
    if e="$( (RENDER_HEADERS="$h" render_call GET "/owners?limit=1") 2>&1 >/dev/null )"; then ok=true
    else ok=false; why=",\"renderKeyError\":\"$(printf '%s' "$e" | tail -n 1 | tr -d '"\\\001-\037' | cut -c1-200)\""; fi
    rl="$(render_ratelimit "$h")"; rm -f "$h"
    case "$rl" in '{'*) why="$why,\"renderRateLimit\":$rl" ;; esac
  fi
  printf '{"renderKey":%s,"renderKeySource":"%s","renderKeyOk":%s%s}\n' "$k" "$src" "$ok" "$why"
}

render_where() {
  local src; src="$(render_key_source)"; case "$src" in environment) src="environment (RENDER_API_KEY)" ;; command) src="command (RENDER_API_KEY_CMD)" ;; esac
  printf '%-13s%s\n' "render key" "$src"
}

render_history() {
  local n="${2:-20}"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  local id; id="$(render_id_of "$1")" || exit 1
  render_call GET "/services/$id/deploys?limit=$n" | jq -r "$JQ_T"' def when: t | if . then strftime("%Y-%m-%d %H:%M") else null end; def took($a; $b): ($a | t) as $x | ($b | t) as $y | if $x and $y then "\($y - $x)s" else "" end;
    .[].deploy | [(.createdAt | when), .status, ((.commit.id // "")[0:7]), (.trigger // ""),
       (if .finishedAt then took(.createdAt; .finishedAt) else "" end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

render_usage() {  # <argc> <verb>
  case "$2" in cancel|status) usage_if_short "$1" 4 "render $2 <service id> <deploy id>" ;; esac
}

# ---------- Commands people type (deploys render <verb>), kept as they always were ----------

render_cli_list() {
  render_services | jq -r '.[] | [.name, .type, '"$(render_auto)"', (if .suspended=="suspended" then "suspended" else "active" end)] | @tsv' \
    | (printf 'NAME\tTYPE\tAUTO-DEPLOY\tSTATE\n'; cat) | table
}

# Through deploy-json, so the same one-minute start lock as the app and deploy-changed applies.
render_cli_deploy() { render_deploy_json "$@" | jq -r '"Render: deploy started (\(.id), \(.state))"'; }

# render status <service name or srv- id> <deploy id>
render_cli_status() {
  local id
  case "${2:-}" in ''|*[!A-Za-z0-9_-]*) die "Usage: deploys render status <service> <deploy id>" ;; esac
  id="$(render_id_of "${1:?Usage: deploys render status <service> <deploy id>}")" || exit 1
  render_call GET "/services/$id/deploys/${2:?Usage: deploys render status <service> <deploy id>}" | jq "$RENDER_PHASE"'{id, state:.status, phase:(.status | rphase)}'
}

render_cli_forget_key() {
  # Both names the key was ever stored under. A key in RENDER_API_KEY is not touched.
  local gone=0 svc
  for svc in "$RENDER_KEYCHAIN_SERVICE" "$RENDER_LEGACY_KEYCHAIN_SERVICE"; do
    security delete-generic-password -a "$USER" -s "$svc" >/dev/null 2>&1 && gone=$((gone + 1))
  done
  if [ "$gone" -gt 0 ]; then echo "Render key removed from the keychain."; else echo "No Render key was in the keychain."; fi
  [ -z "${RENDER_API_KEY:-}" ] || echo "RENDER_API_KEY is still set in the environment."
}

# ---------- Restart, suspend, resume, a cron run (IDEEN-3 #33–#35): each one only with --yes ----------
# deploys render restart <service> [--yes]   the running service again, without a build
# deploys render suspend <service> [--yes]   the service off the air (Render stops billing it) until resume
# deploys render resume <service> [--yes]    a suspended service back on (Render bills it again)
# deploys render run-cron <cron job> [--yes] one run of a cron job now, outside its schedule
# Without --yes each says what it would do and does nothing.
render_svc_action() {  # <what> <path suffix> <name> [--yes]
  local what="$1" suffix="$2" name="${3:-}" yes=0 id
  [ "${4:-}" != --yes ] || yes=1
  [ -n "$name" ] && [ "${name:0:1}" != - ] || die "Usage: deploys render $what <service> [--yes]"
  [ "$#" -le 4 ] || die "Usage: deploys render $what <service> [--yes]"
  [ "$#" -lt 4 ] || [ "$yes" = 1 ] || die "Usage: deploys render $what <service> [--yes]"
  id="$(render_id_of "$name")" || exit 1
  suffix="${suffix//@ID@/$id}"   # the path comes from the one id that was resolved
  case "$what" in run-cron) [[ "$id" == crn-* ]] || [ "$(render_services | jq -r --arg i "$id" '.[] | select(.id == $i) | .type')" = cron_job ] || die "$name is not a cron job (deploys render list)" ;; esac
  if [ "$yes" != 1 ]; then
    case "$what" in
      restart) echo "Would restart $name ($id) without a build. Do it: deploys render restart $name --yes" ;;
      suspend) echo "Would suspend $name ($id): it stops serving until you resume it, and Render stops billing it. Do it: deploys render suspend $name --yes" ;;
      resume) echo "Would resume $name ($id); Render bills it again from then. Do it: deploys render resume $name --yes" ;;
      run-cron) echo "Would run the cron job $name ($id) once now. Do it: deploys render run-cron $name --yes" ;;
    esac
    return 0
  fi
  ! declare -F require_write >/dev/null || require_write "render $what"   # observer mode refuses it
  render_call POST "$suffix" '{}' >/dev/null
  case "$what" in
    restart) echo "Render: $name restarts (no build)." ;;
    suspend) echo "Render: $name is being suspended. Back on: deploys render resume $name --yes" ;;
    resume) echo "Render: $name resumes." ;;
    run-cron) echo "Render: the cron job $name runs once now." ;;
  esac
}
render_cli_restart() { render_svc_action restart "/services/@ID@/restart" "$@"; }
render_cli_resume() { render_svc_action resume "/services/@ID@/resume" "$@"; }
render_cli_suspend() { render_svc_action suspend "/services/@ID@/suspend" "$@"; }
render_cli_run_cron() { render_svc_action run-cron "/cron-jobs/@ID@/runs" "$@"; }

# ---------- Blueprints and environment groups ----------
# deploys render blueprints [--json]                  every Blueprint and whether it syncs by itself
# deploys render blueprint-sync <blueprint> off       stop one Blueprint from syncing by itself
# deploys render blueprint-sync <blueprint> on --yes  back on (a sync can change services and deploy them)
# deploys render env-groups [--json]                  environment groups and the services they are linked to
# A Blueprint with auto sync applies every push of render.yaml, which can change and deploy services even
# where their own auto-deploy is off. No environment value is read.

# GET /blueprints, every page: [{id, name, autoSync, repo, branch, status, lastSync}].
render_blueprints() {
  local cursor="" page all="[]" prev=""
  while :; do
    page="$(render_call GET "/blueprints?limit=100${cursor:+&cursor=$(jq -rn --arg c "$cursor" '$c|@uri')}")" || return 1
    echo "$page" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Render: a page of the Blueprints is not a list" >&2; return 1; }
    all="$(jq -s '.[0] + [.[1][] | .blueprint // .]' <(echo "$all") <(echo "$page"))"
    [ "$(echo "$page" | jq 'length')" -ge 100 ] || break
    cursor="$(echo "$page" | jq -r '.[-1].cursor // empty')"
    [ -n "$cursor" ] && [ "$cursor" != "$prev" ] || break
    prev="$cursor"
  done
  echo "$all" | jq -c 'map({id, name, autoSync, repo, branch, status, lastSync})'
}

render_cli_blueprints() {
  local json=0 l
  case "${1:-}" in "") ;; --json) json=1 ;; *) die "Usage: deploys render blueprints [--json]" ;; esac
  l="$(render_blueprints)" || exit 1
  [ "$json" = 0 ] || { printf '%s\n' "$l"; return 0; }
  [ "$l" != "[]" ] || { echo "Render: no Blueprints"; return 0; }
  printf '%s' "$l" | jq -r '.[] | [.name, .id, (if .autoSync then "on" else "off" end), (.branch // "-"), (.status // "-")] | @tsv' \
    | (printf 'NAME\tID\tAUTO-SYNC\tBRANCH\tSTATE\n'; cat) | table
  [ "$(printf '%s' "$l" | jq 'map(select(.autoSync)) | length')" = 0 ] \
    || echo "Turn one off: deploys render blueprint-sync <name or id> off"
}

render_cli_blueprint_sync() {
  local want="${2:-}" usage="Usage: deploys render blueprint-sync <blueprint> off | on --yes" l hit id name
  local ref="${1:-}"
  [ -n "$ref" ] && [ "${ref:0:1}" != - ] || die "$usage"
  case "$want:${3:-}:$#" in off::2|on:--yes:3|on::2) ;; *) die "$usage" ;; esac
  l="$(render_blueprints)" || exit 1
  hit="$(printf '%s' "$l" | jq -c --arg r "$ref" '[.[] | select(.id == $r or .name == $r)]')"
  case "$(printf '%s' "$hit" | jq 'length')" in
    0) die "Render: no Blueprint \"$ref\" (deploys render blueprints)" ;;
    1) ;;
    *) die "Render: several Blueprints are named \"$ref\"; use the id (deploys render blueprints)" ;;
  esac
  id="$(printf '%s' "$hit" | jq -r '.[0].id')"; name="$(printf '%s' "$hit" | jq -r '.[0].name')"
  case "$id" in ''|*[!A-Za-z0-9_-]*) die "Render: odd Blueprint id" ;; esac
  local body='{"autoSync":false}'
  if [ "$want" = on ]; then
    body='{"autoSync":true}'
    [ "${3:-}" = --yes ] || { echo "Would turn auto sync of $name ($id) on: a push of its render.yaml then changes services by itself. Do it: deploys render blueprint-sync $id on --yes"; return 0; }
  fi
  ! declare -F require_write >/dev/null || require_write "render blueprint-sync"
  render_call PATCH "/blueprints/$id" "$body" >/dev/null
  if [ "$want" = on ]; then echo "Render: the Blueprint $name syncs by itself again"; else echo "Render: the Blueprint $name no longer syncs by itself"; fi
}

render_cli_env_groups() {
  local json=0 l
  case "${1:-}" in "") ;; --json) json=1 ;; *) die "Usage: deploys render env-groups [--json]" ;; esac
  l="$(render_call GET "/env-groups?limit=100")" || exit 1
  # Only names and links are taken: an answer that held values would lose them here.
  l="$(printf '%s' "$l" | jq -c 'if type == "array" then map((.envGroup // .) | {id, name, updatedAt, services:[.serviceLinks[]? | {id, name, type}]}) else error("no list") end')" \
    || die "Render: the answer for the environment groups is not a list"
  [ "$json" = 0 ] || { printf '%s\n' "$l"; return 0; }
  [ "$l" != "[]" ] || { echo "Render: no environment groups"; return 0; }
  printf '%s' "$l" | jq -r '.[] | [.name, .id, ([.services[].name] | join(", ") | if . == "" then "-" else . end)] | @tsv' \
    | (printf 'NAME\tID\tLINKED SERVICES\n'; cat) | table
  [ "$(printf '%s' "$l" | jq 'length')" -lt 100 ] || echo "Only the first 100 groups are shown." >&2
}

# render_cli_previews <service>: the preview instances Render made of it (pull request previews and preview
# environments), newest first, as docs/PROVIDERS.md says: [{id, pr, branch, url, phase, at, title}]. A preview is a
# service of its own that names its base in serviceDetails.parentServer (includePreviews, render-oss/cli). The pull
# request number is read from the name Render gives it ("web PR #12", "web-pr-12"); null when the name has none.
# Only reads: one call per preview for its newest deploy, at most 50.
render_cli_previews() {
  local id all list s sid dep rows=""
  [ -n "${1:-}" ] || die "Usage: deploys render previews <service>"
  id="$(render_id_of "$1")" || exit 1
  all="$(render_services includePreviews=true)" || die "Render: could not read the services"
  list="$(printf '%s' "$all" | jq -c --arg b "$id" '[.[] | select(.serviceDetails.parentServer.id == $b and (.id | type == "string" and test("^[A-Za-z0-9_-]+$")))
    | {id, pr:((.name // "") | (capture("(?i)(-pr-| pr #)(?<n>[0-9]+)$").n | tonumber) // null), branch:(.branch // null),
       url:(.serviceDetails.url // null), title:(.name // null), at:(.updatedAt // .createdAt // null)}]')"
  [ "$(printf '%s' "$list" | jq 'length')" -le 50 ] || echo "Render: only the first 50 previews of $1 are read" >&2
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    sid="$(printf '%s' "$s" | jq -r '.id')"
    dep="$(render_call GET "/services/$sid/deploys?limit=1" 2>/dev/null)" || dep='[]'
    printf '%s' "$dep" | jq -e 'type == "array"' >/dev/null 2>&1 || dep='[]'
    rows="$rows$(printf '%s' "$s" | jq -c --argjson d "$dep" "$RENDER_PHASE"'($d[0].deploy // {}) as $n
      | . + {phase:($n.status | rphase), at:(($n.finishedAt // $n.createdAt // .at)
          | if type == "string" then (try (sub("[.][0-9]+";"") | fromdateiso8601) catch null) else null end)}')"$'\n'
  done < <(printf '%s' "$list" | jq -c '.[:50][]')
  printf '%s' "$rows" | jq -cs 'sort_by(-(.at // 0))'
}
