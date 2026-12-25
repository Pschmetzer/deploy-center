#!/bin/bash
# providers/cloudflare.sh: Cloudflare Pages for `deploys`. Opt-in, not a default provider.
#
# Contract (see the A1 change, "deploys: providers as files"): cloudflare_meta, _ready, _json,
# _has, _off, _deploy_json, _status, _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor.
# Extra commands that are Cloudflare's own (on, selftest, account) go through cloudflare_cmd.
#
# Sourced by `deploys`, or run on its own while the dispatcher does not route here yet:
#   bash providers/cloudflare.sh <command> [args]     (see cloudflare_cmd for the list)
#
# Access: an API token with "Cloudflare Pages: Edit", from CLOUDFLARE_API_TOKEN or the keychain
# item deploy-center-cloudflare (`deploys cloudflare set-key`, reads stdin). Never printed.
# Account: CLOUDFLARE_ACCOUNT_ID, then accountId in $CONFIG_DIR/cloudflare.json, then the one
# account the token sees (remembered once found).
#
# The open question: does POST /deployments build while production_deployments_enabled=false?
# Cloudflare does not document it. Until `deploys cloudflare selftest <project> --yes` has shown
# a build start, production projects with push-deploys off are not "deployable", doctor says
# "unverified", and deploy refuses. --toggle (or DEPLOYS_CLOUDFLARE_TOGGLE=1) is the opt-in
# fallback: turn push-deploys on for a moment, start the build, turn them off again. A push that
# lands in those seconds is built too: that is the race window (docs/providers/cloudflare.md).

CLOUDFLARE_API="${CLOUDFLARE_API_BASE:-https://api.cloudflare.com/client/v4}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$CLOUDFLARE_API" in https://*) ;; *) echo "Cloudflare: CLOUDFLARE_API_BASE must be an https:// address; it is not used" >&2; CLOUDFLARE_API="https://refused.invalid" ;; esac
CLOUDFLARE_KEYCHAIN="deploy-center-cloudflare${KC_SUFFIX:-}"
CONFIG_DIR="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"
CLOUDFLARE_STATE="$CONFIG_DIR/cloudflare.json"
USER="${USER:-$(id -un)}"

