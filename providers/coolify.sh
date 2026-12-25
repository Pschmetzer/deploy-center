#!/bin/bash
# providers/coolify.sh — the Coolify provider for `deploys` (opt-in: deploys providers enable coolify).
#
# Coolify builds on your own server. A push storm is not a bill there, it is a VPS at 100% CPU
# while your apps run on the same box. This provider turns off Coolify's per-application
# "Auto Deploy" and starts deploys by hand.
#
# Contract (docs/PROVIDERS.md): coolify_meta, _ready, _json, _has, _off, _deploy_json,
# _status, _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor.
# Phases: queued | building | ready | failed | canceled.
#
# Checked against Coolify's openapi.json and API controllers at v4.7.3. Rollback needs v4.3+.
#
# Instance: one per setup. COOLIFY_URL, else "url" in <config>/coolify.json, e.g.
#   {"url": "https://coolify.example.com"}
# Token: COOLIFY_TOKEN, else the keychain service deploy-center-coolify. Never printed.
# Permissions the token needs: read, write (auto-deploy switch), deploy; read:sensitive for build logs.
#
# State (in the deploys config folder, mode 0600):
#   coolify-off.json  {appUuid: {auto, previews, offAt}}  the values before we turned them off,
#                     so coolify_on can put them back.

# Run on its own, without deploys: lib/http.sh's helper for how many reads run at once (deploys has the full one).
declare -F parallel_limit >/dev/null || parallel_limit() { printf '%s' "${DEPLOYS_PARALLEL:-$1}"; }
COOLIFY_KEYCHAIN="deploy-center-coolify${KC_SUFFIX:-}"

# ---------- small helpers ----------

# What `deploys` defines (PRV-131). These stand in only when this file is sourced on its own
# (the provider tests do that); under `deploys` its own die, mtime and start_lock are used.
_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# GNU first: on Linux `stat -f` means the file system and "succeeds" with the wrong answer.
coolify_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }
coolify_off_file() {
  local d f; d="$(coolify_config_dir)"; f="$d/coolify-off.json"
  mkdir -p "$d" && chmod 700 "$d" 2>/dev/null
  [ -s "$f" ] || (umask 077; echo '{}' > "$f")
  echo "$f"
}
coolify_off_edit() {
  local f tmp lk="" rc=0; f="$(coolify_off_file)"; tmp="$(umask 077; mktemp "$f.XXXXXX")"
  # One writer at a time: the guard and a manual `off` must not lose each other's change.
  if declare -F file_lock >/dev/null && file_lock "$f" 60; then lk=1; fi
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f" && chmod 600 "$f" || { rm -f "$tmp"; rc=1; }
  [ -z "$lk" ] || file_unlock "$f"
  return "$rc"
}

# A pin that is not undone yet (--sha deploys pin the application's commit for a moment): written before the PATCH,
# removed when the commit is put back. A kill -9 or a power cut leaves it, and `deploys coolify unpin` (or the
# doctor, which names the applications) finds it. {"<uuid>": {"app", "before", "sha", "at"}}
coolify_pins_file() {
  local d f; d="$(coolify_config_dir)"; f="$d/coolify-pins.json"
  mkdir -p "$d" && chmod 700 "$d" 2>/dev/null
  [ -s "$f" ] || (umask 077; echo '{}' > "$f")
  # A damaged file is kept next to it, not read as "nothing pinned" and not overwritten by the next edit.
  if ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then
    mv -f "$f" "$f.broken.$(date +%s)" 2>/dev/null || rm -f "$f"
    echo "Warning: $f was not valid JSON; it was moved to $f.broken.* and an empty list started. Pins in it must be undone by hand (Configuration > Source)." >&2
    (umask 077; echo '{}' > "$f")
  fi
  echo "$f"
}
coolify_pins_edit() {
  local f tmp lk="" rc=0; f="$(coolify_pins_file)"; tmp="$(umask 077; mktemp "$f.XXXXXX")"
  if declare -F file_lock >/dev/null && file_lock "$f" 60; then lk=1; fi
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f" && chmod 600 "$f" || { rm -f "$tmp"; rc=1; }
  [ -z "$lk" ] || file_unlock "$f"
  return "$rc"
}

# The instance, without a trailing slash or /api/v1 (both are accepted as input).
coolify_base() {
  local u="${COOLIFY_URL:-}" f
  if [ -z "$u" ]; then
    f="$(coolify_config_dir)/coolify.json"
    [ -f "$f" ] && u="$(jq -r '.url // empty' "$f" 2>/dev/null)"
  fi
  [ -n "$u" ] || { echo "No Coolify instance. Set COOLIFY_URL, or run: deploys coolify set-url https://coolify.example.com" >&2; return 1; }
  u="${u%/}"; u="${u%/api/v1}"; u="${u%/}"
  case "$u" in http://*|https://*) ;; *) u="https://$u" ;; esac
  printf '%s' "$u"
}

# Whether the token may go to <base>: https, this machine, or plain http allowed on purpose
# (DEPLOYS_COOLIFY_ALLOW_HTTP=1, or `deploys coolify set-url <url> --allow-http` for that url).
coolify_http_ok() {
  local b="$1" h f
  case "$b" in http://*) ;; *) return 0 ;; esac
  h="${b#http://}"; h="${h%%[/?#]*}"; h="${h##*@}"; case "$h" in \[*\]*) h="${h%%]*}]" ;; *) h="${h%%:*}" ;; esac
  case "$h" in localhost|127.0.0.1|\[::1\]) return 0 ;; esac
  [ "${DEPLOYS_COOLIFY_ALLOW_HTTP:-}" = 1 ] && return 0
  f="$(coolify_config_dir)/coolify.json"
  [ -f "$f" ] && jq -e --arg b "$b" '.allowHttp == true and ((.url // "") | rtrimstr("/") | rtrimstr("/api/v1") | rtrimstr("/")) == $b' "$f" >/dev/null 2>&1
}

# The CA file of an instance with its own certificate authority: DEPLOYS_COOLIFY_CACERT, else what
# `deploys coolify set-url <url> --cacert <file>` kept for that address. Nothing when there is none (curl then takes its
# own store, or CURL_CA_BUNDLE / SSL_CERT_FILE); 1 with the reason when the named file cannot be read.
coolify_cacert() {  # coolify_cacert <base>
  local c="${DEPLOYS_COOLIFY_CACERT:-}" f
  if [ -z "$c" ]; then
    f="$(coolify_config_dir)/coolify.json"
    [ ! -f "$f" ] || c="$(jq -r --arg b "$1" 'if ((.url // "") | rtrimstr("/") | rtrimstr("/api/v1") | rtrimstr("/")) == $b then .cacert // empty else empty end' "$f" 2>/dev/null)" || c=""
  fi
  [ -n "$c" ] || return 0
  [ -f "$c" ] && [ -r "$c" ] || { echo "Coolify: the CA file $c cannot be read: deploys coolify set-url $1 --cacert <file> (or DEPLOYS_COOLIFY_CACERT)" >&2; return 1; }
  printf '%s' "$c"
}

