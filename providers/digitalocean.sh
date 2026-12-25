#!/bin/bash
# providers/digitalocean.sh — DigitalOcean App Platform for `deploys`
# (opt-in: deploys providers enable digitalocean).
#
# An App Platform app has components (services, static sites, workers, jobs, functions). Each one
# built from a repo has its own `deploy_on_push` flag in the app spec (github / gitlab / bitbucket
# source; for DOCR images it is image.deploy_on_push.enabled). The API cannot change one flag: the
# whole spec goes back with PUT /v2/apps/{id}. So `off` reads the spec, sets every flag to false,
# changes nothing else, and keeps the old spec in do-specs/ so `on` can put the flags back.
#
# Contract (see the A1 provider PR): digitalocean_meta, _ready, _json, _has, _off, _deploy_json,
# _status, _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Extra: digitalocean_on.
# Phases: queued | building | ready | failed | canceled.
#
# Access: a personal access token (cloud.digitalocean.com > API > Tokens) with read and write
# scope for apps, from DIGITALOCEAN_TOKEN or the keychain service deploy-center-digitalocean.
# Never printed, never an argument: curl gets it on stdin.
#
# Files (in the deploys config folder, mode 0600, the spec can hold plain env values):
#   do-specs/<app-id>.json   the spec as it was before the last `off` that changed something

# Run on its own, without deploys: lib/http.sh's helper for how many reads run at once (deploys has the full one).
declare -F parallel_limit >/dev/null || parallel_limit() { printf '%s' "${DEPLOYS_PARALLEL:-$1}"; }
declare -F curl_url_cfg >/dev/null || curl_url_cfg() {  # (lib/http.sh has the same: a URL for `curl -K -`, so a signed link stays out of the process list)
  case "$1" in *[[:cntrl:]]*) return 1 ;; esac
  printf 'url = "%s"\n' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"
}
DIGITALOCEAN_API="${DIGITALOCEAN_API:-https://api.digitalocean.com}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$DIGITALOCEAN_API" in https://*) ;; *) echo "DigitalOcean: DIGITALOCEAN_API must be an https:// address; it is not used" >&2; DIGITALOCEAN_API="https://refused.invalid" ;; esac
DIGITALOCEAN_KEYCHAIN="deploy-center-digitalocean"
DIGITALOCEAN_DASHBOARD="https://cloud.digitalocean.com/apps"

# ---------- small helpers ----------

# What `deploys` defines (PRV-131). These stand in only when this file is sourced on its own
# (the provider tests do that); under `deploys` its own die, mtime and start_lock are used.
_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# GNU first: on Linux `stat -f` means the file system and "succeeds" with the wrong answer.
digitalocean_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }
digitalocean_specs_dir() {
  local d; d="$(digitalocean_config_dir)/do-specs"
  mkdir -p "$d" && chmod 700 "$d" 2>/dev/null
  echo "$d"
}

# The token: environment first, then the keychain. Uses the shared key_of when A1 provides it.
digitalocean_key() {
  local k=""
  # Read once per list (digitalocean_json): its parallel reads must not each ask the keychain.
  if [ -n "${_DIGITALOCEAN_KEY:-}" ]; then printf '%s' "$_DIGITALOCEAN_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of digitalocean)" || k=""
  elif [ -n "${DIGITALOCEAN_TOKEN:-}" ]; then k="$DIGITALOCEAN_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$DIGITALOCEAN_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No DigitalOcean token. Create one at cloud.digitalocean.com > API > Tokens (apps: read, update), then: pbpaste | deploys digitalocean set-key" >&2; return 1; }
  # The key goes into a line of curl's config: a quote, backslash or line break would add a directive.
  # key_of refuses those already; the environment and keychain paths on their own are checked here.
  case "$k" in *[\"\\]*|*[[:cntrl:]]*) echo "The DigitalOcean token has a character a token cannot have (quote, backslash or line break): set it again (DIGITALOCEAN_TOKEN or deploys digitalocean set-key)" >&2; return 1;; esac
  printf '%s' "$k"
}

# FEA-078: {"remaining":N,"resetAt":<Unix s>|null} from a header file curl wrote (-D), from the
# ratelimit-remaining and ratelimit-reset (Unix epoch, per hour) headers; null when there are none. Without jq (doctor output).
digitalocean_ratelimit() {
  tr -d '\r' < "$1" 2>/dev/null | awk -F': *' '
    { n = tolower($1) } n ~ /^(x-)?ratelimit-remaining$/ && $2 ~ /^[0-9]+$/ { r = $2 }
    n ~ /^(x-)?ratelimit-reset$/ && $2 ~ /^[0-9]+$/ { t = $2 }
    END { if (r == "") print "null"; else printf "{\"remaining\":%s,\"resetAt\":%s}\n", r, (t == "" ? "null" : t) }'
}