# What `deploys` defines (PRV-131). These stand in only when this file is sourced on its own
# (the provider tests do that); under `deploys` its own die, mtime and start_lock are used.
_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# has_call (lib/http.sh) for cloudflare_has on its own; only the helpers: without deploys its own call stays.
# shellcheck source=../lib/http.sh
declare -F has_call >/dev/null || { _cf_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_cf_h" ] || { . "$_cf_h"; unset -f http_call; }; unset _cf_h; }
# GNU first: on Linux `stat -f` means the file system and "succeeds" with the wrong answer.
# file_lock / file_unlock come from deploys; run alone, this stand-in does the same (noclobber lock file).
# A second start of the same project within a minute is refused (as in `deploys`).
declare -F start_lock >/dev/null || start_lock() {
  local d="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/locks" f; mkdir -p "$d"; f="$d/$(echo "$1" | tr '/ ' '__')"
  if [ -f "$f" ] && [ $(( $(date +%s) - $(mtime "$f") )) -ge 60 ]; then rm -f "$f"; fi
  ( set -C; : > "$f" ) 2>/dev/null || die "$1 is being started already (wait a minute)"
  echo "$f"
}

# ---------- state: account id, remembered settings, the self-test ----------

# Not a JSON object (cut off, edited by hand): every jq on it would fail with a riddle. Kept as .bak
# (it holds what `off` remembered) and started again, as Netlify does with its hooks file.
cf_state() {
  if [ -s "$CLOUDFLARE_STATE" ] && ! jq -e 'type == "object"' "$CLOUDFLARE_STATE" >/dev/null 2>&1; then
    mv -f "$CLOUDFLARE_STATE" "$CLOUDFLARE_STATE.bak" 2>/dev/null && chmod 600 "$CLOUDFLARE_STATE.bak" \
      && echo "Cloudflare: $CLOUDFLARE_STATE was not readable; kept as $CLOUDFLARE_STATE.bak and started again. The account id and what autodeploy-off remembered are in the .bak." >&2
  fi
  [ -s "$CLOUDFLARE_STATE" ] && cat "$CLOUDFLARE_STATE" || echo '{}'
}
# cf_state_set <jq filter> [jq args...]: change the state file in one step.
cf_state_set() {
  local f="$1" tmp; shift
  mkdir -p "$CONFIG_DIR"; tmp="$(umask 077; mktemp "$CLOUDFLARE_STATE.XXXXXX")"
  # file_lock (a lock file made with noclobber, taken over after a minute): two runs at once must
  # not lose each other's change. A mkdir lock does not hold on the Rust coreutils of Ubuntu 26.04.
  file_lock "$CLOUDFLARE_STATE" 60 || { rm -f "$tmp"; die "$CLOUDFLARE_STATE is locked by another run"; }
  cf_state | jq "$@" "$f" > "$tmp" && mv "$tmp" "$CLOUDFLARE_STATE" || { rm -f "$tmp"; file_unlock "$CLOUDFLARE_STATE"; die "Could not write $CLOUDFLARE_STATE"; }
  file_unlock "$CLOUDFLARE_STATE"
}

# The self-tests per project, younger than DEPLOYS_CLOUDFLARE_SELFTEST_TTL seconds (30 days): a
# test of project A proves nothing for B (another Git provider, plan or account), and Cloudflare
# may change. An older record (only .selftest, from before) counts for the project it names.
cf_selftests() {
  cf_state | jq -c --argjson ttl "${DEPLOYS_CLOUDFLARE_SELFTEST_TTL:-2592000}" '
    ((.selftests // {}) + (if (.selftest.project // null) != null and ((.selftests // {})[.selftest.project] == null)
                          then {(.selftest.project): .selftest} else {} end))
    | with_entries(select((now - (.value.at // 0)) < $ttl))'
}
# cf_verified <project>: "verified", "failed" (a self-test saw the build skipped) or "unverified"
# (none ran for it, or too long ago).
cf_verified() { cf_selftests | jq -r --arg p "${1:?project}" '.[$p].result // "unverified"'; }
cf_toggle_on() { [ "${DEPLOYS_CLOUDFLARE_TOGGLE:-}" = 1 ]; }

# ---------- access ----------

# The token: the environment first, then the keychain. key_of from `deploys` when it has one.
cloudflare_key() {
  # key_of reads CLOUDFLARE_API_TOKEN first and refuses a quote or line break in it (the key goes
  # into a line of curl's config, where such a character would add a directive). On its own (no
  # deploys loaded) the same check is done here.
  if declare -F key_of >/dev/null; then key_of cloudflare && return
    [ -z "${CLOUDFLARE_API_TOKEN:-}" ] || return 1
  elif [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then
    case "$CLOUDFLARE_API_TOKEN" in *[\"\\]*|*$'\n'*|*$'\r'*) die "CLOUDFLARE_API_TOKEN has a character that cannot be in a key (quote, backslash or line break).";; esac
    printf '%s' "$CLOUDFLARE_API_TOKEN"; return
  fi
  security find-generic-password -a "$USER" -s "$CLOUDFLARE_KEYCHAIN" -w 2>/dev/null \
    || die "No Cloudflare API token. Create one (template \"Edit Cloudflare Pages\" or permission Pages: Edit) at dash.cloudflare.com > My Profile > API Tokens, then: deploys cloudflare set-key"
}
cf_key_source() {
  if [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then echo environment
  elif [ -n "${CLOUDFLARE_API_TOKEN_CMD:-}" ]; then echo command
  elif security find-generic-password -a "$USER" -s "$CLOUDFLARE_KEYCHAIN" -w >/dev/null 2>&1; then echo keychain
  else echo none; fi
}

# FEA-078: {"remaining":r,"resetAt":now+t} from the Ratelimit header ("default";r=50;t=30: r
# requests left, t seconds to the next window), null without one. Without jq.
cf_ratelimit() {
  tr -d '\r' < "$1" 2>/dev/null | awk -F': *' -v now="$(date +%s)" '
    tolower($1) == "ratelimit" { if (match($2, /r=[0-9]+/)) r = substr($2, RSTART + 2, RLENGTH - 2)
                                 if (match($2, /t=[0-9]+/)) t = substr($2, RSTART + 2, RLENGTH - 2) }
    END { if (r == "") print "null"; else printf "{\"remaining\":%s,\"resetAt\":%s}\n", r, (t == "" ? "null" : now + t) }'
}

# cf_call METHOD PATH [json body | -F|--form-string field=value ...]: the API, `result` on success.
# The token goes to curl on stdin, never into the process list. Reads are retried on 429/5xx.
cf_call() {
  local method="$1" path="$2" key out code try err; shift 2
  key="$(cloudflare_key)" || exit 1
  # PRV-130: deploys' shared http_call (lib/http.sh) for JSON calls when deploys has it; a form
  # (-F/--form-string) and this file run on its own take the code below. Its die ends the
  # command, as cf_call's own does; .success and .result are read the same way after it.
  if [ -z "${CLOUDFLARE_HEADERS:-}" ] && declare -F http_call >/dev/null && [ "${1:-}" != -F ] && [ "${1:-}" != --form-string ]; then
    # shellcheck disable=SC2034  # read by http_call
    local HTTP_AUTH="Authorization: Bearer $key" HTTP_FIX="deploys cloudflare set-key; the token needs ${CF_NEEDS:-Pages: Edit}"
    # shellcheck disable=SC2034  # read by http_call
    [ -z "${CLOUDFLARE_API_TOKEN:-}" ] || HTTP_FIX="check CLOUDFLARE_API_TOKEN in the environment; it needs ${CF_NEEDS:-Pages: Edit}"
    out="$( ( http_call Cloudflare "$method" "$CLOUDFLARE_API$path" "${1:-}" ) )" || exit 1
    if [ "$(printf '%s' "$out" | jq -r '.success // false' 2>/dev/null)" != true ]; then
      # No errors[] (only messages, or no JSON): the start of the answer is the cause, never an empty line.
      local emsg; emsg="$(printf '%s' "$out" | jq -r '[.errors[]? | "\(.code): \(.message)"] | join("; ") | select(. != "")' 2>/dev/null)" || emsg=""
      die "Cloudflare $method $path: ${emsg:-$(printf '%s' "$out" | head -c 300)}"
    fi
    printf '%s' "$out" | jq "${CF_JQ:-.result}"; return
  fi
  local args=(-sS --compressed -A "deploy-center-cli" --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 -X "$method" -H "Accept: application/json" -K -)
  if [ "${1:-}" = -F ] || [ "${1:-}" = --form-string ]; then args+=("$@"); fi
  # The body from a 0600 file, like http_call: not an argument `ps` shows.
  local bodyf=""
  if [ "${1:-}" != -F ] && [ "${1:-}" != --form-string ] && [ -n "${1:-}" ]; then
    bodyf="$(mktemp)"; chmod 600 "$bodyf"; printf '%s' "$1" > "$bodyf"
    args+=(-H "Content-Type: application/json" --data-binary "@$bodyf"); fi
  # The doctor asks for the headers (rate limit) with CLOUDFLARE_HEADERS=<file>.
  [ -z "${CLOUDFLARE_HEADERS:-}" ] || args+=(-D "$CLOUDFLARE_HEADERS")
  err="$(mktemp)"
  # Ctrl-C or kill: the temp files (a body can hold an environment value) go too, then the signal's exit status.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  # (single quotes: the handler runs inside this function, where the locals are still set)
  trap 'rm -f "$err" "$bodyf"; exit 130' INT
  trap 'rm -f "$err" "$bodyf"; exit 143' TERM
  local hdr own="" w
  hdr="${CLOUDFLARE_HEADERS:-}"; [ -n "$hdr" ] || { hdr="$(mktemp)"; own=1; }
  args+=(-D "$hdr")
  for try in 1 2 3; do
    out="$(printf 'header = "Authorization: Bearer %s"\n' "$key" | curl "${args[@]}" -w '\n%{http_code}' "$CLOUDFLARE_API$path" 2>"$err")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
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
  # `|| ok=""`: an answer that is not JSON (an HTML 502, a curl error) must reach the message
  # below, not end the script without a word under set -e.
  local ok; ok="$(printf '%s' "$out" | jq -r '.success // false' 2>/dev/null)" || ok=""
  if [[ "$code" != 2* ]] || [ "$ok" != true ]; then
    local hint="" fix="deploys cloudflare set-key" msg
    [ -n "${CLOUDFLARE_API_TOKEN:-}" ] && fix="check CLOUDFLARE_API_TOKEN in the environment"
    msg="$(printf '%s' "$out" | jq -r '[.errors[]? | "\(.code): \(.message)"] | join("; ") | select(. != "")' 2>/dev/null)" || msg=""
    case "$code" in
      000) hint=" (no answer: network or timeout)";;
      401|403) hint=" (the Cloudflare token is wrong, expired or lacks ${CF_NEEDS:-Pages: Edit}: $fix)";;
      404) hint=" (not found: renamed or deleted?)";;
      429) hint=" (rate limit: try again in a minute)";;
      5*) hint=" (Cloudflare had a problem: try again later)";;
    esac
    die "Cloudflare $method $path -> HTTP $code$hint: ${msg:-$(printf '%s' "$out" | head -c 300)}"
  fi
  printf '%s' "$out" | jq "${CF_JQ:-.result}"
}

# The account: environment, remembered, or the only one the token can see.
cloudflare_account() {
  # The id goes into every API path: letters and digits only (no /, ? or ..).
  if [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then
    [[ "$CLOUDFLARE_ACCOUNT_ID" =~ ^[A-Za-z0-9]+$ ]] || die "CLOUDFLARE_ACCOUNT_ID is not an account id (letters and digits)"
    echo "$CLOUDFLARE_ACCOUNT_ID"; return; fi
  local id; id="$(cf_state | jq -r '.accountId // empty')"
  if [ -n "$id" ]; then
    [[ "$id" =~ ^[A-Za-z0-9]+$ ]] || die "The account id in cloudflare.json is not an account id: set it again with deploys cloudflare account <id>"
    echo "$id"; return; fi
  local accts n; accts="$(cf_call GET "/accounts?per_page=50")" || exit 1
  n="$(echo "$accts" | jq 'length')"
  case "$n" in
    0) die "The Cloudflare token sees no account. Give it access to one, or set CLOUDFLARE_ACCOUNT_ID" ;;
    1) id="$(echo "$accts" | jq -r '.[0].id')"
       cf_state_set '.accountId = $a' --arg a "$id"; echo "$id" ;;
    *) echo "$accts" | jq -r '.[] | "  \(.id)  \(.name)"' >&2
       die "Several Cloudflare accounts. Choose one: deploys cloudflare account <id> (or set CLOUDFLARE_ACCOUNT_ID)" ;;
  esac
}
# A project name goes into the path: letters, digits, dashes and underscores only, so "../x" never reaches the API.
cf_proj() {
  local a
  case "${1:-}" in *[!A-Za-z0-9_-]*) die "Cloudflare: \"$1\" is not a project name" ;; esac
  a="$(cloudflare_account)" || exit 1
  printf '/accounts/%s/pages/projects%s' "$a" "${1:+/$1}"
}