# The token: environment first, then the keychain. Uses the shared key_of when A1 provides it.
coolify_key() {
  local k=""
  # Read once per list (coolify_json): its parallel reads must not each ask the keychain.
  if [ -n "${_COOLIFY_KEY:-}" ]; then printf '%s' "$_COOLIFY_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of coolify)" || k=""
  elif [ -n "${COOLIFY_TOKEN:-}" ]; then k="$COOLIFY_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$COOLIFY_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Coolify token. Create one in Coolify under Keys & Tokens > API tokens (read, write, deploy), then: pbpaste | deploys coolify set-key" >&2; return 1; }
  # The key goes into a line of curl's config: a quote, backslash or line break would add a directive.
  # key_of refuses those already; the environment and keychain paths on their own are checked here.
  case "$k" in *[\"\\]*|*[[:cntrl:]]*) echo "The Coolify token has a character a token cannot have (quote, backslash or line break): set it again (COOLIFY_TOKEN or deploys coolify set-key)" >&2; return 1;; esac
  printf '%s' "$k"
}

# FEA-078: {"remaining":N,"resetAt":<Unix s>|null} from a header file curl wrote (-D), from the
# X-RateLimit-Remaining (Laravel; a reset only comes with a 429) headers; null when there are none. Without jq (doctor output).
coolify_ratelimit() {
  tr -d '\r' < "$1" 2>/dev/null | awk -F': *' '
    { n = tolower($1) } n ~ /^(x-)?ratelimit-remaining$/ && $2 ~ /^[0-9]+$/ { r = $2 }
    n ~ /^(x-)?ratelimit-reset$/ && $2 ~ /^[0-9]+$/ { t = $2 }
    END { if (r == "") print "null"; else printf "{\"remaining\":%s,\"resetAt\":%s}\n", r, (t == "" ? "null" : t) }'
}

# PRV-130: deploys' shared http_call (lib/http.sh) does the request when deploys has it; the
# code in coolify_call below is the fallback (this file run on its own, or a deploys without lib/).
# In a subshell, so its die returns 1 here like the rest of this file, and its "Error: " is
# dropped: callers print the reason again or keep it as fetchError.
coolify_http() {  # <method> <url> <body> <key> <fix>
  local e rc=0
  # shellcheck disable=SC2034  # read by http_call
  local HTTP_AUTH="Authorization: Bearer $4" HTTP_FIX="$5" HTTP_CACERT="${COOLIFY_CA:-}"
  e="$(mktemp)"
  ( http_call Coolify "$1" "$2" "$3" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# coolify_call METHOD PATH [BODY] — the answer on stdout; on failure a reason on stderr, rc 1.
# The token goes to curl on stdin (-K -), so it never shows in the process list.
coolify_call() {
  local method="$1" path="$2" body="${3:-}" key base out code try err
  base="$(coolify_base)" || return 1
  coolify_http_ok "$base" || { echo "Coolify: $base is plain http, so the token would cross the network unencrypted. Use https, or allow it on purpose: deploys coolify set-url $base --allow-http (or DEPLOYS_COOLIFY_ALLOW_HTTP=1)" >&2; return 1; }
  key="$(coolify_key)" || return 1
  local COOLIFY_CA; COOLIFY_CA="$(coolify_cacert "$base")" || return 1
  # Not when the doctor wants the headers (COOLIFY_HEADERS): http_call does not keep them.
  if [ -z "${COOLIFY_HEADERS:-}" ] && declare -F http_call >/dev/null; then
    local fix="deploys coolify set-key; a 403 can also mean API access is off in Coolify: Settings > Advanced"
    [ -z "${COOLIFY_TOKEN:-}" ] || fix="check COOLIFY_TOKEN in the environment; a 403 can also mean API access is off in Coolify: Settings > Advanced"
    coolify_http "$method" "$base/api/v1$path" "$body" "$key" "$fix"; return
  fi
  local args=(-sS --connect-timeout 10 --max-time 60 -X "$method" -H "Accept: application/json" -K -)
  [ -z "$COOLIFY_CA" ] || args+=(--cacert "$COOLIFY_CA")
  # The body goes in through a file of our own, not as --data in the process list.
  local bodyf=""
  if [ -n "$body" ]; then bodyf="$(umask 077; mktemp)"; printf '%s' "$body" > "$bodyf"; args+=(-H "Content-Type: application/json" --data-binary "@$bodyf"); fi
  err="$(mktemp)"
  # Ctrl-C or kill: the temp files (a body can hold an environment value) go too, then the signal's exit status.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  # (single quotes: the handler runs inside this function, where the locals are still set)
  trap 'rm -f "$err" "$bodyf"; exit 130' INT
  trap 'rm -f "$err" "$bodyf"; exit 143' TERM
  local hdr own="" w
  hdr="${COOLIFY_HEADERS:-}"; [ -n "$hdr" ] || { hdr="$(mktemp)"; own=1; }
  args+=(-D "$hdr")
  for try in 1 2 3; do
    out="$(printf 'header = "Authorization: Bearer %s"\n' "$key" | curl "${args[@]}" -w '\n%{http_code}' "$base/api/v1$path" 2>"$err")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    # Only reads are repeated: a POST that timed out may have queued a build already.
    case "$code" in
      429) w="$(! declare -F http_retry_after >/dev/null || http_retry_after "$hdr" 2>/dev/null)" || w=""
           # Retry-After is waited out up to 60 s; a longer one is reported at once.
           [ "$try" -lt 3 ] && [ "${w:-0}" -le 60 ] && { sleep "${w:-$((try * 3))}"; continue; } ;;
      5*|000) [ "$method" = GET ] && [ "$try" -lt 3 ] && { sleep $((try * 2 + RANDOM % 3)); continue; } ;;
    esac
    break
  done
  [ "$code" != 000 ] || out="$(tail -n 1 "$err")"
  [ -z "$own" ] || rm -f "$hdr"
  rm -f "$err" ${bodyf:+"$bodyf"}
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  if [[ "$code" != 2* ]]; then
    local hint="" fix="deploys coolify set-key" msg
    [ -n "${COOLIFY_TOKEN:-}" ] && fix="check COOLIFY_TOKEN in the environment"
    msg="$(printf '%s' "$out" | jq -r '.message // .error // empty' 2>/dev/null)" || msg=""
    # Not JSON (curl's own error, a proxy's HTML page): its first 200 characters, on one line.
    [ -n "$msg" ] || msg="$(printf '%s' "$out" | tr '\n\r\t' '   ' | cut -c1-200)"
    case "$code" in
      000) hint=" (no answer from $base: network, timeout or certificate)";;
      401) hint=" (the Coolify token is wrong or expired: $fix)";;
      403) case "$msg" in
             *"API is disabled"*) hint=" (turn on API access in Coolify: Settings > Advanced)";;
             *) hint=" (the token lacks a permission for this)";;
           esac;;
      404) hint=" (not found: deleted, or an older Coolify?)";;
      422) hint=" (Coolify refused it)";;
      429) hint=" (rate limit or deploy queue full: try again in a minute)";;
      5*) hint=" (Coolify had a problem: try again later)";;
    esac
    echo "Coolify $method ${path%%\?*} -> HTTP $code$hint${msg:+: $msg}" >&2
    return 1
  fi
  printf '%s' "$out"
}