# PRV-130: deploys' shared http_call (lib/http.sh) does the request when deploys has it; the
# code in digitalocean_call below is the fallback (this file run on its own, or a deploys without lib/).
# In a subshell, so its die returns 1 here like the rest of this file, and its "Error: " is
# dropped: callers print the reason again or keep it as fetchError.
digitalocean_http() {  # <method> <url> <body> <key> <fix>
  local e rc=0
  # shellcheck disable=SC2034  # read by http_call
  local HTTP_AUTH="Authorization: Bearer $4" HTTP_FIX="$5"
  e="$(mktemp)"
  ( http_call DigitalOcean "$1" "$2" "$3" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# digitalocean_call METHOD PATH [BODY] — the answer on stdout; on failure a reason on stderr, rc 1.
# The token goes to curl on stdin (-K -), so it never shows in the process list. Only for
# api.digitalocean.com: log URLs are pre-signed and must never get the token (digitalocean_fetch).
digitalocean_call() {
  local method="$1" path="$2" body="${3:-}" key out code try err bodyf=""
  key="$(digitalocean_key)" || return 1
  # Not with a body: this function keeps its own curl for those (a spec can hold plain env values; both ways
  # write the body to a 0600 file, never an argument).
  # Not when the doctor wants the headers (DIGITALOCEAN_HEADERS): http_call does not keep them.
  if [ -z "$body" ] && [ -z "${DIGITALOCEAN_HEADERS:-}" ] && declare -F http_call >/dev/null; then
    local fix="deploys digitalocean set-key; the token needs read and update scope for apps"
    [ -z "${DIGITALOCEAN_TOKEN:-}" ] || fix="check DIGITALOCEAN_TOKEN in the environment; it needs read and update scope for apps"
    digitalocean_http "$method" "$DIGITALOCEAN_API$path" "" "$key" "$fix"; return
  fi
  local args=(-sS --compressed -A "deploy-center-cli" --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 -X "$method" -H "Accept: application/json" -K -)
  # A body goes through a private file, not an argument: a spec can hold plain env values.
  if [ -n "$body" ]; then
    bodyf="$(umask 077; mktemp)"; printf '%s' "$body" > "$bodyf"
    args+=(-H "Content-Type: application/json" --data-binary "@$bodyf")
  fi
  # The doctor asks for the headers (rate limit) with DIGITALOCEAN_HEADERS=<file>.
  [ -z "${DIGITALOCEAN_HEADERS:-}" ] || args+=(-D "$DIGITALOCEAN_HEADERS")
  err="$(mktemp)"
  # Ctrl-C or kill: the body file (a spec can hold plain env values) goes, then the signal's exit status.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  # shellcheck disable=SC2064  # the file names are fixed now on purpose
  trap "rm -f '$err' '$bodyf'; exit 130" INT
  # shellcheck disable=SC2064  # the file names are fixed now on purpose
  trap "rm -f '$err' '$bodyf'; exit 143" TERM
  for try in 1 2 3; do
    out="$(printf 'header = "Authorization: Bearer %s"\n' "$key" | curl "${args[@]}" -w '\n%{http_code}' "$DIGITALOCEAN_API$path" 2>"$err")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    # Only reads are repeated: a POST that timed out may have started a deployment already.
    case "$code" in
      429) [ "$try" -lt 3 ] && { sleep $((try * 3)); continue; } ;;
      5*|000) [ "$method" = GET ] && [ "$try" -lt 3 ] && { sleep $((try * 2 + RANDOM % 3)); continue; } ;;
    esac
    break
  done
  [ "$code" != 000 ] || out="$(tail -n 1 "$err")"
  rm -f "$err" ${bodyf:+"$bodyf"}
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  if [[ "$code" != 2* ]]; then
    local hint="" fix="deploys digitalocean set-key" msg
    [ -n "${DIGITALOCEAN_TOKEN:-}" ] && fix="check DIGITALOCEAN_TOKEN in the environment"
    case "$code" in
      000) hint=" (no answer: network or timeout)";;
      401) hint=" (the DigitalOcean token is wrong or expired: $fix)";;
      403) hint=" (the token may not do this: it needs read and update scope for apps)";;
      404) hint=" (not found: renamed or deleted?)";;
      409|422) hint=" (DigitalOcean refused it)";;
      429) hint=" (rate limit: try again in a minute)";;
      5*) hint=" (DigitalOcean had a problem: try again later)";;
    esac
    msg="$(printf '%s' "$out" | jq -r '.message // .id // empty' 2>/dev/null)" || msg=""
    # Not JSON (curl's own error, a proxy's HTML page): its first 200 characters, on one line.
    [ -n "$msg" ] || msg="$(printf '%s' "$out" | tr '\n\r\t' '   ' | cut -c1-200)"
    echo "DigitalOcean $method ${path%%\?*} -> HTTP $code$hint${msg:+: $msg}" >&2
    return 1
  fi
  printf '%s' "$out"
}

# A pre-signed log URL: https only, and without the token (it would leak to another host).
digitalocean_fetch() {
  case "$1" in https://*) ;; *) echo "DigitalOcean: skipped a log URL that is not https" >&2; return 1 ;; esac
  # On stdin, not in the process list; two redirects at most.
  curl_url_cfg "$1" | curl -K - -sSfL --proto "=https" --proto-redir "=https" --max-redirs 2 --connect-timeout 10 --max-time 120
}

# Every app, all pages (links.pages.next is set while there are more).
digitalocean_apps() {
  local page=1 pages="" chunk
  while :; do
    chunk="$(digitalocean_call GET "/v2/apps?page=$page&per_page=100")" || return 1
    # An HTML error page with status 200 is no list: a reason, not an empty list.
    echo "$chunk" | jq -e 'type == "object" and ((.apps // []) | type == "array")' >/dev/null 2>&1 || { echo "DigitalOcean: page $page of the apps is not a list" >&2; return 1; }
    pages="$pages$(echo "$chunk" | jq -c '.apps // []')"$'\n'
    [ "$(echo "$chunk" | jq -r '.links.pages.next // empty')" = "" ] && break
    page=$((page + 1))
    [ "$page" -le 50 ] || { echo "DigitalOcean: more than 50 pages of apps; the list stops here" >&2; break; }
  done
  # Joined once at the end, not page by page (that grows with every page).
  printf '%s' "$pages" | jq -sc 'add // []'
}