# ---------- mapping ----------

# A deployment to one phase: queued|building|ready|failed|canceled. Skipped counts as canceled.
CF_PHASE='def cf_skipped: (.is_skipped == true) or (.skip_reason != null) or (.latest_stage.status == "skipped");
  def cf_phase: (.latest_stage // {}) as $s
  | if cf_skipped then "canceled"
    elif $s.status == "failure" then "failed"
    elif $s.status == "canceled" then "canceled"
    elif ($s.name == "deploy") and ($s.status == "success") then "ready"
    elif ($s.name // "queued") == "queued" then "queued"
    else "building" end;
  # The platform'"'"'s own word for it (the contract'"'"'s state): stage and status, e.g. build/active.
  def cf_raw: if .stage and .status then "\(.stage)/\(.status)" else (.status // .phase) end;
  def cf_t: (. // null) | if . then ((try (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})?$") | (.d + "Z" | fromdateiso8601) - (if (.z // "Z") == "Z" then 0 else (.z | (if startswith("-") then -1 else 1 end) * ((.[1:3] | tonumber) * 3600 + (.[-2:] | tonumber) * 60)) end)) catch null) // null) else null end;
  def cf_dep: {id, phase:cf_phase, stage:(.latest_stage.name // null), status:(.latest_stage.status // null),
    environment, branch:(.deployment_trigger.metadata.branch // null),
    sha:(.deployment_trigger.metadata.commit_hash // null),
    msg:(.deployment_trigger.metadata.commit_message // null | if . then split("\n")[0] else null end),
    url, skipped:cf_skipped, skipReason:(.skip_reason // null),
    createdAt:(.created_on | cf_t)};'

# Whether a push still builds: production deploys on, or previews on for some branches.
CF_AUTO='def cf_auto: (.source.config // null) as $c
  | if $c == null then false
    else (($c.production_deployments_enabled != false) or (($c.preview_deployment_setting // "all") != "none")) end;'

# ---------- the contract ----------

# One line, with printf (not jq): deploys greps it without jq (meta_flag, meta_str, key_of,
# doctor). Contract fields: id, label, noun, defaultOn, keyEnv (an array), keychain, caps
# (docs/PROVIDERS.md). Off by default.
cloudflare_meta() {
  printf '%s\n' '{"id":"cloudflare","label":"Cloudflare Pages","noun":"project","deployMeans":"build","defaultOn":false,"onDryRun":true,"caps":{"off":true,"sha":false,"cancel":false,"rollback":true,"logs":true,"preview":true},"keyEnv":["CLOUDFLARE_API_TOKEN"],"keychain":"deploy-center-cloudflare","billing":"build count (Free: 500 per month), not price per build"}'
}

# Ready when there is a token. Says nothing, decides by its exit status.
cloudflare_ready() { [ -n "${CLOUDFLARE_API_TOKEN:-}" ] || ( cloudflare_key ) >/dev/null 2>&1; }

# The project name is its id here: every Pages API path takes the name.
cloudflare_has() {
  local u o
  u="$(cf_proj "$1")" || return 2
  o="$(has_call cf_call GET "$u")" || return $?
  printf '%s' "$o" | jq -er '.name // empty' || return 1
}

cf_projects() {
  local page=1 all="[]" out n total err again="" per="${DEPLOYS_CLOUDFLARE_PER_PAGE:-10}"
  case "$per" in ""|*[!0-9]*|0) per=10 ;; esac
  err="$(mktemp)"
  while :; do
    if ! out="$( (CF_JQ='{r:.result, pages:(.result_info.total_pages // null)}' cf_call GET "$(cf_proj)?page=$page&per_page=$per") 2>"$err")"; then
      # A remembered account the token no longer reaches (a token for another account) answers
      # 404 or 403 on the list. When the token sees exactly one other account, that one is taken,
      # once, instead of failing for ever. Otherwise (several accounts, or a token without Pages
      # rights) the choice stays and the error shows.
      if [ "$page" = 1 ] && [ -z "$again" ] && [ -z "${CLOUDFLARE_ACCOUNT_ID:-}" ] && grep -qE 'HTTP (404|403)' "$err"; then
        local old new accts; again=1
        old="$(cf_state | jq -r '.accountId // empty')"
        accts="$( (cf_call GET "/accounts?per_page=50") 2>/dev/null)" || accts="[]"
        new="$(printf '%s' "$accts" | jq -r 'if type == "array" and length == 1 then .[0].id else empty end' 2>/dev/null)"
        if [ -n "$old" ] && [ -n "$new" ] && [ "$new" != "$old" ]; then
          echo "Cloudflare: the remembered account does not answer with this token; using the token's account $new." >&2
          cf_state_set '.accountId = $a' --arg a "$new"; continue
        fi
      fi
      cat "$err" >&2; rm -f "$err"; return 1
    fi
    all="$(jq -s '.[0] + .[1].r' <(echo "$all") <(echo "$out"))"
    # The last page is the one result_info.total_pages names (the API may cap per_page below what was asked, so a
    # short page is no sign there). Without total_pages: a page with fewer than asked, or an empty one, is the last.
    total="$(echo "$out" | jq -r '.pages // empty')"; n="$(echo "$out" | jq '.r | length')"
    if [ -n "$total" ]; then [ "$page" -lt "$total" ] || break; else [ "$n" -ge "$per" ] || break; fi
    page=$((page + 1)); [ "$page" -le 100 ] || { echo "Cloudflare: more than 100 pages of projects; the list stops here" >&2; break; }
  done
  rm -f "$err"
  echo "$all"
}

cloudflare_json() {
  local acct list
  acct="$(cloudflare_account)" || exit 1
  list="$(cf_projects)" || exit 1
  echo "$list" | jq --arg a "$acct" --argjson st "$(cf_selftests)" --arg tg "${DEPLOYS_CLOUDFLARE_TOGGLE:-}" "$CF_PHASE $CF_AUTO"'
    [.[] | (.source.config // null) as $c | (.canonical_deployment // {}) as $live
      # a newer preview must not pass as the production state: then the live production deploy stands in
      | (.latest_deployment // null | if . and (.environment // "production") != "production" then null else . end) as $new0
      | ($new0 // .canonical_deployment // null) as $new
      | ((.domains // []) | map(select(endswith(".pages.dev") | not)) | .[0]) as $custom
      | ($custom // .subdomain // null) as $dom
      # id is the name: every call here puts it in the URL path (projects/<name>), where the
      # project UUID would 404. The UUID stays as projectId.
      | {name, id:.name, projectId:.id, auto:cf_auto,
         # Git-connected, and a POST is known to build: push-deploys still on, the self-test
         # passed, or the opt-in toggle fallback is allowed.
         deployable:($c != null and (($c.production_deployments_enabled != false) or ($st[.name].result // "") == "verified" or $tg == "1")),
         paused:false,
         # GitHub: owner/name; GitLab with its host (source.type), so heads are asked there.
         repo:(if $c then (if .source.type == "gitlab" then "gitlab.com/" else "" end) + "\($c.owner)/\($c.repo_name)" else null end),
         ref:($c.production_branch // .production_branch // null),
         domain:$dom, url:(if $dom then "https://\($dom)" else null end),
         dashboardUrl:"https://dash.cloudflare.com/\($a)/pages/view/\(.name)",
         lastAt:(($new // {}).created_on | cf_t), liveAt:(($live.latest_stage.ended_on // $live.created_on) | cf_t), lastState:(($new // {}).latest_stage | if . and .name then "\(.name):\(.status // "")" else null end),
         lastSha:($live.deployment_trigger.metadata.commit_hash // null),
         lastMsg:($live.deployment_trigger.metadata.commit_message // null | if . then split("\n")[0] else null end),
         fetchError:null,
         phase:(if $new then ($new | cf_phase) else null end),
         latestId:(($new // {}).id // null), latestSha:(($new // {}).deployment_trigger.metadata.commit_hash // null)}]
    | sort_by((.name // "") | ascii_downcase)'
}

# PATCH the whole source.config (partial PATCH is not documented as safe): GET, merge, PATCH.
# cf_patch_config <project> <jq object to merge into source.config>
cf_patch_config() {
  local p="$1" change="$2" info body
  info="$(cf_call GET "$(cf_proj "$p")")" || exit 1
  [ "$(echo "$info" | jq '.source.config != null')" = true ] || die "Cloudflare: $p is not connected to Git (direct upload): pushes do not build it"
  body="$(echo "$info" | jq -c --argjson ch "$change" '{source:{type:.source.type, config:(.source.config + $ch)}}')"
  cf_call PATCH "$(cf_proj "$p")" "$body" >/dev/null || exit 1
}
cf_config() { cf_call GET "$(cf_proj "$1")" | jq -c '.source.config // null'; }

# Both push switches off. What they were is kept (only the first time), so `on` can restore it.
cloudflare_off() {
  # --all (docs/PROVIDERS.md): every project, one by one. One that fails does not stop the rest;
  # they are counted and the exit code says so. The list first, on its own: a failed read stops here.
  if [ "${1:-}" = --all ]; then
    local _names _n _bad=0
    _names="$(cf_projects | jq -r '.[] | .name // empty')" || die "Cloudflare: could not list the projects"
    while IFS= read -r _n; do
      [ -n "$_n" ] || continue
      ( cloudflare_off_one "$_n" --all ) || _bad=$((_bad + 1))
    done <<< "$_names"
    [ "$_bad" = 0 ] || die "$_bad Cloudflare project$([ "$_bad" = 1 ] || echo s) could not be switched off (see above); the others are done"
    echo "Done. No Cloudflare project deploys on push any more."
    return 0
  fi
  cloudflare_off_one "$@"
}

cloudflare_off_one() {
  local p="$1" cfg had
  cfg="$(cf_config "$p")" || exit 1
  if [ "$cfg" = null ]; then
    # In the --all run there is nothing to switch off here; asked for by name it is an error.
    [ "${2:-}" != --all ] || { echo "Cloudflare: $p is not connected to Git (direct upload), skipped: pushes do not build it"; return 0; }
    die "Cloudflare: $p is not connected to Git (direct upload): pushes do not build it"
  fi
  if [ "$(echo "$cfg" | jq '(.production_deployments_enabled == false) and (.preview_deployment_setting == "none")')" = true ]; then
    echo "Cloudflare: $p was already manual"; return
  fi
  # The note is written first (a crash between the two must not lose the old settings), but a
  # PATCH that fails takes it back: `on` would restore values from a state that never changed.
  had="$(cf_state | jq -r --arg p "$p" 'if .off[$p] then "yes" else "no" end')"
  cf_state_set '.off[$p] = (.off[$p] // ($c | {production_deployments_enabled:(.production_deployments_enabled != false),
      preview_deployment_setting:(.preview_deployment_setting // "all"), offAt:(now|floor)}))' --arg p "$p" --argjson c "$cfg"
  if ! ( cf_patch_config "$p" '{"production_deployments_enabled":false,"preview_deployment_setting":"none"}' ); then
    [ "$had" = yes ] || cf_state_set 'del(.off[$p])' --arg p "$p"
    exit 1
  fi
  cfg="$(cf_config "$p")" || exit 1
  [ "$(echo "$cfg" | jq '(.production_deployments_enabled == false) and (.preview_deployment_setting == "none")')" = true ] \
    || die "Cloudflare: asked to turn off push-deploys for $p, but it still shows them on"
  echo "Cloudflare: $p no longer deploys on push"
}

# The settings from before `off`, or both on when none were kept.
# shellcheck source=../lib/onmany.sh
declare -F on_many >/dev/null || [ ! -f "${BASH_SOURCE[0]%/*}/../lib/onmany.sh" ] || . "${BASH_SOURCE[0]%/*}/../lib/onmany.sh"
cloudflare_on() { on_many cloudflare "Cloudflare" cloudflare_on_one "$(cf_state | jq -r '.off // {} | keys[]' 2>/dev/null)" "$@"; }
cloudflare_on_one() {
  local p="$1" prev note=""
  [ -n "$(cf_state | jq -r --arg p "$p" '.off[$p] // empty')" ] || note=" (nothing was remembered from an off, so everything is on)"
  prev="$(cf_state | jq -c --arg p "$p" '.off[$p] // {production_deployments_enabled:true, preview_deployment_setting:"all"}
    | {production_deployments_enabled, preview_deployment_setting}')"
  cf_patch_config "$p" "$prev"
  cf_state_set 'del(.off[$p])' --arg p "$p"
  echo "Cloudflare: $p deploys on push again ($(echo "$prev" | jq -r '"production \(if .production_deployments_enabled then "on" else "off" end), previews \(.preview_deployment_setting)"'))$note"
}


# --form-string, not -F: a branch named "@file" or "<file" must not upload that file.
cf_post_deploy() { cf_call POST "$(cf_proj "$1")/deployments" --form-string "branch=$2"; }

# Push builds back to what they were; the note in the state goes only when that worked.
cf_toggle_back() {  # <project> <before json> <setting>
  if ( cf_patch_config "$1" "$2" ); then cf_state_set 'del(.toggling[$p])' --arg p "$1"
  else echo "Cloudflare: could not turn $3 back off for $1. Run: deploys cloudflare off $1" >&2; fi
}

# cloudflare_deploy_json <project> [--preview] [--branch <b>] [--toggle]
# Prints {id, url, state, phase, branch, toggled}. --preview needs a branch other than production.
cloudflare_deploy_json() {
  local p="$1" preview=0 branch="" toggle=0 info cfg prod lock out
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview|preview) preview=1 ;;
      --branch) branch="${2:-}"; [ -n "$branch" ] || die "Usage: deploy-json <project> --branch <b>"; shift ;;
      --toggle) toggle=1 ;;
      --no-cache) die "Cloudflare Pages cannot deploy without the build cache from here (it has no such option in the API)" ;;
      --sha) die "Cloudflare Pages cannot deploy a given commit, only the newest one of a branch (--branch)" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <project> [--preview] [--branch <b>] [--toggle]" ;;
    esac; shift
  done
  cf_toggle_on && toggle=1
  info="$(cf_call GET "$(cf_proj "$p")")" || exit 1
  cfg="$(echo "$info" | jq -c '.source.config // null')"
  if [ "$cfg" = null ]; then
    # Direct Upload: no Git to build from. Cloudflare's own "retry a deployment" starts the newest one again with the
    # same files (POST …/deployments/{id}/retry): a redeploy, not a new version. --branch and --sha mean nothing here.
    [ -z "$branch" ] || die "Cloudflare: $p is a Direct Upload project; it has no branches to deploy. A redeploy runs the newest deployment again (no --branch)"
    local env="production" last did
    [ "$preview" = 0 ] || env="preview"
    last="$(cf_call GET "$(cf_proj "$p")/deployments?per_page=1&env=$env")" || exit 1
    did="$(echo "$last" | jq -r '.[0].id // empty')"
    [ -n "$did" ] || die "Cloudflare: $p has no $env deployment to run again; upload it with wrangler first"
    lock="$(start_lock "cloudflare-$p")" || exit 1
    out="$(start_post cf_call POST "$(cf_proj "$p")/deployments/$did/retry")" || { start_unlock "$lock"; exit 1; }
    echo "$out" | jq "$CF_PHASE"' cf_dep | {id, url, state:cf_raw, phase, branch, toggled:false, retriedFrom:"'"$did"'"}'
    return 0
  fi
  prod="$(echo "$cfg" | jq -r '.production_branch // empty')"; prod="${prod:-$(echo "$info" | jq -r '.production_branch // "main"')}"
  [ -n "$branch" ] || { [ "$preview" = 1 ] && die "A preview needs a branch other than $prod: --branch <b>"; branch="$prod"; }
  [ "$preview" = 1 ] && [ "$branch" = "$prod" ] && die "$prod is the production branch; a preview needs another branch"
  # Which switch would keep this build from starting, and whether it is off now.
  local sw="production_deployments_enabled" onval=true blocked
  if [ "$branch" != "$prod" ]; then sw="preview_deployment_setting"; onval='"all"'; fi
  blocked="$(echo "$cfg" | jq --arg s "$sw" 'if $s == "preview_deployment_setting" then (.[$s] // "all") == "none" else .[$s] == false end')"
  if [ "$blocked" = true ] && [ "$sw" = production_deployments_enabled ] && [ "$toggle" = 0 ] && [ "$(cf_verified "$p")" != verified ]; then
    die "Unverified: Cloudflare may skip a build while push-deploys are off. Run once: deploys cloudflare selftest $p --yes (or pass --toggle, see https://deploycenter.app/docs/cloudflare-pages/)"
  fi
  lock="$(start_lock "cloudflare-$p")" || exit 1
  out="$(start_post cf_post_deploy "$p" "$branch")" || { start_unlock "$lock"; exit 1; }
  local toggled=false saved_traps; saved_traps="$(trap -p INT TERM HUP)"
  if [ "$(echo "$out" | jq "$CF_PHASE"' cf_dep | .skipped')" = true ]; then
    if [ "$toggle" = 0 ]; then
      rm -f "$lock"
      die "Cloudflare skipped the build ($(echo "$out" | jq -r '.skip_reason // "push-deploys are off"')). Nothing was built. To turn push-deploys on for a moment and start it: add --toggle (see https://deploycenter.app/docs/cloudflare-pages/ for the race window)"
    fi
    # The fallback: switch on, start, switch back to exactly what it was. Switched back even when
    # the start fails. A push in between is built too.
    local before; before="$(echo "$cfg" | jq -c --arg s "$sw" '{($s): .[$s]}')"
    echo "Cloudflare: turning $sw on for $p for a moment (race window: a push now would build too)" >&2
    # Written down first, and switched back on Ctrl-C too: push builds left on cost builds.
    # `doctor` names any that stayed open (togglesOpen).
    cf_state_set '.toggling[$p] = {before:$b, at:(now|floor)}' --arg p "$p" --argjson b "$before"
    trap 'cf_toggle_back "$p" "$before" "$sw"; rm -f "$lock"; eval "trap - INT TERM HUP; $saved_traps"; exit 130' INT TERM HUP
    # In a subshell: cf_call dies on an error, which would skip this cleanup (lock, toggling record, trap). A PATCH
    # that timed out may have gone through all the same, so the old value is put back, not only the record dropped.
    ( cf_patch_config "$p" "{\"$sw\":$onval}" ) || { cf_toggle_back "$p" "$before" "$sw"; eval "trap - INT TERM HUP; $saved_traps"; rm -f "$lock"; exit 1; }
    local rc=0; out="$(cf_post_deploy "$p" "$branch")" || rc=$?
    cf_toggle_back "$p" "$before" "$sw"
    eval "trap - INT TERM HUP; $saved_traps"
    [ "$rc" = 0 ] || { rm -f "$lock"; exit 1; }
    toggled=true
    [ "$(echo "$out" | jq "$CF_PHASE"' cf_dep | .skipped')" = true ] && { rm -f "$lock"; die "Cloudflare skipped the build even with $sw on"; }
  fi
  echo "$out" | jq --argjson tg "$toggled" --arg b "$branch" "$CF_PHASE"' cf_dep | {id, url, state:cf_raw, phase, branch:$b, toggled:$tg}'
}

# Production unless --preview: a newer preview deployment must not pass as the live state.
cloudflare_latest_json() {
  # A failed call is that failure (cf_call says why); no deployment is null, not an error.
  local out env="&env=production"; [ "${2:-}" = --preview ] && env=""
  out="$(cf_call GET "$(cf_proj "$1")/deployments?per_page=1$env")" || exit 1
  printf '%s' "$out" | jq "$CF_PHASE"' .[0] // null | if . then cf_dep else null end'
}
# cloudflare_status_json <project> [<id>]: one deployment (the newest without an id).
cloudflare_status_json() {
  [ -n "${2:-}" ] || { cloudflare_latest_json "$1"; return; }
  case "$2" in *[!A-Za-z0-9-]*) die "Cloudflare: \"$2\" is not a deployment id" ;; esac
  cf_call GET "$(cf_proj "$1")/deployments/$2" | jq "$CF_PHASE"' cf_dep'
}

# The contract (watch, deploy --wait): deployId<TAB>phase<TAB>state, "none" when there is none.
# The JSON stays in cloudflare_status_json/_latest_json, and `deploys cloudflare status|latest` prints it.
CLOUDFLARE_TSV='if . == null then "none\t\tnone" else "\(.id // "none")\t\(.phase // "")\t\(.state // (if .stage and .status then "\(.stage)/\(.status)" else null end) // .status // .phase // "?")" end'
cloudflare_status() { local j; j="$(cloudflare_status_json "$@")" || return 1; printf '%s\n' "${j:-null}" | jq -r "$CLOUDFLARE_TSV"; }
cloudflare_latest() { local j env="&env=production"; [ "${2:-}" = --preview ] && env=""; j="$(cf_call GET "$(cf_proj "$1")/deployments?per_page=1$env")" || return 1; j="$(echo "$j" | jq -c "$CF_PHASE"' .[0] // null | if . then cf_dep else null end')" || return 1; printf '%s\n' "${j:-null}" | jq -r "$CLOUDFLARE_TSV"; }
cloudflare_cli_status() { cloudflare_status_json "$@"; }
cloudflare_cli_latest() { cloudflare_latest_json "$@"; }

# cloudflare_cli_previews <project>: the newest preview deployment per branch:
# [{id, branch, url, phase, at}]. A branch with a pull request is a preview of it (out of the newest 50 preview deployments).
cloudflare_cli_previews() {
  local out; out="$(cf_call GET "$(cf_proj "${1:?project}")/deployments?env=preview&per_page=50")" || exit 1
  printf '%s' "$out" | jq "$CF_PHASE"'[.[] | select(.environment == "preview") | {id, branch:(.deployment_trigger.metadata.branch // null),
      url:(.url // null), phase:cf_phase, at:(.created_on | cf_t)}] | group_by(.branch // .id) | map(max_by(.at // 0)) | sort_by(-(.at // 0))'
}

# cloudflare_previews <project>: [{id, createdAt, url, branch, protected}] of the finished preview deployments, for
# `deploys prune`. A deployment with an alias (the newest of its branch) is protected.
cloudflare_previews() {
  local page=1 out all="" proj
  proj="$(cf_proj "${1:?project}")" || return 1
  while :; do
    out="$(cf_call GET "$proj/deployments?env=preview&page=$page&per_page=25")" || return 1
    printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Cloudflare: no deployment list in the answer" >&2; return 1; }
    all="$all$(printf '%s' "$out" | jq -c "$CF_PHASE"'.[] | select(.environment == "preview" and (cf_phase | IN("ready", "failed", "canceled")))
      | {id, createdAt:(.created_on | cf_t), url:(.url // null), branch:(.deployment_trigger.metadata.branch // null), protected:((.aliases // []) | length > 0)}')"$'\n'
    [ "$(printf '%s' "$out" | jq length)" -ge 25 ] && [ "$page" -lt 40 ] || break
    page=$((page + 1))
  done
  printf '%s' "$all" | jq -sc .
}

# cloudflare_preview_delete <project> <deployment id>: 0 deleted, 1 failed. Without force: an aliased one is refused.
cloudflare_preview_delete() {
  case "${2:-}" in ''|*[!A-Za-z0-9-]*) echo "Cloudflare: \"${2:-}\" is not a deployment id" >&2; return 1 ;; esac
  local proj; proj="$(cf_proj "${1:?project}")" || return 1
  ( cf_call DELETE "$proj/deployments/$2" ) >/dev/null
}

# cloudflare_history <project> [n]: the last n deployments (production and preview) as a table
# for `deploys history`. The API pages by 25, so n above 25 takes up to four pages.
cloudflare_history() {
  local n="${2:-20}" page=1 all="[]" out per
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  per=25; [ "$n" -ge "$per" ] || per="$n"
  while :; do
    out="$(cf_call GET "$(cf_proj "${1:?project}")/deployments?page=$page&per_page=$per")" || exit 1
    all="$(jq -c -s '.[0] + .[1]' <(printf '%s' "$all") <(printf '%s' "$out"))"
    # A short page is the last; four pages are enough for 100.
    [ "$(printf '%s' "$out" | jq 'length')" -ge "$per" ] && [ "$(printf '%s' "$all" | jq 'length')" -lt "$n" ] && [ "$page" -lt 4 ] || break
    page=$((page + 1))
  done
  printf '%s' "$all" | jq -r --argjson n "$n" "$CF_PHASE"'def when: cf_t | if . then strftime("%Y-%m-%d %H:%M") else null end;
    def took: (.created_on | cf_t) as $x | (.latest_stage.ended_on | cf_t) as $y | if $x and $y and cf_phase != "building" and cf_phase != "queued" then "\($y - $x)s" else "" end;
    .[0:$n][] | [(.created_on | when), cf_phase, ((.deployment_trigger.metadata.commit_hash // "")[0:7]),
       ((.deployment_trigger.type // "") | tostring), (.environment // ""), took,
       ((.deployment_trigger.metadata.branch // "") | tostring | gsub("[^A-Za-z0-9._/+-]"; ""))]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tENV\tTOOK\tBRANCH\n'; cat) | table
}

# The dashboard link without asking the API: the remembered account, else Cloudflare's own
# "/:account/" placeholder (the dashboard picks the account).
cloudflare_cancel() {
  local acct="${CLOUDFLARE_ACCOUNT_ID:-}"
  [ -n "$acct" ] || acct="$(cf_state | jq -r '.accountId // empty' 2>/dev/null)" || acct=""
  case "$acct" in ""|*[!A-Za-z0-9]*) acct="" ;; esac
  if [ -n "$acct" ]; then acct="https://dash.cloudflare.com/$acct/pages/view/$1"; else acct="https://dash.cloudflare.com/?to=/:account/pages/view/$1"; fi
  die "Cloudflare Pages cannot cancel a deployment from here: it has no documented way. Stop it in the dashboard: $acct"
}

# cloudflare_rollback <project> [<id>]: production back to <id>, or to the newest good one before live.
# cloudflare_rollback_target <project>: the deployment a rollback goes back to (reads only), as
# {id, sha, createdAt (epoch s), wasLive, liveId}: the newest good production deployment before the live
# one. `deploys rollback --dry-run` shows it; cloudflare_rollback picks the same one.
cloudflare_rollback_target() {
  local p="$1" live t="" info born acc="" page=1 out n first prev=""
  info="$(cf_call GET "$(cf_proj "$p")" | jq -c '.canonical_deployment // {}')" || exit 1
  live="$(printf '%s' "$info" | jq -r '.id // empty')"; born="$(printf '%s' "$info" | jq -r '.created_on // empty')"
  # Only older than the live one (newest first): after a rollback the broken, newer one is not a way back.
  # 25 at a time, further back page by page until a good one older than the live one turns up (a run of
  # broken deployments longer than one page must not hide it); a page that repeats ends the read.
  while :; do
    out="$(cf_call GET "$(cf_proj "$p")/deployments?env=production&per_page=25&page=$page")" || exit 1
    first="$(printf '%s' "$out" | jq -r '.[0].id // ""' 2>/dev/null)"
    [ -z "$prev" ] || [ "$first" != "$prev" ] || break
    prev="$first"
    acc="$acc$(printf '%s' "$out" | jq -c .)"$'\n'
    n="$(printf '%s' "$out" | jq 'length' 2>/dev/null)" || n=0
    t="$(printf '%s' "$acc" | jq -cs --arg live "$live" --arg born "$born" "$CF_PHASE"'add
      | (map(.id) | index($live)) as $i
      | (if $i != null then .[($i + 1):] elif $born != "" then map(select((.created_on // "") < $born)) else . end)
      | [.[] | select(.id != $live and cf_phase == "ready")] | .[0] // empty
      | cf_dep | {id, sha, createdAt, wasLive:true, liveId:(if $live == "" then null else $live end)}')" || exit 1
    [ -z "$t" ] || break
    [ "${n:-0}" -ge 25 ] || break
    page=$((page + 1))
  done
  [ -n "$t" ] || die "Cloudflare: no earlier good production deployment of $p to go back to"
  printf '%s\n' "$t"
}

cloudflare_rollback() {
  local p="$1" id="${2:-}" proj lock
  case "$id" in *[!A-Za-z0-9-]*) die "\"$id\" is not a Cloudflare deployment id";; esac
  # In a variable: `deploys` calls this behind `||` (no set -e), where a refused name must still end it here.
  proj="$(cf_proj "$p")" || exit 1
  # Held until it goes stale, and taken before the target is picked: a second run would count from
  # the new live deploy and go back one step further.
  lock="$(start_lock "cloudflare-$p")" || exit 1
  if [ -z "$id" ]; then
    id="$(cloudflare_rollback_target "$p" | jq -r .id)" || id=""
    case "$id" in ''|*[!A-Za-z0-9-]*) rm -f "$lock"; exit 1 ;; esac
  fi
  # A named one must be a good production deployment: Cloudflare would otherwise be asked to roll back to a broken or preview build.
  if [ -n "${2:-}" ]; then
    case "$(cf_call GET "$proj/deployments/$id" | jq -r "$CF_PHASE"'(if .environment == "production" then cf_phase else "preview" end)')" in
      ready) ;;
      *) rm -f "$lock"; die "Cloudflare: $id is not a good production deployment of $p; no rollback" ;;
    esac
  fi
  local out
  out="$(start_post cf_call POST "$proj/deployments/$id/rollback")" || { start_unlock "$lock"; exit 1; }
  printf '%s' "$out" | jq "$CF_PHASE"' cf_dep | {id, url, state:cf_raw, phase}'
}

# cloudflare_logs <project> [lines] [<id>]
cloudflare_logs() {
  local p="$1" n="${2:-60}" id="${3:-}"
  case "$n" in ''|*[!0-9]*) die "Cloudflare: the number of log lines must be a number, not \"$n\"" ;; esac
  [ -n "$id" ] || id="$(cloudflare_latest_json "$p" | jq -r '.id // empty')" || exit 1
  [ -n "$id" ] || die "Cloudflare: $p has no deployments"
  case "$id" in *[!A-Za-z0-9-]*) die "Cloudflare: \"$id\" is not a deployment id" ;; esac
  cf_call GET "$(cf_proj "$p")/deployments/$id/history/logs" | jq -r '.data[]? | "\(.ts // "")  \(.line // "")"' | tail -n "$n"
}

# cloudflare_url <project> [--dashboard]
cloudflare_url() {
  local p="$1" info acct
  acct="$(cloudflare_account)" || exit 1
  cf_proj "$p" >/dev/null || exit 1   # the name goes into both addresses
  if [ "${2:-}" = --dashboard ]; then echo "https://dash.cloudflare.com/$acct/pages/view/$p"; return; fi
  info="$(cf_call GET "$(cf_proj "$p")")" || exit 1
  echo "$info" | jq -r '((.domains // []) | map(select(endswith(".pages.dev") | not)) | .[0]) // .subdomain // empty | "https://\(.)"'
}

# Read from stdin, tried first, saved only when Cloudflare says it is active.
cloudflare_set_key() {
  local key st
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf '%s' "$key" | tr -d '[:space:]')"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys cloudflare set-key"
  key_shape_ok "$key" || die "That does not look like a Cloudflare API token"
  st="$(CLOUDFLARE_API_TOKEN="$key" cf_call GET /user/tokens/verify 2>/dev/null | jq -r '.status // empty')" || st=""
  [ "$st" = active ] || die "Cloudflare did not accept that token${st:+ (status: $st)}; nothing was saved"
  # On stdin to `security -i`: never an argument anyone can see.
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "$USER" "$CLOUDFLARE_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  # A new token may be for another account: the remembered one is looked for again.
  [ ! -s "$CLOUDFLARE_STATE" ] || cf_state_set 'del(.accountId)'
  echo "Cloudflare token saved and working."
}

cloudflare_doctor() {
  local src valid=false acct="" asrc=none v="" h rl=null exp=null e err=""
  src="$(cf_key_source)"
  if [ "$src" != none ]; then
    h="$(mktemp)"; e="$(mktemp)"
    v="$(CLOUDFLARE_HEADERS="$h" cf_call GET /user/tokens/verify 2>"$e")" || { v=""; err="$(tail -n 1 "$e")"; }
    rm -f "$e"
    [ "$(printf '%s' "$v" | jq -r '.status // empty' 2>/dev/null)" = active ] && valid=true
    # An answer that is not "active" (disabled, expired) refuses the token just as an error does.
    [ "$valid" = true ] || [ -n "$err" ] || [ -z "$v" ] || err="token not valid: it is not active"
    # FEA-078: expires_on (ISO, only for a token with an end date) as Unix seconds.
    exp="$(printf '%s' "$v" | jq '.expires_on // null | if . then sub("\\.[0-9]+Z$";"Z") | fromdateiso8601 else null end' 2>/dev/null)" || exp=null
    rl="$(cf_ratelimit "$h")"; rm -f "$h"
    if [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then asrc=environment
    elif [ -n "$(cf_state | jq -r '.accountId // empty')" ]; then asrc=config
    else asrc=detected; fi
    acct="$( (cloudflare_account) 2>/dev/null)" || asrc=none
  fi
  cf_state | jq -c --arg src "$src" --argjson valid "$valid" --arg acct "$acct" --arg asrc "$asrc" --arg tg "${DEPLOYS_CLOUDFLARE_TOGGLE:-}" --argjson st "$(cf_selftests)" \
    --argjson exp "${exp:-null}" --argjson rl "${rl:-null}" --arg err "$err" '
    # deployWhileOff from the per-project self-tests that still count (cf_selftests), not the last one ever run.
    ([$st | to_entries[] | select(.value.result == "verified") | .key]) as $ok
    | ([$st | to_entries[] | select(.value.result == "failed") | .key]) as $bad
    | {provider:"cloudflare", tokenSource:$src, tokenValid:$valid, error:(if $err == "" then null else $err end),
     account:(if $acct == "" then null else $acct end), accountSource:$asrc,
     deployWhileOff:(if ($bad | length) > 0 then "failed" elif ($ok | length) > 0 then "verified" else "unverified" end),
     selftest:(.selftest // null), selftests:$st,
     toggleFallback:($tg == "1"), togglesOpen:((.toggling // {}) | keys), expiresAt:$exp, rateLimit:$rl,
     note:(if ($bad | length) > 0 then "Cloudflare skipped the self-test build for \($bad | join(", ")): deploy needs --toggle there"
           elif ($ok | length) > 0 then "a deploy builds while push-deploys are off (self-test passed for \($ok | join(", ")); each project needs its own)"
           else "unverified: run deploys cloudflare selftest <project> --yes" end)}'
}

# ---------- the self-test ----------

# cloudflare_selftest <project> --yes: with push-deploys off, start one real build and watch it
# reach the build stage with a commit hash. Uses one build of the quota.
cloudflare_selftest() {
  local p="$1" yes="${2:-}" cfg prod out id st tries="${DEPLOYS_CLOUDFLARE_SELFTEST_TRIES:-36}" i
  cfg="$(cf_config "$p")" || exit 1
  [ "$cfg" != null ] || die "Cloudflare: $p is not connected to Git"
  [ "$(echo "$cfg" | jq '.production_deployments_enabled == false')" = true ] \
    || die "Push-deploys of $p are on, so the test would prove nothing. First: deploys cloudflare off $p"
  prod="$(echo "$cfg" | jq -r '.production_branch // "main"')"
  if [ "$yes" != --yes ]; then
    echo "This starts one real production build of $p (branch $prod) while push-deploys are off,"
    echo "and counts against the build quota. Run again with --yes to do it."
    return 0
  fi
  local lock=""
  if declare -F start_lock >/dev/null; then lock="$(start_lock "cloudflare-$p")" || exit 1; fi
  if declare -F start_post >/dev/null; then out="$(start_post cf_post_deploy "$p" "$prod")" || { start_unlock "$lock"; exit 1; }
  else out="$(cf_post_deploy "$p" "$prod")" || { rm -f "$lock"; exit 1; }; fi
  rm -f "$lock"
  st="$(echo "$out" | jq -c "$CF_PHASE"' cf_dep')"
  if [ "$(echo "$st" | jq '.skipped')" = true ]; then
    cf_state_set '.selftest = {result:"failed", at:(now|floor), project:$p, reason:($s.skipReason // "skipped")} | .selftests[$p] = .selftest' --arg p "$p" --argjson s "$st"
    echo "Self-test: Cloudflare skipped the build ($(echo "$st" | jq -r '.skipReason // "skipped"')). Deploys need --toggle; see https://deploycenter.app/docs/cloudflare-pages/."
    return 1
  fi
  id="$(echo "$st" | jq -r '.id')"
  for ((i = 0; i < tries; i++)); do
    if [ "$(echo "$st" | jq '(.stage == "build" or .stage == "deploy" or .phase == "ready") and ((.sha // "") != "")')" = true ]; then
      cf_state_set '.selftest = {result:"verified", at:(now|floor), project:$p, deploymentId:$s.id, sha:$s.sha} | .selftests[$p] = .selftest' --arg p "$p" --argjson s "$st"
      echo "Self-test passed: deployment $id reached the $(echo "$st" | jq -r '.stage') stage at $(echo "$st" | jq -r '.sha[0:7]'). Deploys of $p now work while push-deploys are off (for 30 days; then run it again)."
      return 0
    fi
    case "$(echo "$st" | jq -r '.phase')" in
      failed|canceled)
        echo "Self-test inconclusive: deployment $id ended $(echo "$st" | jq -r '.phase') at stage $(echo "$st" | jq -r '.stage') before building. Fix the project and run it again."
        return 1 ;;
    esac
    printf '.' >&2
    sleep 5
    st="$(cloudflare_status_json "$p" "$id" | jq -c .)" || exit 1
  done
  echo >&2
  echo "Self-test inconclusive: deployment $id did not reach the build stage in time (stage $(echo "$st" | jq -r '.stage')). Run it again later."
  return 1
}

# ---------- commands ----------

# Cloudflare's own commands, as `deploys cloudflare selftest|account` (deploys finds <p>_cli_*).
cloudflare_cli_selftest() {
  [ -n "${1:-}" ] || die "Usage: deploys cloudflare selftest <project> --yes (starts one real build)"
  cloudflare_selftest "$1" "${2:-}"
}
cloudflare_cli_account() {
  if [ -n "${1:-}" ]; then
    [[ "$1" =~ ^[A-Za-z0-9]+$ ]] || die "\"$1\" is not a Cloudflare account id (letters and digits, from the dashboard URL)"
    cf_state_set '.accountId = $a' --arg a "$1"; echo "Cloudflare account set."
  else cloudflare_account; fi
}

# The file run on its own (bash providers/cloudflare.sh <command>; the tests do).
cloudflare_cmd() {
  local c="${1:-}"; shift || true
  case "$c" in
    meta) cloudflare_meta ;;
    json|list) cloudflare_json ;;
    has) cloudflare_has "${1:?project}" ;;
    off|autodeploy-off) cloudflare_off "${1:?project}" ;;
    on|autodeploy-on) cloudflare_on "${1:?project}" ;;
    deploy-json|deploy) cloudflare_deploy_json "${1:?project}" "${@:2}" ;;
    status) cloudflare_status_json "${1:?project}" "${2:-}" ;;
    latest) cloudflare_latest_json "${1:?project}" ;;
    cancel) cloudflare_cancel "${1:?project}" ;;
    rollback) cloudflare_rollback "${1:?project}" "${2:-}" ;;
    logs) cloudflare_logs "${1:?project}" "${2:-60}" "${3:-}" ;;
    url|open) cloudflare_url "${1:?project}" "${2:-}" ;;
    set-key) cloudflare_set_key ;;
    doctor) cloudflare_doctor ;;
    selftest) cloudflare_cli_selftest "$@" ;;
    account) cloudflare_cli_account "$@" ;;
    previews) cloudflare_cli_previews "$@" ;;
    *) die "Usage: deploys cloudflare meta|list|has|off|on|deploy|deploy-json|status|latest|rollback|logs|url|set-key|doctor|selftest|account|previews" ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  cloudflare_cmd "$@"
fi