coolify_apps() { coolify_call GET /applications; }

# An application by uuid or name. Names are not unique in Coolify (one per project/environment).
coolify_id_of() {
  local n="$1" ids
  ids="$(coolify_apps | jq -r --arg n "$n" '.[] | select(.uuid==$n or .name==$n) | .uuid')" || return 2
  [ -n "$ids" ] || { echo "No Coolify application named \"$n\". See: deploys coolify list" >&2; return 1; }
  [ "$(printf '%s\n' "$ids" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Coolify applications are named \"$n\"; use the uuid: $(printf '%s' "$ids" | tr '\n' ' ')" >&2; return 1; }
  echo "$ids"
}

# jq definitions shared by the readers below. $base is the instance URL.
# shellcheck disable=SC2016
COOLIFY_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif . == "queued" then "queued"
    elif . == "finished" then "ready"
    elif . == "failed" then "failed"
    elif test("^cancel") then "canceled"
    elif . == "in_progress" then "building"
    else null end;
  # owner/repo for GitHub (the GitHub App stores it short), null for other hosts and image apps.
  def repo_of: (.git_repository // "") as $r
    | if (.build_pack // "") == "dockerimage" or $r == "" then null
      elif ($r | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")) then $r
      elif ($r | test("github\\.com[:/]")) then ($r | sub("^.*github\\.com[:/]";"") | sub("\\.git$";"") | sub("/$";""))
      else null end;
  # Only apps that build from git react to a push; an image app has nothing to auto-deploy.
  def git_based: ((.git_repository // "") != "") and ((.build_pack // "") != "dockerimage");
  def domains: (.fqdn // "") | split(",") | map(gsub("^\\s+|\\s+$";"")) | map(select(. != ""));
  def app_url: (domains[0] // null) | if . == null then null elif test("^https?://") then . else "https://" + . end;
  def dash($p): if $p then $base + $p else null end;
  # The application page: a deployment path without its /deployment/<uuid> tail.
  def app_dash: (.deployment_url // null) | if . then dash(sub("/deployment/[^/]+$";"")) else null end;
  def prod: map(select((.pull_request_id // 0) == 0));
  def deploy_out: {id:.deployment_uuid, state:.status, phase:(.status | phase), url:null,
    dashboardUrl:dash(.deployment_url // null),
    sha:((.commit // null) | if . == "HEAD" then null else . end),
    msg:((.commit_message // null) | if . then split("\n")[0] else null end),
    createdAt:(.created_at | t), rollback:(.rollback // false)};
'

# ---------- the contract ----------

# Compact (jq -c): deploys greps it (meta_flag, meta_str, key_of). Contract fields: id, label,
# noun, defaultOn, keyEnv (an array), keychain, caps (docs/PROVIDERS.md). Off by default.
coolify_meta() {
  # printf, not jq: deploys reads it without jq (doctor, meta_str, key_of).
  printf '{"id":"coolify","label":"Coolify","noun":"application","deployMeans":"build","defaultOn":false,"keyEnv":["COOLIFY_TOKEN"],"urlEnv":"COOLIFY_URL","keychain":"%s","runtimeLogs":true,"onDryRun":true,"caps":{"off":true,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":false}}\n' "$COOLIFY_KEYCHAIN"
}

# Usable without asking anyone: tools there, an instance and a token found (not checked against Coolify).
coolify_ready() {
  command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 \
    && coolify_base >/dev/null 2>&1 && coolify_key >/dev/null 2>&1
}

coolify_has() { coolify_id_of "$1" 2>/dev/null; }

# coolify_deployments <uuid>: {deployments} newest first. PR previews count against take=50, so further
# pages are read until production has two finished deploys, the history ends, or 5 pages are read.
coolify_deployments() {
  local all='[]' page skip=0
  while :; do
    if [ "$skip" = 0 ]; then page="$(coolify_call GET "/deployments/applications/$1?take=50")" || return 1
    else page="$(coolify_call GET "/deployments/applications/$1?skip=$skip&take=50")" || return 1; fi
    page="$(printf '%s' "$page" | jq -c 'if type == "object" then .deployments // [] else error("no list") end' 2>/dev/null)" \
      || { echo "Coolify answered without a deployment list" >&2; return 1; }
    all="$(printf '%s\n%s\n' "$all" "$page" | jq -sc 'add')"
    skip=$((skip + 50))
    [ "$skip" -lt 250 ] && [ "$(printf '%s' "$page" | jq length)" -ge 50 ] \
      && [ "$(printf '%s' "$all" | jq '[.[] | select((.pull_request_id // 0) == 0 and .status == "finished")] | length')" -lt 2 ] || break
  done
  printf '%s' "$all" | jq -c '{deployments:.}'
}

# One app read in full with its deployments as {..app, _d:{deployments} | {fetchError}}, for
# coolify_json. <apps> is the list, for the app's name when it cannot be read.
coolify_app_full() {
  local uuid="$1" apps="$2" one d
  if one="$(coolify_call GET "/applications/$uuid" 2>&1)"; then
    if d="$(coolify_deployments "$uuid" 2>&1)"; then
      :
    else
      d="$(jq -nc --arg e "$d" '{fetchError:$e}')"
    fi
    one="$(echo "$one" | jq -c --argjson d "$d" 'if type == "object" then . + {_d:$d} else error("no app") end' 2>/dev/null)" \
      || one="$(echo "$apps" | jq -c --arg u "$uuid" '.[] | select(.uuid==$u) | . + {_d:{fetchError:"Coolify answered without the application"}}')"
  else
    one="$(echo "$apps" | jq -c --arg u "$uuid" --arg e "$one" '.[] | select(.uuid==$u) | . + {_d:{fetchError:$e}}')"
  fi
  printf '%s\n' "$one"
}

coolify_json() {
  local apps base out uuid tmpd n=0 _COOLIFY_KEY pids=()
  base="$(coolify_base)" || die "Coolify: no instance configured"
  apps="$(coolify_apps)" || die "Could not list Coolify applications"
  # Checked here: a jq error inside the < <(...) below is swallowed and would read as "no apps".
  echo "$apps" | jq -e 'type == "array"' >/dev/null 2>&1 \
    || die "Coolify answered without an application list: $(printf '%s' "$apps" | head -c 200)"
  # The list has no settings (auto-deploy lives there), so each app is read once more: eight at
  # a time (one after another took seconds for many apps), a file each, read once at the end.
  _COOLIFY_KEY="$(coolify_key)" || die "Could not list Coolify applications"
  par_tmp tmpd
  local lim; lim="$(parallel_limit 8)"   # once, not per app
  while IFS= read -r uuid; do
    [ -n "$uuid" ] || continue
    n=$((n + 1))
    ( coolify_app_full "$uuid" "$apps" > "$tmpd/$n.json" ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(echo "$apps" | jq -r '.[].uuid')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  # (no file at all is an empty list; an answer jq cannot read is an error, not "no deploys")
  out="$({ cat "$tmpd"/*.json 2>/dev/null || true; } | jq -s '.')" || { par_tmp_rm "$tmpd"; die "Coolify: could not read the answers"; }
  par_tmp_rm "$tmpd"
  echo "$out" | jq --arg base "$base" "$COOLIFY_JQ"'
    [ .[] | ((._d.deployments // []) | prod) as $ds
      | ($ds[0] // {}) as $new
      | ([$ds[] | select(.status == "finished")][0] // {}) as $live
      | {name, id:.uuid,
         auto:(git_based and (.settings.is_auto_deploy_enabled != false)),
         paused:((.status // "") | test("^exited")),
         deployable:(repo_of != null),
         repo:repo_of, ref:(if (.build_pack // "") == "dockerimage" then null else (.git_branch // null) end),
         domain:((domains[0] // null) | if . then sub("^https?://";"") | sub("/.*$";"") else null end),
         url:app_url,
         dashboardUrl:(($ds[0] // {}) | app_dash),
         lastAt:($new.created_at | t), lastState:($new.status // null), liveAt:(($live.finished_at // $live.created_at) | t),
         lastSha:(($live.commit // null) | if . == "HEAD" then null else . end),
         lastMsg:(($live.commit_message // null) | if . then split("\n")[0] else null end),
         fetchError:(._d.fetchError // null), phase:($new.status // null | phase),
         latestId:($new.deployment_uuid // null), latestSha:(($new.commit // null) | if . == "HEAD" then null else . end)} ]
    | sort_by((.name // "") | ascii_downcase)'
}

# coolify_off <app> [--previews]: Auto Deploy off. --previews also stops PR preview builds.
# The values before are remembered (the first time only), for coolify_on.
coolify_off() {
  # --all (docs/PROVIDERS.md): every application, one by one. One that fails does not stop the rest;
  # they are counted and the exit code says so. The list first, on its own: a failed read stops here.
  if [ "${1:-}" = --all ]; then
    local _names _n _bad=0
    _names="$(coolify_apps | jq -r '.[] | .uuid // empty')" || die "Coolify: could not list the applications"
    while IFS= read -r _n; do
      [ -n "$_n" ] || continue
      ( coolify_off_one "$_n" ) || _bad=$((_bad + 1))
    done <<< "$_names"
    [ "$_bad" = 0 ] || die "$_bad Coolify application$([ "$_bad" = 1 ] || echo s) could not be switched off (see above); the others are done"
    echo "Done. No Coolify application deploys on push any more."
    return 0
  fi
  coolify_off_one "$@"
}

coolify_off_one() {
  local app="$1" previews="${2:-}" id info auto prev body after
  id="$(coolify_id_of "$app")" || die "Coolify application $app not found"
  info="$(coolify_call GET "/applications/$id")" || die "Coolify: could not read $app"
  auto="$(echo "$info" | jq '.settings.is_auto_deploy_enabled != false')"
  prev="$(echo "$info" | jq '.settings.is_preview_deployments_enabled // false')"
  body='{"is_auto_deploy_enabled":false}'
  [ "$previews" = --previews ] && body='{"is_auto_deploy_enabled":false,"is_preview_deployments_enabled":false}'
  if [ "$auto" = false ] && { [ "$previews" != --previews ] || [ "$prev" = false ]; }; then
    echo "Coolify: $app already does not deploy on push."
  else
    coolify_call PATCH "/applications/$id" "$body" >/dev/null || die "Coolify: could not turn off auto-deploy for $app"
    # Read back: an older Coolify that ignores the field must not look like a success.
    after="$(coolify_call GET "/applications/$id")" || die "Coolify: could not read $app back"
    [ "$(echo "$after" | jq '.settings.is_auto_deploy_enabled != false')" = false ] \
      || die "Coolify accepted the change but $app still has Auto Deploy on (Coolify too old?)"
    echo "Coolify: $app no longer deploys on push. Deploy with: deploys coolify deploy $app"
  fi
  # Written down only now, after the read-back: a failed PATCH must not leave a record that makes
  # coolify_on later "put back" a change that never happened.
  coolify_off_edit --arg id "$id" --argjson a "$auto" --argjson p "$prev" \
    '.[$id] = ({auto:$a, previews:$p, offAt:(now|floor)} + (.[$id] // {}))' \
    || die "Coolify: $app is off, but coolify-off.json could not be written (is it valid JSON?); a later \`on\` will not know the old values"
  if [ "$previews" != --previews ] && [ "$prev" = true ]; then
    echo "Note: PR preview deployments are on for $app and still build on every push to a pull request. To stop them too: deploys coolify autodeploy-off $app --previews"
  fi
}

# coolify_on <app>: put back what coolify_off found (not part of the contract).
# shellcheck source=../lib/onmany.sh
declare -F on_many >/dev/null || [ ! -f "${BASH_SOURCE[0]%/*}/../lib/onmany.sh" ] || . "${BASH_SOURCE[0]%/*}/../lib/onmany.sh"
coolify_on() { on_many coolify "Coolify" coolify_on_one "$(jq -r 'keys[]' "$(coolify_off_file)" 2>/dev/null)" "$@"; }
coolify_on_one() {
  local app="$1" id rec body note=""
  id="$(coolify_id_of "$app")" || die "Coolify application $app not found"
  rec="$(jq -c --arg id "$id" '.[$id] // empty' "$(coolify_off_file)")"
  [ -n "$rec" ] || { rec='{"auto":true,"previews":null}'; note=" (nothing was remembered from an off)"; }
  body="$(echo "$rec" | jq -c '{is_auto_deploy_enabled:.auto} + (if .previews == true then {is_preview_deployments_enabled:true} else {} end)')"
  coolify_call PATCH "/applications/$id" "$body" >/dev/null || die "Coolify: could not change $app"
  coolify_off_edit --arg id "$id" 'del(.[$id])' || echo "Coolify: coolify-off.json could not be updated" >&2
  echo "Coolify: $app is back to auto-deploy $(echo "$rec" | jq -r 'if .auto then "on" else "off" end')$note."
}

# Put an application's git_commit_sha back after a pinned deploy; says so when that fails.
coolify_unpin() {  # coolify_unpin <id> <value before> <pinned sha> [<name>]
  if coolify_call PATCH "/applications/$1" "$(jq -nc --arg s "$2" '{git_commit_sha:$s}')" >/dev/null; then
    coolify_pins_edit --arg id "$1" 'del(.[$id])' 2>/dev/null || true
  else
    echo "Warning: the Coolify application ${4:-$1} is still pinned to $3. Set its Git commit back to $2 (Configuration > Source), or run: deploys coolify unpin" >&2
  fi
}

# deploys coolify unpin [<application>]: put back the commit of every application a --sha deploy left pinned
# (the record is written before the pin, so a killed deploy is found here).
coolify_cli_unpin() {
  local want="${1:-}" id rec app before sha n=0 failed=0
  for id in $(jq -r 'keys[]' "$(coolify_pins_file)" 2>/dev/null); do
    case "$id" in *[!A-Za-z0-9_-]*) continue ;; esac
    rec="$(jq -c --arg id "$id" '.[$id]' "$(coolify_pins_file)")"
    app="$(printf '%s' "$rec" | jq -r '.app // empty')"; before="$(printf '%s' "$rec" | jq -r '.before // "HEAD"')"; sha="$(printf '%s' "$rec" | jq -r '.sha // empty')"
    [ -z "$want" ] || [ "$want" = "$app" ] || [ "$want" = "$id" ] || continue
    coolify_unpin "$id" "$before" "$sha" "${app:-$id}"
    jq -e --arg id "$id" 'has($id) | not' "$(coolify_pins_file)" >/dev/null 2>&1 && { echo "Coolify: ${app:-$id} is back on ${before}."; n=$((n + 1)); } || failed=$((failed + 1))
  done
  [ "$n" -gt 0 ] || [ -n "$(jq -r 'keys[]' "$(coolify_pins_file)" 2>/dev/null)" ] || echo "Coolify: no application is left pinned."
  [ "$failed" = 0 ] || { echo "Coolify: $failed application(s) are still pinned." >&2; return 1; }
}

# coolify_deploy_json <app> [preview] [sha]
# A sha: Coolify's /deploy has no commit field, but a deployment takes the application's
# git_commit_sha when it is queued. So: pin the sha, queue, put the old value back.
# The commit an app builds put back after a --sha deploy: <uuid> <pinned before> <app> <sha>.

coolify_deploy_json() {
  local app="$1" sha="" force="" id info pinned="" out did lock="" one base rc saved_traps
  shift || true
  # The caller's own INT/TERM/HUP traps: put back after ours, never wiped.
  saved_traps="$(trap -p INT TERM HUP)"
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Coolify cannot deploy a preview from here (preview deploys need a pull request)" ;;
      --sha) sha="${2:-}"; [ -n "$sha" ] || die "Usage: deploy-json <application> --sha <commit>"; shift ;;
      --no-cache) force="&force=true" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <application> [--sha <commit>] [--no-cache]" ;;
    esac; shift
  done
  if [ -n "$sha" ]; then
    [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "Coolify: \"$sha\" is not a commit sha"
  fi
  id="$(coolify_id_of "$app")" || die "Coolify application $app not found"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "coolify-$id")" || exit 1; fi
  if [ -n "$sha" ]; then
    info="$(coolify_call GET "/applications/$id")" || { rm -f "$lock"; die "Coolify: could not read $app"; }
    [ "$(echo "$info" | jq -r '.build_pack // ""')" != dockerimage ] && [ "$(echo "$info" | jq -r '.git_repository // ""')" != "" ] \
      || { rm -f "$lock"; die "Coolify: $app does not build from git; --sha does not apply"; }
    pinned="$(echo "$info" | jq -r '.git_commit_sha // "HEAD" | if . == "" then "HEAD" else . end')"
    # A pin left by an earlier run: the value to go back to is the one from before that run.
    local b0; b0="$(jq -r --arg id "$id" '.[$id].before // empty' "$(coolify_pins_file)" 2>/dev/null)" || b0=""
    [ -z "$b0" ] || pinned="$b0"
    # Interrupted between pin and unpin: put the commit back before going, or every later push
    # would build the pinned one.
    trap 'coolify_unpin "$id" "$pinned" "$sha" "$app"; rm -f "$lock"; eval "trap - INT TERM HUP; $saved_traps"; exit 130' INT TERM HUP
    # Written down first: a kill -9 or a power cut before the commit is put back leaves this record for `coolify unpin`.
    coolify_pins_edit --arg id "$id" --arg b "$pinned" --arg s "$sha" --arg a "$app" '.[$id] = {app:$a, before:$b, sha:$s, at:(now|floor)}' 2>/dev/null || true
    coolify_call PATCH "/applications/$id" "$(jq -nc --arg s "$sha" '{git_commit_sha:$s}')" >/dev/null \
      || { eval "trap - INT TERM HUP; $saved_traps"; rm -f "$lock"; die "Coolify: could not pin $app to $sha"; }
  fi
  # From the pin to its undoing, Ctrl-C or a kill must not leave the app pinned for good (every
  # later auto-deploy would build that commit): the trap puts the old value back first. No EXIT
  # trap: the call below runs in a subshell, so a failure there cannot end this one early, and an
  # EXIT trap would replace one the caller has.
  if [ -n "$pinned" ]; then
    # Single quotes: the values are read when it fires (this function is still running then), never pasted into
    # the trap text, where a quote in a value read from the API would become code.
    trap 'coolify_unpin "$id" "$pinned" "$sha" "$app"; rm -f "$lock"; eval "trap - INT TERM HUP; $saved_traps"; exit 130' INT TERM HUP
  fi
  # `|| rc=$?`, not `; rc=$?`: under set -e a failed POST would end the script before the unpin.
  rc=0; out="$(coolify_call POST "/deploy?uuid=$id$force" 2>&1)" || rc=$?
  did=""
  # `|| did=""`: an answer that is not JSON must not end the script (set -e) before the unpin below.
  [ "$rc" != 0 ] || did="$(echo "$out" | jq -r '[.deployments[]? | select(.deployment_uuid != null)][0].deployment_uuid // empty' 2>/dev/null)" || did=""
  # The worker reads the application's git_commit_sha when the job STARTS, not when it is queued:
  # unpinning right after the POST could build the newest commit. Keep the pin until the
  # deployment has left "queued". Still queued after COOLIFY_PIN_WAIT seconds: the pin stays.
  if [ -n "$pinned" ] && [ -n "$did" ]; then
    local waited=0 st=queued
    while [ "$waited" -lt "${COOLIFY_PIN_WAIT:-60}" ]; do
      st="$(coolify_call GET "/deployments/$did" 2>/dev/null | jq -r '.status // "queued"' 2>/dev/null)" || st=queued
      [ "${st:-queued}" != queued ] && break
      sleep 2; waited=$((waited + 2))
    done
    if [ "${st:-queued}" = queued ]; then
      eval "trap - INT TERM HUP; $saved_traps"; pinned=""
      echo "Warning: the Coolify deployment of $app is still queued after ${COOLIFY_PIN_WAIT:-60}s, so $app stays pinned to $sha. Once it has started: deploys coolify unpin" >&2
    fi
  fi
  # No definite answer: the job may be queued and reads the commit when it starts, so the pin stays.
  if [ "$rc" != 0 ] && [ -n "$(start_note "$out")" ]; then
    eval "trap - INT TERM HUP; $saved_traps"   # the lock stays until it ages out
    die "Coolify: no clear answer for the deploy of $app: $out. It may have started anyway: look at the list before starting another.${pinned:+ $app stays pinned to $sha until you run: deploys coolify unpin}"
  fi
  if [ -n "$pinned" ]; then
    eval "trap - INT TERM HUP; $saved_traps"
    coolify_unpin "$id" "$pinned" "$sha" "$app"
  fi
  [ "$rc" = 0 ] || { rm -f "$lock"; die "Coolify: the deploy of $app was not taken: $out"; }
  if [ -z "$did" ]; then
    rm -f "$lock"
    die "Coolify did not queue $app: $(echo "$out" | jq -r '[.deployments[]?.message, .message] | map(select(. != null)) | first // "no reason given"')"
  fi
  base="$(coolify_base)"
  one="$(coolify_call GET "/deployments/$did" 2>/dev/null)" || one=""
  if [ -n "$one" ]; then
    echo "$one" | jq --arg base "$base" "$COOLIFY_JQ"'deploy_out | {id, url, state, phase, dashboardUrl}'
  else
    jq -n --arg id "$did" '{id:$id, url:null, state:"queued", phase:"queued", dashboardUrl:null}'
  fi
}

# coolify_status_json [<app>] <deployment-uuid>
coolify_status_json() {
  local d="${2:-$1}" out base
  case "$d" in ''|*[!A-Za-z0-9_-]*) die "Coolify: \"$d\" is not a deployment id" ;; esac
  base="$(coolify_base)" || die "Coolify: no instance configured"
  out="$(coolify_call GET "/deployments/$d")" || die "Coolify: could not read deployment $d"
  echo "$out" | jq --arg base "$base" "$COOLIFY_JQ"'deploy_out'
}

# The newest production deployment (not a PR preview).
coolify_latest_json() {
  local id out="" base
  base="$(coolify_base)" || die "Coolify: no instance configured"
  # What watch asks every few seconds is the uuid (24 characters): its deployments are read without listing every
  # application first. Nothing under it (a name of that shape, or no deployment yet): looked up as before.
  if [[ "$1" =~ ^[a-z0-9]{24}$ ]]; then
    out="$(coolify_deployments "$1" 2>/dev/null)" || out=""
    [ -n "$out" ] && printf '%s' "$out" | jq -e '.deployments | length > 0' >/dev/null 2>&1 || out=""
  fi
  if [ -z "$out" ]; then
    id="$(coolify_id_of "$1")" || die "Coolify application $1 not found"
    out="$(coolify_deployments "$id")" || die "Coolify: could not read the deployments of $1"
  fi
  echo "$out" | jq --arg base "$base" "$COOLIFY_JQ"'(.deployments // []) | prod | .[0] // null | if . then deploy_out else null end'
}

# The contract (watch, deploy --wait): deployId<TAB>phase<TAB>state, "none" when there is none.
# The JSON stays in coolify_status_json/_latest_json, and `deploys coolify status|latest` prints it.
COOLIFY_TSV='if . == null then "none\t\tnone" else "\(.id // "none")\t\(.phase // "")\t\(.state // .status // .phase // "?")" end'
# A deploy asked for by id that comes back empty is an error, not "no deploy" (`watch` would stop at "none").
coolify_status() { local j; j="$(coolify_status_json "$@")" || return 1; [ -n "$j" ] || { echo "Coolify: no answer for the deployment" >&2; return 1; }; printf '%s\n' "$j" | jq -r "$COOLIFY_TSV"; }
coolify_latest() { local j; j="$(coolify_latest_json "$@")" || return 1; printf '%s\n' "${j:-null}" | jq -r "$COOLIFY_TSV"; }
coolify_cli_status() { coolify_status_json "$@"; }
coolify_cli_latest() { coolify_latest_json "$@"; }

# coolify_history <app> [n]: the last n deployments, PR previews included, as a table for
# `deploys history`. TRIGGER: rollback, webhook (a push), api, or manual (the dashboard);
# ENV: production or pr-<n>; TOOK from created to updated once the deployment is over.
coolify_history() {
  local n="${2:-20}" id
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  id="$(coolify_id_of "$1")" || die "Coolify application $1 not found"
  coolify_call GET "/deployments/applications/$id?skip=0&take=$n" | jq -r "$COOLIFY_JQ"'
    def when: t | if . then strftime("%Y-%m-%d %H:%M") else null end;
    def took: if (.status | phase) as $p | ($p == "ready" or $p == "failed" or $p == "canceled")
      then (.created_at | t) as $x | (.updated_at | t) as $y | if $x and $y then "\($y - $x)s" else "" end else "" end;
    (.deployments // [])[0:'"$n"'][] | [(.created_at | when), (.status // "?"),
       ((.commit // "") | tostring | if . == "HEAD" then "" else .[0:7] end),
       (if .rollback == true then "rollback" elif .is_webhook == true then "webhook" elif .is_api == true then "api" else "manual" end),
       (if (.pull_request_id // 0) == 0 then "production" else "pr-\(.pull_request_id)" end), took]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tENV\tTOOK\n'; cat) | table
}

# coolify_cancel [<app>] <deployment-uuid>
coolify_cancel() {
  local d="${2:-$1}"
  case "$d" in ''|*[!A-Za-z0-9_-]*) die "Coolify: \"$d\" is not a deployment id" ;; esac
  coolify_call POST "/deployments/$d/cancel" >/dev/null || die "Coolify: could not cancel $d"
  jq -nc --arg d "$d" '{id:$d, state:"cancelled-by-user", phase:"canceled", message:"Coolify: deployment \($d) canceled"}'
}

# Back to the commit before the one that is live: the newest finished production deployment
# older than the live one, with another commit. Coolify allows only such commits (or image tags
# still on the server), and reuses the image when it is still there: then nothing is built.
# coolify_rollback_target <app>: the deployment whose commit a rollback goes back to (reads only), as
# {id, sha, createdAt (epoch s), wasLive, liveId}: the newest finished deployment of another commit than the
# live one. `deploys rollback --dry-run` shows it; coolify_rollback goes back to its commit.
coolify_rollback_target() {
  local id list t
  id="$(coolify_id_of "$1")" || die "Coolify application $1 not found"
  list="$(coolify_deployments "$id")" || die "Coolify: could not read the deployments of $1"
  t="$(echo "$list" | jq -c "$COOLIFY_JQ"'[(.deployments // []) | prod | .[] | select(.status == "finished")] as $f
    | ($f[0] // {}) as $l | ($l.commit // null) as $live
    # after a rollback: search behind the deployment that first built the live commit, not behind the rollback
    | (if $l.rollback == true then ([$f | to_entries[] | select(.value.rollback != true and .value.commit == $live) | .key][0] // ($f | length)) else 0 end) as $o
    | [$f[($o + 1):][] | select(.rollback != true and .commit != $live and .commit != "HEAD" and (.commit // "") != "")][0] // empty
    | {id:(.deployment_uuid // null), sha:.commit, createdAt:(.created_at | t), wasLive:true, liveId:($l.deployment_uuid // null)}')"
  [ -n "$t" ] || die "Coolify: $1 has no earlier finished deployment of another commit to go back to"
  printf '%s\n' "$t"
}

coolify_rollback() {
  local id target images local_img="" out lock=""
  if [ -n "${2:-}" ]; then
    [[ "$2" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "Coolify rolls back to a commit: give its hash, not \"$2\""
    target="$2"
  else target="$(coolify_rollback_target "$1" | jq -r '.sha // empty')"; fi
  [ -n "$target" ] || exit 1
  id="$(coolify_id_of "$1")" || die "Coolify application $1 not found"
  images="$(coolify_call GET "/applications/$id/rollback-images" 2>/dev/null)" || images=""
  [ -n "$images" ] && echo "$images" | jq -e --arg t "$target" '.images[]? | select(.tag == $t)' >/dev/null 2>&1 && local_img=1
  if declare -F start_lock >/dev/null; then lock="$(start_lock "coolify-$id")" || exit 1; fi
  if ! out="$(start_post coolify_call POST "/applications/$id/rollback" "$(jq -nc --arg c "$target" '{commit:$c}')" 2>&1)"; then
    start_unlock "$lock"
    case "$out" in *"HTTP 404"*) die "Coolify: rollback needs Coolify v4.3 or newer ($out)";; esac
    die "Coolify: could not roll $1 back: $out"
  fi
  jq -nc --argjson o "$(printf '%s' "$out" | jq -c 'if type == "object" then . else {} end' 2>/dev/null || echo '{}')" \
    --arg t "$target" --arg a "$1" --arg img "$local_img" \
    '{id:($o.deployment_uuid // null), state:"queued", phase:"queued", commit:$t, imageReused:($img != ""),
      message:"Coolify: \($a) is going back to \($t[0:7])\(if $img != "" then " (image still on the server: no build)" else "" end)"}'
}

# coolify_logs <app> [lines] [--id <deployment>] [--runtime]
# The build log of a deployment (needs the token's read:sensitive permission), or with
# --runtime the running container's log.
coolify_logs() {
  local app="$1" lines=200 d="" runtime="" id out
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --id) [ $# -ge 2 ] || die "--id needs a deploy id"; d="$2"; shift 2 ;;
      --runtime) runtime=1; shift ;;
      # `deploys logs` calls <app> <lines> <deployId>, positional. A typo (--runtme) is an error,
      # not quietly the newest deploy's log.
      -*) die "Unknown option $1. Usage: coolify_logs <app> [lines] [deployId | --id <deploy>] [--runtime]" ;;
      '') shift ;;
      *[!0-9]*) d="$1"; shift ;;
      *) lines="$1"; shift ;;
    esac
  done
  if [ -n "$runtime" ]; then
    id="$(coolify_id_of "$app")" || die "Coolify application $app not found"
    out="$(coolify_call GET "/applications/$id/logs?lines=$lines")" || die "Coolify: could not read the logs of $app"
    echo "$out" | jq -r '.logs // ""'
    return 0
  fi
  if [ -z "$d" ]; then
    d="$(coolify_latest_json "$app" | jq -r '.id // empty')"
    [ -n "$d" ] || die "Coolify: $app has no deployments yet"
  fi
  case "$d" in *[!A-Za-z0-9_-]*) die "Coolify: \"$d\" is not a deployment id" ;; esac
  out="$(coolify_call GET "/deployments/$d")" || die "Coolify: could not read deployment $d"
  echo "$out" | jq -e 'has("logs") and .logs != null' >/dev/null \
    || die "Coolify sent no build log for $d: give the token the read:sensitive permission"
  echo "$out" | jq -r --argjson n "$lines" '.logs | (try fromjson catch [{output:.}])
    | map(select(.hidden != true)) | sort_by(.order // 0)
    | map((if .command then "$ " + .command + "\n" else "" end) + (.output // "")) | join("\n")
    | split("\n") | .[-$n:] | .[]'
}

# coolify_url <app> [--dashboard]
coolify_url() {
  local id info base
  base="$(coolify_base)" || die "Coolify: no instance configured"
  id="$(coolify_id_of "$1")" || die "Coolify application $1 not found"
  if [ "${2:-}" = --dashboard ]; then
    info="$(coolify_call GET "/deployments/applications/$id?take=1" 2>/dev/null)" || info='{}'
    info="$(echo "$info" | jq -r --arg base "$base" "$COOLIFY_JQ"'(.deployments // [])[0] // {} | app_dash // empty')"
    echo "${info:-$base}"
  else
    coolify_apps | jq -r --arg u "$id" "$COOLIFY_JQ"'.[] | select(.uuid == $u) | app_url // empty'
  fi
}

# coolify_set_url <url> [--allow-http] [--cacert <file>]: write the instance to coolify.json, after Coolify answered
# /health there. Plain http to another machine is kept only with --allow-http (the token would
# travel unencrypted); localhost needs no flag.
coolify_set_url() {
  local u="${1:-}" f d tmp allow=false ca="" usage="Usage: deploys coolify set-url https://coolify.example.com [--allow-http] [--cacert <file>]"
  [ -n "$u" ] || die "$usage"
  shift
  while [ $# -gt 0 ]; do case "$1" in
    --allow-http) allow=true ;;
    # Kept as an absolute path: a scheduled job starts in another folder.
    --cacert) [ -f "${2:-}" ] && [ -r "${2:-}" ] || die "--cacert takes a CA file that can be read"
              ca="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; shift ;;
    *) die "$usage" ;;
  esac; shift; done
  u="$(COOLIFY_URL="$u" coolify_base)" || die "That is not a URL"
  if [ "$allow" = false ] && ! coolify_http_ok "$u"; then
    die "$u is plain http: the token would cross the network unencrypted. Use https, or on purpose: deploys coolify set-url $u --allow-http"
  fi
  local use="$ca"; [ -n "$use" ] || use="$(coolify_cacert "$u")" || exit 1
  curl -sSf --connect-timeout 10 --max-time 20 ${use:+--cacert "$use"} "$u/api/health" >/dev/null 2>&1 \
    || die "No Coolify answered at $u/api/health; nothing was saved"
  d="$(coolify_config_dir)"; f="$d/coolify.json"; mkdir -p "$d"
  [ -s "$f" ] || echo '{}' > "$f"
  # The allowance belongs to one address: a new one starts without it.
  tmp="$(mktemp "$f.XXXXXX")"
  jq --arg u "$u" --argjson a "$allow" --arg ca "$ca" \
    '(if $a then .allowHttp = true elif ((.url // "") != $u) then del(.allowHttp) else . end)
     | (if $ca != "" then .cacert = $ca elif ((.url // "") != $u) then del(.cacert) else . end) | .url = $u' "$f" > "$tmp" 2>/dev/null \
    || { rm -f "$tmp"; die "$f is not valid JSON; nothing was saved. Fix or move it, then set the URL again."; }
  mv "$tmp" "$f"
  if [ "$allow" = true ]; then echo "Coolify instance set to $u (plain http allowed)"; else echo "Coolify instance set to $u"; fi
}
# What `deploys providers enable coolify` says comes next while it is not set up.
coolify_setup_hint() {
  if coolify_base >/dev/null 2>&1; then echo "pbpaste | deploys coolify set-key   (or set COOLIFY_TOKEN)"
  else echo "deploys coolify set-url https://coolify.example.com, then: pbpaste | deploys coolify set-key"; fi
}
# `deploys coolify set-url <url> [--allow-http] [--cacert <file>]` (deploys finds <p>_cli_*).
coolify_cli_set_url() { coolify_set_url "$@"; }

# The token on stdin. Tried against the instance first, saved only when Coolify takes it.
coolify_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  # A key copied with a CR (Windows) or spaces around it: trimmed; spaces, quotes or a backslash inside are refused.
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys coolify set-key"
  key_shape_ok "$key" || die "That does not look like a Coolify token"
  coolify_base >/dev/null || die "Set the instance first: deploys coolify set-url https://coolify.example.com"
  ( COOLIFY_TOKEN="$key"; key_of() { printf '%s' "$COOLIFY_TOKEN"; }; coolify_call GET /applications >/dev/null ) \
    || die "Coolify did not accept that token; nothing was saved"
  # On stdin to `security -i`, so the token is never an argument anyone can see.
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$COOLIFY_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Coolify token saved and working."
}

coolify_doctor() {
  local src="missing" ok=false err="" n=null base="" usrc="missing" ver="" e h rl=null
  if [ -n "${COOLIFY_URL:-}" ]; then usrc="env"
  elif [ -f "$(coolify_config_dir)/coolify.json" ] && jq -e '.url' "$(coolify_config_dir)/coolify.json" >/dev/null 2>&1; then usrc="file"; fi
  base="$(coolify_base 2>/dev/null)" || base=""
  if [ -n "${COOLIFY_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${COOLIFY_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$COOLIFY_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ -n "$base" ] && [ "$src" != missing ]; then
    e="$(mktemp)"; h="$(mktemp)"
    if n="$(COOLIFY_HEADERS="$h" coolify_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true
      ver="$(coolify_call GET /version 2>/dev/null | tr -d '"' | head -c 40)" || ver=""
    else n=null; err="$(tail -n 1 "$e")"; fi
    rl="$(coolify_ratelimit "$h")"; rm -f "$e" "$h"
  fi
  local pins; pins="$(jq -c '[.[] | .app // empty]' "$(coolify_pins_file)" 2>/dev/null)" || pins='[]'
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    --arg base "$base" --arg usrc "$usrc" --arg ver "$ver" --argjson rl "${rl:-null}" --argjson pins "${pins:-[]}" \
    '{provider:"coolify", pinnedOpen:$pins, url:(if $base == "" then null else $base end), urlSource:$usrc,
      https:($base | startswith("https://")), key:$src, tokenOk:$ok,
      error:(if $err == "" then null else $err end), version:(if $ver == "" then null else $ver end), apps:$n,
      expiresAt:null, rateLimit:$rl}'
}