# An app by name (spec.name), id, live domain or one of its domains.
digitalocean_id_of() {
  local n="$1" id
  # An app id (a UUID) needs no listing of every app; a wrong one fails at the next call.
  if [[ "$n" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then echo "$n"; return 0; fi
  id="$(digitalocean_apps | jq -r --arg n "$n" '.[] | select(.id==$n or .spec.name==$n
    or .live_domain==$n or ([.spec.domains[]?.domain] | index($n))) | .id')" || return 2
  [ -n "$id" ] || { echo "No DigitalOcean app named \"$n\". See: deploys digitalocean list" >&2; return 1; }
  # Two apps may share a name (or a domain after a move): never pick one at random, a deploy would go to the wrong app.
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several DigitalOcean apps match \"$n\"; use the app id: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  echo "$id"
}
# An app id (a UUID, what watch passes every 6 s) as it is, without listing every app again.
# Not for _has: there "exists" must be asked, and a UUID could be another provider's.
digitalocean_id_fast() {
  # The whole UUID, as the strict check of _id_of: the loose glob let any text (/../) into an API path.
  if [[ "$1" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then echo "$1"; else digitalocean_id_of "$1"; fi
}

# jq definitions shared by the readers below.
# shellcheck disable=SC2016
DIGITALOCEAN_JQ='
  '"${JQ_T-}"'
  # App Platform deployment phase -> contract phase. UNKNOWN is what a deployment has before
  # App Platform gave it a phase: it has not started, so it counts as queued.
  def phase: if . == null then null
    elif test("^(PENDING_BUILD|PENDING_DEPLOY|QUEUED|UNKNOWN)$") then "queued"
    elif test("^(BUILDING|DEPLOYING)$") then "building"
    elif . == "ACTIVE" then "ready"
    elif . == "ERROR" then "failed"
    elif test("^(CANCELED|SUPERSEDED)$") then "canceled"
    else null end;
  def kinds: ["services","static_sites","workers","jobs","functions"];
  def gits: ["github","gitlab","bitbucket"];
  def components: . as $s | [kinds[] as $k | ($s[$k] // [])[]];
  def git_of: first(gits[] as $g | .[$g] // empty | objects);
  # The flag of one component: true, false, or null when it has no source that can deploy on push.
  def push_flag: if git_of then (git_of.deploy_on_push == true)
    elif (.image.deploy_on_push | type) == "object" then (.image.deploy_on_push.enabled == true)
    else null end;
  def auto_on: [components[] | push_flag] | any(. == true);
  # The only change `off` makes: every deploy_on_push to false. Image sources only where the flag
  # is there already (it is valid for DOCR images only); everything else stays byte for byte.
  def push_off: reduce kinds[] as $k (.;
    if (.[$k] | type) == "array" then .[$k] |= map(
      reduce gits[] as $g (.; if (.[$g] | type) == "object" then .[$g].deploy_on_push = false else . end)
      | if (.image.deploy_on_push | type) == "object" then .image.deploy_on_push.enabled = false else . end)
    else . end);
  # `on`: the flags from a saved spec put back, matched by component kind and name.
  def push_from($old): reduce kinds[] as $k (.;
    if (.[$k] | type) == "array" then .[$k] |= map(. as $c
      | (($old[$k] // []) | map(select(.name == $c.name)) | .[0]) as $o
      | if $o == null then . else
          reduce gits[] as $g (.; if (.[$g] | type) == "object" and ($o[$g] | type) == "object"
            then .[$g].deploy_on_push = ($o[$g].deploy_on_push // false) else . end)
          | if (.image.deploy_on_push | type) == "object" and ($o.image.deploy_on_push | type) == "object"
            then .image.deploy_on_push.enabled = ($o.image.deploy_on_push.enabled // false) else . end
        end)
    else . end);
  def sha_of: [(.services, .static_sites, .workers, .jobs, .functions) // [] | .[]
    | .source_commit_hash // empty] | .[0] // null;
  def deploy_out($url; $app): {id, state:(.phase // null), phase:(.phase | phase), url:$url,
    dashboardUrl:(if $app and .id then "'"$DIGITALOCEAN_DASHBOARD"'/\($app)/deployments/\(.id)" else null end),
    sha:sha_of, msg:(.cause // null), createdAt:(.created_at | t),
    progress:(if .progress then "\(.progress.success_steps // 0)/\(.progress.total_steps // 0)" else null end),
    error:(if .phase == "ERROR" then ([.progress.steps[]? | select(.status == "ERROR") | .reason.message // .name] | .[0] // null) else null end)};
  def url_of: .live_url // .default_ingress // null;
'

digitalocean_app() { digitalocean_call GET "/v2/apps/$1"; }

# ---------- the contract ----------

# One line, with printf (not jq): deploys greps it without jq (meta_flag, meta_str, key_of,
# doctor). Contract fields: id, label, noun, defaultOn, keyEnv (an array), keychain, caps
# (docs/PROVIDERS.md). Off by default.
digitalocean_meta() {
  printf '{"id":"digitalocean","label":"DigitalOcean App Platform","noun":"app","defaultOn":false,"keyEnv":["DIGITALOCEAN_TOKEN"],"keychain":"%s","onDryRun":true,"caps":{"off":true,"sha":false,"cancel":true,"rollback":true,"logs":true,"preview":false}}\n' "$DIGITALOCEAN_KEYCHAIN"
}

# Usable without asking anyone: tools there and a token found (not checked against DigitalOcean).
digitalocean_ready() {
  command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && digitalocean_key >/dev/null 2>&1
}

digitalocean_has() { digitalocean_id_of "$1" 2>/dev/null; }

# One app with its newest deployment as {..app, _d:{last} | {fetchError}}, for digitalocean_json.
digitalocean_app_last() {
  local a="$1" id d
  id="$(echo "$a" | jq -r '.id')"
  if d="$(digitalocean_call GET "/v2/apps/$id/deployments?page=1&per_page=1" 2>&1)"; then
    # A 200 that is not JSON (a proxy's page) is this app's error, not an empty --argjson.
    d="$(echo "$d" | jq -c 'if type == "object" then {last:(.deployments[0] // null)} else error("no list") end' 2>/dev/null)" \
      || d="$(jq -nc '{fetchError:"DigitalOcean answered without a deployment list"}')"
  else
    d="$(jq -nc --arg e "$d" '{fetchError:$e}')"
  fi
  # On stdin, not as arguments: the app holds its spec, and a spec can hold plain env values (ps shows arguments).
  printf '%s\n%s\n' "$a" "$d" | jq -sc '.[0] + {_d:.[1]}'
}

digitalocean_json() {
  local apps out a tmpd n=0 _DIGITALOCEAN_KEY pids=()
  apps="$(digitalocean_apps)" || die "Could not list DigitalOcean apps"
  # The token once, for the reads below (they run eight at a time).
  _DIGITALOCEAN_KEY="$(digitalocean_key)" || die "Could not list DigitalOcean apps"
  # The app list has the active and the in-progress deployment, not a failed one: ask for the
  # newest, eight apps at a time (one after another took seconds for many apps), a file each.
  par_tmp tmpd
  local lim; lim="$(parallel_limit 8)"   # once, not per app
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    n=$((n + 1))
    ( digitalocean_app_last "$a" > "$tmpd/$n.json" ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(echo "$apps" | jq -c '.[]')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  # (no file at all is an empty list; an answer jq cannot read is an error, not "no deploys")
  out="$({ cat "$tmpd"/*.json 2>/dev/null || true; } | jq -s '.')" || { par_tmp_rm "$tmpd"; die "DigitalOcean: could not read the answers"; }
  par_tmp_rm "$tmpd"
  echo "$out" | jq "$DIGITALOCEAN_JQ"'
    [ .[] | (.spec // {}) as $s
      | ([$s | components[] | git_of] | .[0]) as $git
      | (._d.last // .in_progress_deployment // .pending_deployment // .active_deployment // {}) as $new
      | (.active_deployment // {}) as $live
      | ((.pinned_deployment != null) or ($s.maintenance.archive == true)) as $paused
      | {name:($s.name // .id), id,
         auto:($s | auto_on),
         paused:$paused,
         deployable:(([$s | components[] | select(git_of or (.image | type) == "object")] | length > 0) and ($paused | not)),
         # GitHub: owner/name; GitLab and Bitbucket with their host, so heads are asked there.
         repo:(([$s | components[] | first(gits[] as $g | select((.[$g] | type) == "object") | $g)] | .[0]) as $h
               | ($git.repo // null) | if . == null then null elif $h == "gitlab" then "gitlab.com/\(.)"
                 elif $h == "bitbucket" then "bitbucket.org/\(.)" else . end),
         ref:($git.branch // null),
         domain:(.live_domain // ((url_of // "") | sub("^https?://";"") | sub("/.*$";"") | if . == "" then null else . end)),
         url:url_of, dashboardUrl:"'"$DIGITALOCEAN_DASHBOARD"'/\(.id)",
         lastAt:($new.created_at | t), lastState:($new.phase // null), liveAt:(($live.updated_at // $live.created_at) | t),
         lastSha:($live | sha_of),
         lastMsg:($live.cause // null),
         fetchError:(._d.fetchError // null), phase:($new.phase // null | phase),
         latestId:($new.id // null), latestSha:($new | sha_of)} ]
    | sort_by((.name // "") | ascii_downcase)'
}

# digitalocean_off <app>: deploy_on_push=false on every component. GET the spec, change only the
# flags, PUT the whole spec back. The spec before the change goes to do-specs/<id>.json.
digitalocean_off() {
  # --all (docs/PROVIDERS.md): every app, one by one. One that fails does not stop the rest;
  # they are counted and the exit code says so. The list first, on its own: a failed read stops here.
  if [ "${1:-}" = --all ]; then
    local _names _n _bad=0
    _names="$(digitalocean_apps | jq -r '.[] | .id // empty')" || die "DigitalOcean: could not list the apps"
    while IFS= read -r _n; do
      [ -n "$_n" ] || continue
      ( digitalocean_off_one "$_n" ) || _bad=$((_bad + 1))
    done <<< "$_names"
    [ "$_bad" = 0 ] || die "$_bad DigitalOcean app$([ "$_bad" = 1 ] || echo s) could not be switched off (see above); the others are done"
    echo "Done. No DigitalOcean app deploys on push any more."
    return 0
  fi
  digitalocean_off_one "$@"
}

digitalocean_off_one() {
  local app="$1" id info spec new back res left
  id="$(digitalocean_id_of "$app")" || die "DigitalOcean app $app not found"
  info="$(digitalocean_app "$id")" || die "DigitalOcean: could not read $app"
  spec="$(echo "$info" | jq -c '.app.spec // empty')"
  [ -n "$spec" ] || die "DigitalOcean: $app came back without a spec"
  if [ "$(echo "$spec" | jq "$DIGITALOCEAN_JQ"'auto_on')" != true ]; then
    echo "DigitalOcean: $app already does not deploy on push. Deploy with: deploys digitalocean deploy $app"
    return 0
  fi
  back="$(digitalocean_specs_dir)/$id.json"
  # A saved spec that `on` has not used yet is the original one: a second `off` (after a partial first one) keeps it.
  [ -s "$back" ] || { (umask 077; echo "$spec" | jq . > "$back.tmp") && mv "$back.tmp" "$back" && chmod 600 "$back"; } \
    || die "DigitalOcean: could not save the spec of $app; nothing was changed"
  new="$(echo "$spec" | jq -c "$DIGITALOCEAN_JQ"'push_off')"
  # update_all_source_versions stays false: the PUT must not pull a newer commit.
  res="$(digitalocean_call PUT "/v2/apps/$id" "$(printf '%s' "$new" | jq -c '{spec:., update_all_source_versions:false}')")" \
    || die "DigitalOcean: could not update the spec of $app (the old one is kept in $back)"
  left="$(echo "$res" | jq -r "$DIGITALOCEAN_JQ"'.app.spec // {} | [components[] | select(push_flag == true) | .name] | join(", ")')"
  [ -z "$left" ] || die "DigitalOcean: $app still deploys on push for: $left"
  echo "DigitalOcean: $app no longer deploys on push (the old spec is in $back). Deploy with: deploys digitalocean deploy $app"
}

# digitalocean_on <app>: the deploy_on_push flags from the saved spec put back on the current
# spec. Only the flags: other changes made since `off` (env, sizes, domains) are kept.
# shellcheck source=../lib/onmany.sh
declare -F on_many >/dev/null || [ ! -f "${BASH_SOURCE[0]%/*}/../lib/onmany.sh" ] || . "${BASH_SOURCE[0]%/*}/../lib/onmany.sh"
digitalocean_on() { on_many digitalocean "DigitalOcean" digitalocean_on_one "$(for f in "$(digitalocean_specs_dir)"/*.json; do [ ! -e "$f" ] || basename "$f" .json; done)" "$@"; }
digitalocean_on_one() {
  local app="$1" id info spec back new
  id="$(digitalocean_id_of "$app")" || die "DigitalOcean app $app not found"
  back="$(digitalocean_specs_dir)/$id.json"
  [ -s "$back" ] || die "DigitalOcean: no saved spec for $app ($back). Turn it on in the dashboard: $DIGITALOCEAN_DASHBOARD/$id/settings"
  info="$(digitalocean_app "$id")" || die "DigitalOcean: could not read $app"
  spec="$(echo "$info" | jq -c '.app.spec')"
  new="$(echo "$spec" | jq -c --slurpfile old "$back" "$DIGITALOCEAN_JQ"'push_from($old[0])')"
  # Restored: the saved spec is set aside, so a later `on --all` does not undo what was turned off by hand since.
  if [ "$new" = "$spec" ]; then mv -f "$back" "$back.restored"; echo "DigitalOcean: $app already has the saved deploy-on-push settings"; return 0; fi
  digitalocean_call PUT "/v2/apps/$id" "$(printf '%s' "$new" | jq -c '{spec:., update_all_source_versions:false}')" >/dev/null \
    || die "DigitalOcean: could not update the spec of $app"
  mv -f "$back" "$back.restored"
  echo "DigitalOcean: $app deploys on push again, as before"
}

# digitalocean_deploy_json <app> — a new deployment of the branch's newest commit.
digitalocean_deploy_json() {
  local app="$1" id info out lock="" force=false
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "DigitalOcean App Platform cannot deploy a preview (it has no preview deploys)" ;;
      --sha) die "DigitalOcean App Platform cannot deploy a given commit: a deployment always builds the newest commit of the branch" ;;
      --no-cache) force=true ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <app> [--no-cache]" ;;
    esac; shift
  done
  id="$(digitalocean_id_of "$app")" || die "DigitalOcean app $app not found"
  info="$(digitalocean_app "$id")" || die "DigitalOcean: could not read $app"
  [ "$(echo "$info" | jq '.app.pinned_deployment != null')" = true ] \
    && die "DigitalOcean: $app is pinned to a rollback. Commit or revert it in the dashboard first: $DIGITALOCEAN_DASHBOARD/$id"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "digitalocean-$id")" || exit 1; fi
  out="$(start_post digitalocean_call POST "/v2/apps/$id/deployments" "{\"force_build\":$force}")" \
    || { start_unlock "$lock"; die "DigitalOcean: could not start a deployment of $app"; }
  echo "$out" | jq -e '.deployment.id' >/dev/null 2>&1 || { rm -f "$lock"; die "DigitalOcean: $(echo "$out" | head -c 400)"; }
  { echo "$info" | jq -c .app; echo "$out"; } | jq -s '.[0] as $a | .[1] | '"$DIGITALOCEAN_JQ"'
    .deployment | {id, url:($a | url_of), state:(.phase // null), phase:(.phase | phase)}'
}

# digitalocean_status_json <app> <deployment-id> — App Platform needs the app to find a deployment.
digitalocean_status_json() {
  local app="${1:-}" d="${2:-}" id out
  [ -n "$d" ] || die "DigitalOcean: status needs the app and the deployment id"
  case "$d" in *[!A-Za-z0-9_-]*) die "DigitalOcean: \"$d\" is not a deployment id" ;; esac
  id="$(digitalocean_id_fast "$app")" || die "DigitalOcean app $app not found"
  out="$(digitalocean_call GET "/v2/apps/$id/deployments/$d")" || die "DigitalOcean: could not read deployment $d"
  echo "$out" | jq --arg app "$id" "$DIGITALOCEAN_JQ"'.deployment | deploy_out(null; $app)'
}

digitalocean_latest_json() {
  local id out
  id="$(digitalocean_id_fast "$1")" || die "DigitalOcean app $1 not found"
  out="$(digitalocean_call GET "/v2/apps/$id/deployments?page=1&per_page=1")" || die "DigitalOcean: could not read the deployments of $1"
  echo "$out" | jq --arg app "$id" "$DIGITALOCEAN_JQ"'.deployments[0] // null | if . then deploy_out(null; $app) else null end'
}

# The contract (watch, deploy --wait): deployId<TAB>phase<TAB>state, "none" when there is none.
# The JSON stays in digitalocean_status_json/_latest_json, and `deploys digitalocean status|latest` prints it.
DIGITALOCEAN_TSV='if . == null then "none\t\tnone" else "\(.id // "none")\t\(.phase // "")\t\(.state // .status // .phase // "?")" end'
digitalocean_status() { local j; j="$(digitalocean_status_json "$@")" || return 1; printf '%s\n' "${j:-null}" | jq -r "$DIGITALOCEAN_TSV"; }
digitalocean_latest() { local j; j="$(digitalocean_latest_json "$@")" || return 1; printf '%s\n' "${j:-null}" | jq -r "$DIGITALOCEAN_TSV"; }
digitalocean_cli_status() { digitalocean_status_json "$@"; }
digitalocean_cli_latest() { digitalocean_latest_json "$@"; }

# digitalocean_history <app> [n]: the last n deployments as a table for `deploys history`. STATE is
# App Platform's own phase; COMMIT the first component's source commit (or the one the cause names);
# TOOK from created to updated once the deployment is over. One page: App Platform gives up to 200.
digitalocean_history() {
  local n="${2:-20}" id
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  id="$(digitalocean_id_fast "$1")" || die "DigitalOcean app $1 not found"
  digitalocean_call GET "/v2/apps/$id/deployments?page=1&per_page=$n" | jq -r "$DIGITALOCEAN_JQ"'
    def when: t | if . then strftime("%Y-%m-%d %H:%M") else null end;
    def sha: first((.services, .static_sites, .workers, .jobs, .functions)[]? | .source_commit_hash // empty)
      // .cause_details.git_push.commit_sha // ((.cause // "") | try capture("commit (?<c>[0-9a-f]{7,40})").c catch null);
    def took: if (.phase | phase) as $p | ($p == "ready" or $p == "failed" or $p == "canceled")
      then (.created_at | t) as $x | (.updated_at | t) as $y | if $x and $y then "\($y - $x)s" else "" end else "" end;
    (.deployments // [])[] | [(.created_at | when), (.phase // "?"), ((sha // "") | tostring | .[0:7]),
       ((.cause_details.type // (if .cause == "manual" then "MANUAL" else "" end)) | tostring | ascii_downcase), took]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

# digitalocean_cancel <app> <deployment-id>
digitalocean_cancel() {
  local app="${1:-}" d="${2:-}" id
  [ -n "$d" ] || die "DigitalOcean: cancel needs the app and the deployment id"
  case "$d" in *[!A-Za-z0-9_-]*) die "DigitalOcean: \"$d\" is not a deployment id" ;; esac
  id="$(digitalocean_id_of "$app")" || die "DigitalOcean app $app not found"
  digitalocean_call POST "/v2/apps/$id/deployments/$d/cancel" >/dev/null || die "DigitalOcean: could not cancel $d"
  jq -nc --arg d "$d" '{id:$d, state:"CANCELED", phase:"canceled", message:"DigitalOcean: deployment \($d) canceled"}'
}

# digitalocean_rollback <app> [deployment-id]: back to the deployment that was live before the
# active one (or the one given). Each candidate is checked with /rollback/validate first. The
# rollback is committed at once (skip_pin): a pinned app takes no new deployments, ours included.
digitalocean_rollback() {
  local app="$1" want="${2:-}" id info live list cands c v target=""
  id="$(digitalocean_id_of "$app")" || die "DigitalOcean app $app not found"
  # Held until it goes stale, as after a deploy: a second rollback must not pile onto this one.
  local lock=""
  if declare -F start_lock >/dev/null; then lock="$(start_lock "digitalocean-$id")" || exit 1; fi
  if [ -n "$want" ]; then cands="$want"; else
    info="$(digitalocean_app "$id")" || { rm -f "$lock"; die "DigitalOcean: could not read $app"; }
    live="$(echo "$info" | jq -r '.app.active_deployment.id // empty')"
    list="$(digitalocean_call GET "/v2/apps/$id/deployments?page=1&per_page=100")" || { rm -f "$lock"; die "DigitalOcean: could not read the deployments of $app"; }
    # Newest first. Only deployments older than the live one, and only ones that went live.
    # A rollback is a clone of an older deployment: go on behind the one it cloned, not behind the clone.
    cands="$(echo "$list" | jq -r --arg live "$live" '.deployments // [] | . as $all
      | def from($i): $all[$i] as $d
          | if (($d.cause // "") | test("roll ?back"; "i")) and ($d.cloned_from // "") != "" then
              ([$all | to_entries[] | select(.value.id == $d.cloned_from and .key > $i) | .key][0]) as $j
              | if $j == null then $i else from($j) end
            else $i end;
      (map(.id) | index($live)) as $li | (if $li == null then null else from($li) end) as $i
      | (if $i == null then . else .[($i + 1):] end)
      | [.[] | select(.id != $live and (.phase == "SUPERSEDED" or .phase == "ACTIVE"))] | .[:5][] | .id')"
  fi
  local verr
  for c in $cands; do
    verr="$(mktemp)"
    v="$(digitalocean_call POST "/v2/apps/$id/rollback/validate" "$(jq -nc --arg d "$c" '{deployment_id:$d, skip_pin:true}')" 2>"$verr")" || {
      # "This one cannot be rolled back to" (400/404/409/422) is a reason to try the next candidate;
      # a bad token, a rate limit, a 5xx or no answer is not: say so, never "no earlier deployment".
      if grep -qE 'HTTP (400|404|409|422)' "$verr"; then
        [ -z "$want" ] || { local r; r="$(cat "$verr")"; rm -f "$verr"; rm -f "$lock"; die "DigitalOcean: cannot roll $app back to $c: ${r#*-> }"; }
        rm -f "$verr"; continue
      fi
      local r; r="$(cat "$verr")"; rm -f "$verr" "$lock"; die "${r:-DigitalOcean: could not validate the rollback of $app}"
    }
    rm -f "$verr"
    if [ "$(echo "$v" | jq '.valid == true')" = true ]; then
      target="$c"
      echo "$v" | jq -r '.warnings[]? | "DigitalOcean warns: \(.message)"' >&2
      break
    fi
    [ -n "$want" ] && { rm -f "$lock"; die "DigitalOcean: cannot roll $app back to $c: $(echo "$v" | jq -r '.error.message // "not valid"')"; }
  done
  [ -n "$target" ] || { rm -f "$lock"; die "DigitalOcean: $app has no earlier deployment that can be rolled back to (looked at the 5 newest candidates among the last 100 deployments; name a deployment id to go further back)"; }
  local out
  out="$(start_post digitalocean_call POST "/v2/apps/$id/rollback" "$(jq -nc --arg d "$target" '{deployment_id:$d, skip_pin:true}')")" \
    || { start_unlock "$lock"; die "DigitalOcean: could not roll back to $target"; }
  # The rollback is a deployment of its own when App Platform names one; else no id (the target is an old,
  # superseded deployment: watching it would report the rollback as canceled).
  printf '%s' "$out" | jq -c --arg t "$target" --arg a "$app" "$DIGITALOCEAN_JQ"'(try .deployment catch null) as $d
    | {id:($d.id // null), state:($d.phase // "PENDING_DEPLOY"), phase:(($d.phase // "PENDING_DEPLOY") | phase), target:$t,
       message:"DigitalOcean: \($a) is rolling back to deployment \($t)"}' 2>/dev/null \
    || jq -nc --arg t "$target" --arg a "$app" '{id:null, state:"PENDING_DEPLOY", phase:"queued", target:$t, message:"DigitalOcean: \($a) is rolling back to deployment \($t)"}'
}

# digitalocean_logs <app> [--id <deployment>] [--component <name>] [--type build|deploy|run]: the log of each
# component, read from the historic URLs App Platform returns (pre-signed, no token sent there). build is the
# default; deploy is the deploy step (health checks, pre-deploy jobs), run what the running app wrote
# (API: type=BUILD|DEPLOY|RUN|RUN_RESTARTED).
digitalocean_logs() {
  local app="$1" d="" only="" n="" id dep comps c res urls u ltype=BUILD
  shift
  # `deploys logs` calls <app> <lines> <deployId>, positional; the flags work too.
  while [ $# -gt 0 ]; do case "$1" in
    --id) [ $# -ge 2 ] || die "--id needs a deploy id"; d="$2"; shift 2 ;;
    --component) [ $# -ge 2 ] || die "--component needs a name"; only="$2"; shift 2 ;;
    --type) [ $# -ge 2 ] || die "--type needs build, deploy or run"
            case "$2" in build) ltype=BUILD ;; deploy) ltype=DEPLOY ;; run) ltype=RUN ;; *) die "DigitalOcean: --type is build, deploy or run, not \"$2\"" ;; esac; shift 2 ;;
    -*) die "Unknown option $1. Usage: digitalocean_logs <app> [lines] [deployId | --id <deployment>] [--component <name>] [--type build|deploy|run]" ;;
    '') shift ;;
    *[!0-9]*) d="$1"; shift ;;
    *) n="$1"; shift ;;
  esac; done
  case "$d$only" in *[!A-Za-z0-9_-]*) die "DigitalOcean: \"$d$only\" is not a deployment id or component name" ;; esac
  id="$(digitalocean_id_of "$app")" || die "DigitalOcean app $app not found"
  if [ -n "$d" ]; then
    dep="$(digitalocean_call GET "/v2/apps/$id/deployments/$d")" || die "DigitalOcean: could not read deployment $d"
    dep="$(echo "$dep" | jq -c '.deployment')"
  else
    dep="$(digitalocean_call GET "/v2/apps/$id/deployments?page=1&per_page=1")" || die "DigitalOcean: could not read the deployments of $app"
    dep="$(echo "$dep" | jq -c '.deployments[0] // empty')"
  fi
  [ -n "$dep" ] || die "DigitalOcean: $app has no deployments yet"
  d="$(echo "$dep" | jq -r '.id')"
  # Components built from source; databases have no build log.
  comps="$(echo "$dep" | jq -r "$DIGITALOCEAN_JQ"'.spec // {} | components[] | .name')"
  [ -n "$comps" ] || comps="$(digitalocean_app "$id" | jq -r "$DIGITALOCEAN_JQ"'.app.spec // {} | components[] | .name')"
  [ -n "$comps" ] || die "DigitalOcean: $app has no components with a build log"
  local got=0 failed=0
  for c in $comps; do
    [ -z "$only" ] || [ "$c" = "$only" ] || continue
    res="$(digitalocean_call GET "/v2/apps/$id/deployments/$d/components/$c/logs?type=$ltype&follow=false")" || { echo "DigitalOcean: could not read the log of $c" >&2; failed=1; continue; }
    got=1
    urls="$(echo "$res" | jq -r '.historic_urls[]? // empty')"
    echo "== $c (deployment $d) =="
    if [ -z "$urls" ]; then
      echo "(no $(printf '%s' "$ltype" | tr 'A-Z' 'a-z') log archived yet; it may still be running: $DIGITALOCEAN_DASHBOARD/$id/deployments/$d)"
      continue
    fi
    # The end of each log, like the other providers: a build log can be megabytes.
    for u in $urls; do
      if [ -n "$n" ]; then digitalocean_fetch "$u" | tail -n "$n" || { echo "(could not read $c's log: $DIGITALOCEAN_DASHBOARD/$id/deployments/$d)"; failed=1; }
      else digitalocean_fetch "$u" || { echo "(could not read $c's log: $DIGITALOCEAN_DASHBOARD/$id/deployments/$d)"; failed=1; }; fi
    done
  done
  [ -z "$only" ] || [ "$got" = 1 ] || [ "$failed" = 1 ] || die "DigitalOcean: $app has no component named $only"
  # One component without this log (a static site has no run log) is a notice; none read at all is an error.
  [ "$got" = 1 ] || [ "$failed" = 0 ]
}

# digitalocean_url <app> [--dashboard]
digitalocean_url() {
  local id info
  id="$(digitalocean_id_of "$1")" || die "DigitalOcean app $1 not found"
  if [ "${2:-}" = --dashboard ]; then echo "$DIGITALOCEAN_DASHBOARD/$id"; return 0; fi
  info="$(digitalocean_app "$id")" || die "DigitalOcean: could not read $1"
  echo "$info" | jq -r "$DIGITALOCEAN_JQ"'.app | url_of // empty'
}

# The token on stdin. Tried against GET /v2/apps first (a token with app scopes only has no account), saved only when DigitalOcean takes it.
digitalocean_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  # A key copied with a CR (Windows) or spaces around it: trimmed; spaces, quotes or a backslash inside are refused.
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys digitalocean set-key"
  key_shape_ok "$key" || die "That does not look like a DigitalOcean token"
  ( DIGITALOCEAN_TOKEN="$key"; key_of() { printf '%s' "$DIGITALOCEAN_TOKEN"; }; digitalocean_call GET "/v2/apps?per_page=1" >/dev/null ) \
    || die "DigitalOcean did not accept that token; nothing was saved"
  # On stdin to `security -i`, so the token is never an argument anyone can see.
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$DIGITALOCEAN_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "DigitalOcean token saved and working."
}

digitalocean_doctor() {
  local src="missing" ok=false err="" n=null specs h rl=null
  if [ -n "${DIGITALOCEAN_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${DIGITALOCEAN_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$DIGITALOCEAN_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    h="$(mktemp)"
    if err="$(DIGITALOCEAN_HEADERS="$h" digitalocean_call GET "/v2/apps?per_page=1" 2>&1 >/dev/null)"; then ok=true; err=""
      n="$(digitalocean_apps 2>/dev/null | jq 'length' 2>/dev/null)" || n=null
    fi
    rl="$(digitalocean_ratelimit "$h")"; rm -f "$h"
  fi
  specs="$(find "$(digitalocean_specs_dir)" -name '*.json' 2>/dev/null | wc -l | tr -d ' ')"
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --argjson s "${specs:-0}" --argjson rl "${rl:-null}" \
    '{provider:"digitalocean", key:$src, tokenOk:$ok, error:(if $err == "" then null else $err end),
      apps:$n, savedSpecs:$s, expiresAt:null, rateLimit:$rl}'
}
