#!/bin/bash
# providers/netlify.sh — the Netlify provider for `deploys` (opt-in: deploys providers enable netlify).
#
# Netlify cannot turn off "build on push" through its API in a way that still lets us deploy:
# build_settings.stop_builds also stops API and build-hook builds. So the switch lives in the
# repo instead: a netlify.toml `ignore` command that skips every build Netlify did not get from
# a build hook (INCOMING_HOOK_TITLE is only set for those). We create one build hook per site,
# named "deploy-center", remember its URL, and deploy by posting to it.
#
# Contract (see the A1 provider PR): netlify_meta, _ready, _json, _has, _off, _deploy_json,
# _status, _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor.
# Phases: queued | building | ready | failed | canceled.
#
# Access: a personal access token (User settings > Applications > Personal access tokens),
# from NETLIFY_AUTH_TOKEN or the keychain service deploy-center-netlify. Never printed.
#
# Files (in the deploys config folder, mode 0600):
#   netlify-hooks.json  {siteId: {hookId, url, repo, ref, base, rule, ruleAt, offAt}}
#                       url is the build hook: anyone with it can start a build. Kept private.

NETLIFY_API="${NETLIFY_API:-https://api.netlify.com/api/v1}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$NETLIFY_API" in https://*) ;; *) echo "Netlify: NETLIFY_API must be an https:// address; it is not used" >&2; NETLIFY_API="https://refused.invalid" ;; esac
# The key goes with every call: an http:// base would send it in clear text. Only https (and, in tests, localhost).
case "$NETLIFY_API" in
  https://*) ;;
  http://localhost*|http://127.0.0.1*) [ "${DEPLOYS_TESTING:-}" = 1 ] || { echo "Warning: NETLIFY_API must start with https://; using https://api.netlify.com/api/v1" >&2; NETLIFY_API="https://api.netlify.com/api/v1"; } ;;
  *) echo "Warning: NETLIFY_API must start with https://; using https://api.netlify.com/api/v1" >&2; NETLIFY_API="https://api.netlify.com/api/v1" ;;
esac
NETLIFY_KEYCHAIN="deploy-center-netlify${KC_SUFFIX:-}"
NETLIFY_HOOK_TITLE="deploy-center"
# The line to add to netlify.toml. Exit 0 means "skip this build" to Netlify.
# The $ in these three is for Netlify's shell, not this one.
NETLIFY_IGNORE_LINE='ignore = "[ -z \"$INCOMING_HOOK_TITLE\" ]"'
# Production only: pushes to production are skipped, deploy previews and branch deploys still build.
NETLIFY_IGNORE_PROD_LINE='ignore = "[ \"$CONTEXT\" = production ] && [ -z \"$INCOMING_HOOK_TITLE\" ]"'

# ---------- small helpers ----------

# What `deploys` defines (PRV-131). These stand in only when this file is sourced on its own
# (the provider tests do that); under `deploys` its own die, mtime and start_lock are used.
_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# GNU first: on Linux `stat -f` means the file system and "succeeds" with the wrong answer.
# file_lock / file_unlock come from deploys; run alone, this stand-in does the same (noclobber lock file).
netlify_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }
netlify_hooks_file() {
  local d f; d="$(netlify_config_dir)"; f="$d/netlify-hooks.json"
  mkdir -p "$d" && chmod 700 "$d" 2>/dev/null
  # Not a JSON object (cut off, edited by hand): every jq on it would fail with a riddle. Kept
  # as .bak (0600, it holds the hook URLs) and started again; autodeploy-off finds the hooks again.
  if [ -s "$f" ] && ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then
    mv -f "$f" "$f.bak" && chmod 600 "$f.bak"
    echo "Netlify: $f was not readable; kept as $f.bak and started again. Run deploys netlify autodeploy-off <site> for each site that was off." >&2
  fi
  [ -s "$f" ] || (umask 077; echo '{}' > "$f")
  echo "$f"
}
# Change the hooks file with a jq filter; it stays 0600 because the hook URLs are secrets.
# Under file_lock: two runs at once (a list refresh and an autodeploy-off) must not lose each
# other's change. A lock older than a minute is a crashed run's.
netlify_hooks_edit() {
  local f tmp rc=0; f="$(netlify_hooks_file)"
  file_lock "$f" 60 || { echo "Netlify: $f is locked by another run" >&2; return 1; }
  tmp="$(umask 077; mktemp "$f.XXXXXX")"
  if jq "$@" "$f" > "$tmp"; then mv "$tmp" "$f" && chmod 600 "$f" || rc=1; else rm -f "$tmp"; rc=1; fi
  file_unlock "$f"
  return "$rc"
}
# curl_cfg_quote (a value for a curl config line on stdin) and http_numbered_pages from lib/http.sh, for a provider run on its own.
# shellcheck source=../lib/http.sh
declare -F http_numbered_pages >/dev/null || { _ne_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_ne_h" ] || . "$_ne_h"; unset _ne_h; }

# The token: environment first, then the keychain. Uses the shared key_of when A1 provides it.
netlify_key() {
  local k=""
  # Read once per list (netlify_json): its parallel reads must not each ask the keychain.
  if [ -n "${_NETLIFY_KEY:-}" ]; then printf '%s' "$_NETLIFY_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of netlify)" || k=""
  elif [ -n "${NETLIFY_AUTH_TOKEN:-}" ]; then k="$NETLIFY_AUTH_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$NETLIFY_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Netlify token. Create one at app.netlify.com > User settings > Applications > Personal access tokens, then: pbpaste | deploys netlify set-key" >&2; return 1; }
  printf '%s' "$k"
}

# How long to wait after a 429 (try 1 or 2), from the header file curl wrote (-D): Retry-After
# in seconds, else X-RateLimit-Reset (a Unix time) minus now; at most 30 s. Without either 3 s, 6 s.
netlify_wait() {
  local s r
  s="$(tr -d '\r' < "$2" 2>/dev/null | awk -F': *' 'tolower($1) == "retry-after" && $2 ~ /^[0-9]+$/ { print $2; exit }')"
  if [ -z "$s" ]; then
    r="$(tr -d '\r' < "$2" 2>/dev/null | awk -F': *' 'tolower($1) == "x-ratelimit-reset" && $2 ~ /^[0-9]+$/ { print $2; exit }')"
    [ -z "$r" ] || s=$(( r - $(date +%s) ))
    [ -z "$s" ] || [ "$s" -ge 1 ] || s=1
  fi
  [ -n "$s" ] || s=$(( $1 * 3 ))
  [ "$s" -le 30 ] || s=30
  echo "$s"
}

# FEA-078: {"remaining":N,"resetAt":<Unix s>|null} from a header file curl wrote (-D), from the
# X-RateLimit-Remaining and X-RateLimit-Reset (a Unix time) headers; null when there are none. Without jq (doctor output).
netlify_ratelimit() {
  tr -d '\r' < "$1" 2>/dev/null | awk -F': *' '
    { n = tolower($1) } n ~ /^(x-)?ratelimit-remaining$/ && $2 ~ /^[0-9]+$/ { r = $2 }
    n ~ /^(x-)?ratelimit-reset$/ && $2 ~ /^[0-9]+$/ { t = $2 }
    END { if (r == "") print "null"; else printf "{\"remaining\":%s,\"resetAt\":%s}\n", r, (t == "" ? "null" : t) }'
}

# netlify_call METHOD PATH|URL [BODY] — the answer on stdout; on failure a reason on stderr, rc 1.
# The token goes to curl on stdin (-K -), so it never shows in the process list.
netlify_call() {
  local method="$1" path="$2" body="${3:-}" key="" url out code try err
  # A full URL is a build hook: it needs no token, and only Netlify's own hook address is taken.
  # The URL comes from netlify-hooks.json; a changed file must not send the token, or a build
  # request, anywhere else.
  case "$path" in
    http*) case "$path" in
             https://api.netlify.com/build_hooks/*) url="$path" ;;
             *) echo "Netlify: refused to post to ${path%%\?*}: a build hook is https://api.netlify.com/build_hooks/<id> (check netlify-hooks.json)" >&2; return 1 ;;
           esac ;;
    *) key="$(netlify_key)" || return 1; url="$NETLIFY_API$path" ;;
  esac
  local args=(-sS --compressed -A "deploy-center-cli" --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 -X "$method" -H "Accept: application/json" -K -)
  # The body from a 0600 file, like http_call: not an argument `ps` shows.
  local bodyf=""
  if [ -n "$body" ]; then bodyf="$(mktemp)"; chmod 600 "$bodyf"; printf '%s' "$body" > "$bodyf"
    args+=(-H "Content-Type: application/json" --data-binary "@$bodyf"); fi
  # The URL and the token go to curl on stdin (-K -), never as arguments: a build hook URL is a secret
  # (anyone with it can start a build) and `ps` shows every argument. A quote or line break in either
  # must not add a directive of its own, so both are escaped (and a line break refused).
  local cfg qurl qkey=""
  qurl="$(curl_cfg_quote "$url")" || { echo "Netlify: the URL has a line break in it (check netlify-hooks.json)" >&2; return 1; }
  if [ -n "$key" ]; then
    qkey="$(curl_cfg_quote "$key")" || { echo "Netlify: the token has a line break or control character in it (a paste mistake?): set it again without" >&2; return 1; }
  fi
  cfg="url = \"$qurl\""; [ -z "$qkey" ] || cfg="$cfg"$'\n'"header = \"Authorization: Bearer $qkey\""
  local hdr; err="$(mktemp)"; hdr="$(mktemp)"
  args+=(-D "$hdr")
  # Ctrl-C or kill: the temp files (a body can hold an environment value) go too, then the signal's exit status.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  # (single quotes: the handler runs inside this function, where the locals are still set)
  trap 'rm -f "$err" "$hdr" "$bodyf"; exit 130' INT
  trap 'rm -f "$err" "$hdr" "$bodyf"; exit 143' TERM
  for try in 1 2 3; do
    : > "$hdr"
    out="$(printf '%s\n' "$cfg" | curl "${args[@]}" -w '\n%{http_code}' 2>"$err")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    # Only reads are repeated: a POST that timed out may have started a build already.
    case "$code" in
      429) [ "$try" -lt 3 ] && { sleep "$(netlify_wait "$try" "$hdr")"; continue; } ;;
      5*|000) [ "$method" = GET ] && [ "$try" -lt 3 ] && { sleep $((try * 2 + RANDOM % 3)); continue; } ;;
    esac
    break
  done
  [ "$code" != 000 ] || out="$(tail -n 1 "$err")"
  # The doctor asks for the headers (rate limit) with NETLIFY_HEADERS=<file>.
  [ -z "${NETLIFY_HEADERS:-}" ] || cp "$hdr" "$NETLIFY_HEADERS" 2>/dev/null || true
  rm -f "$err" "$hdr" ${bodyf:+"$bodyf"}
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  if [[ "$code" != 2* ]]; then
    local hint="" fix="deploys netlify set-key" msg
    [ -n "${NETLIFY_AUTH_TOKEN:-}" ] && fix="check NETLIFY_AUTH_TOKEN in the environment"
    case "$code" in
      000) hint=" (no answer: network or timeout)";;
      401|403) hint=" (the Netlify token is wrong or expired: $fix)";;
      404) hint=" (not found: renamed or deleted?)";;
      422) hint=" (Netlify refused it)";;
      429) hint=" (rate limit: try again in a minute)";;
      5*) hint=" (Netlify had a problem: try again later)";;
    esac
    msg="$(printf '%s' "$out" | jq -r '.message // .error // empty' 2>/dev/null)" || msg=""
    # Not JSON (curl's own error, a proxy's HTML page): its first 200 characters, on one line.
    [ -n "$msg" ] || msg="$(printf '%s' "$out" | tr '\n\r\t' '   ' | cut -c1-200)"
    local shown="${path%%\?*}"; case "$shown" in http*) shown="(build hook)";; esac
    echo "Netlify $method $shown -> HTTP $code$hint${msg:+: $msg}" >&2
    return 1
  fi
  printf '%s' "$out"
}

netlify_sites() {
  local base="/sites?filter=all&per_page=100"
  # DEPLOYS_NETLIFY_ACCOUNT=<account slug>: only that team's sites (/{slug}/sites), not every team the token can see.
  if [ -n "${DEPLOYS_NETLIFY_ACCOUNT:-}" ]; then
    case "$DEPLOYS_NETLIFY_ACCOUNT" in *[!A-Za-z0-9_-]*) echo "Netlify: \"$DEPLOYS_NETLIFY_ACCOUNT\" is not an account slug" >&2; return 1 ;; esac
    base="/$DEPLOYS_NETLIFY_ACCOUNT/sites?per_page=100"
  fi
  http_numbered_pages Netlify sites . 'length >= 100' netlify_sites_page "$base"
}
netlify_sites_page() { netlify_call GET "$1&page=$2"; }

# A site by name, custom domain or id. Two sites never share a name on Netlify.
netlify_id_of() {
  local n="$1" id
  # A site id (a UUID) needs no listing of every site; a wrong one fails at the next call.
  if [[ "$n" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then echo "$n"; return 0; fi
  id="$(netlify_sites | jq -r --arg n "$n" '.[] | select(.id==$n or .site_id==$n or .name==$n or .custom_domain==$n) | .id')" || return 2
  case "$id" in *$'\n'*) echo "Netlify: several sites match \"$n\": $(echo "$id" | tr '\n' ' '). Name one by its id." >&2; return 1 ;; esac
  [ -n "$id" ] || { echo "No Netlify site named \"$n\". See: deploys netlify list" >&2; return 1; }
  echo "$id"
}
# A site id (a UUID, what watch passes every 6 s) as it is, without reading every site again.
# Not for _has: there "exists" must be asked, and a UUID could be another provider's.
netlify_id_fast() {
  # The whole UUID, as the strict check of _id_of: the loose glob let any text (/../) into an API path.
  if [[ "$1" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then echo "$1"; else netlify_id_of "$1"; fi
}

# jq definitions shared by the readers below.
NETLIFY_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif test("^(new|enqueued|accepted|pending_review)$") then "queued"
    elif . == "ready" then "ready"
    elif test("^(error|rejected|failed)$") then "failed"
    elif test("^(canceled|cancelled|skipped)$") then "canceled"
    elif test("^(building|uploading|uploaded|preparing|prepared|processing|processed|retrying)$") then "building"
    else null end;
  # A build our ignore rule (or "no content change") skipped: not a deploy anyone paid for.
  def skipped: (.skipped == true) or (.state == "skipped")
    or ((.error_message // "") | test("no content change|^skipped"; "i"));
  # GitHub: owner/name. GitLab, Bitbucket: host/path, so the git-host code asks the right host
  # (cutting the host made gitlab.com/g/n look like the GitHub repo g/n).
  def host_slug: (. // "") | sub("\\.git$";"") | sub("/$";"")
    | if test("^https?://(www\\.)?github\\.com/") then sub("^https?://(www\\.)?github\\.com/";"")
      elif test("^https?://[^/]*(gitlab|bitbucket)[^/]*/") then sub("^https?://";"")
      else null end | if . == "" then null else . end;
  def repo_of: (.build_settings.repo_url // null) | host_slug;
  def deploy_out: {id, state, phase:(.state | phase),
    url:(.deploy_ssl_url // .deploy_url // null),
    dashboardUrl:(if .admin_url and .id then "\(.admin_url)/deploys/\(.id)" else null end),
    sha:(.commit_ref // null), msg:((.title // null) | if . then split("\n")[0] else null end),
    createdAt:(.created_at | t), error:(.error_message // null)};
'

# One of our ignore lines, exactly (spaces aside), in the [build] section of a netlify.toml on stdin.
# A reversed test (-n) or one under [context.deploy-preview] does not turn pushes off.
netlify_rule_in_build() { [ "$(netlify_ignore_state)" = yes ]; }
# netlify_ignore_state: the same file as yes (our line), other (an ignore of its own) or none.
netlify_ignore_state() {
  # Three commands, each as a basic ("...", quotes escaped) or a literal ('...') TOML string; the website's guide
  # writes "test -z" as a literal one.
  local c want; want="$(for c in '[ -z "$INCOMING_HOOK_TITLE" ]' 'test -z "$INCOMING_HOOK_TITLE"' \
      '[ "$CONTEXT" = production ] && [ -z "$INCOMING_HOOK_TITLE" ]'; do
    printf "ignore='%s'\nignore=\"%s\"\n" "$c" "$(printf '%s' "$c" | sed 's/"/\\"/g')"
  done | tr -d ' \t')"
  # A TOML comment (# outside a string) after a header or after the rule does not count.
  local got; got="$(awk 'function nocomment(x,   i, c, q, out) {
         q = 0; out = ""
         for (i = 1; i <= length(x); i++) {
           c = substr(x, i, 1)
           if (q && c == "\\") { out = out c substr(x, i + 1, 1); i++; continue }
           if (c == "\"") q = !q
           else if (c == "#" && !q) break
           out = out c
         }
         return out
       }
       { $0 = nocomment($0) }
       /^[[:space:]]*\[/ { s = $0; gsub(/[[:space:]]/, "", s); inb = (s == "[build]"); next }
       inb { l = $0; gsub(/[[:space:]]/, "", l); print l }')"
  if grep -qxF "$want" <<<"$got"; then echo yes; elif grep -q '^ignore=' <<<"$got"; then echo other; else echo none; fi
}

# Look for our ignore line in the repo's netlify.toml. yes | no | unknown. The file in the base directory comes first: an
# ignore of its own there counts, whatever the one in the root says, and when it cannot be read the answer stays open.
netlify_rule_in_repo() {
  local repo="$1" ref="$2" base="${3:-}" p raw got=0 flaky=0 st
  if declare -F githost_of >/dev/null 2>&1 && [ "$(githost_of "$repo")" = gitlab ]; then netlify_rule_in_gitlab "$@"; return; fi
  type -P gh >/dev/null 2>&1 || { echo unknown; return; }
  for p in ${base:+"${base%/}/netlify.toml"} netlify.toml; do
    # Only "not there" (404) says the file is missing; any other failure leaves the answer open.
    raw="$(gh api "repos/$repo/contents/$p?ref=$(jq -rn --arg r "$ref" '$r|@uri')" 2>&1)" \
      || { case "$raw" in *"HTTP 404"*) continue ;; *) flaky=1; break ;; esac; }
    got=1
    st="$(echo "$raw" | jq -r '.content // empty' | tr -d '\n' | b64d 2>/dev/null | netlify_ignore_state)"
    case "$st" in yes) echo yes; return ;; other) echo no; return ;; esac
  done
  # Not found in a readable file is "no"; nothing readable at all may still be a gh problem.
  [ "$flaky" = 0 ] || { echo unknown; return; }
  if [ "$got" = 1 ]; then echo no; else
    gh api "repos/$repo" >/dev/null 2>&1 && echo no || echo unknown
  fi
}

# The same for a repo on GitLab (glab, or GITLAB_TOKEN; docs/GITLAB.md). GitLab answers 404 for a private project the
# token cannot see too, so "no" needs the project itself to be readable.
netlify_rule_in_gitlab() {
  local host id p raw flaky=0 enc st
  read -r host id < <(gitlab_project "$1")
  enc="$(gitlab_enc "$2")"
  for p in ${3:+"${3%/}/netlify.toml"} netlify.toml; do
    raw="$(gitlab_api "$host" "projects/$id/repository/files/$(gitlab_enc "${p#/}")?ref=$enc" 2>&1)" \
      || { case "$raw" in *"HTTP 404"*) continue ;; *) flaky=1; break ;; esac; }
    st="$(printf '%s' "$raw" | jq -r '.content // empty' 2>/dev/null | tr -d '\n' | b64d 2>/dev/null | netlify_ignore_state)"
    case "$st" in yes) echo yes; return ;; other) echo no; return ;; esac
  done
  if [ "$flaky" = 0 ] && gitlab_api "$host" "projects/$id" >/dev/null 2>&1; then echo no; else echo unknown; fi
}

# ---------- the contract ----------

# Compact (jq -c): deploys greps it (meta_flag, meta_str, key_of). Contract fields: id, label,
# noun, defaultOn, keyEnv (an array), keychain, caps (docs/PROVIDERS.md). Off by default.
netlify_meta() {
  # printf, not jq: deploys reads it without jq (doctor, meta_str, key_of).
  printf '{"id":"netlify","label":"Netlify","noun":"site","deployMeans":"build","defaultOn":false,"keyEnv":["NETLIFY_AUTH_TOKEN"],"keychain":"%s","onDryRun":true,"caps":{"off":true,"sha":false,"cancel":true,"rollback":true,"logs":false,"preview":true}}\n' "$NETLIFY_KEYCHAIN"
}

# Usable without asking anyone: tools there and a token found (not checked against Netlify).
netlify_ready() {
  command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && netlify_key >/dev/null 2>&1
}

netlify_has() { netlify_id_of "$1" 2>/dev/null; }

# One site with its production deploys as {..site, _d:{deploys} | {fetchError}}, for netlify_json.
netlify_site_deploys() {
  local s="$1" id d
  id="$(echo "$s" | jq -r '.id')"
  if d="$(netlify_deploys_paged "$id" 50 2>&1)"; then
    # A 200 that is not a deploy list (a proxy's login page) is this site's error, not an
    # empty --argjson that breaks the whole list.
    d="$(echo "$d" | jq -c 'if type == "array" then {deploys:.} else error("no list") end' 2>/dev/null)" \
      || d="$(jq -nc '{fetchError:"Netlify answered without a deploy list"}')"
  else
    d="$(jq -nc --arg e "$d" '{fetchError:$e}')"
  fi
  # The deploys through stdin: up to 250 of them as one argument passed the argument limit.
  printf '%s\n%s\n' "$s" "$d" | jq -sc '.[0] + {_d:.[1]}'   # the site on stdin too: it can carry build env values
}

netlify_json() {
  local sites out s id repo ref base rule tmpd n=0 ttl _NETLIFY_KEY pids=()
  sites="$(netlify_sites)" || die "Could not list Netlify sites"
  # The token once, for the reads below (they run eight at a time).
  _NETLIFY_KEY="$(netlify_key)" || die "Could not list Netlify sites"
  # A site turned off here whose rule is not confirmed yet: look again (the PR may be merged now),
  # at most every DEPLOYS_NETLIFY_RULE_TTL seconds (default 600) per site: a PR that is never
  # merged must not cost 1-3 GitHub calls on every refresh. A confirmed rule is read again once a
  # day (the line may be removed later); only a clear "no" takes the confirmation back.
  ttl="${DEPLOYS_NETLIFY_RULE_TTL:-600}"
  if [ -z "${DEPLOYS_NO_GITHUB:-}" ]; then
    while IFS=$'\t' read -r id repo ref base; do
      [ -n "$id" ] && [ "$repo" != null ] || continue
      rule="$(netlify_rule_in_repo "$repo" "$ref" "$base")"
      netlify_hooks_edit --arg id "$id" --arg rule "$rule" '.[$id] |= (.ruleCheckedAt = (now|floor)
        | if $rule == "yes" and .rule != true then .rule = true | .ruleAt = (now|floor)
          elif $rule == "no" and .rule == true then .rule = false | del(.ruleAt) else . end)' || true
    done < <(echo "$sites" | jq -r --slurpfile hs "$(netlify_hooks_file)" --argjson ttl "$ttl" "$NETLIFY_JQ"'
      ($hs[0] // {}) as $h | .[] | select($h[.id] and ($h[.id] as $e | if $e.rule == true then (now - ([$e.ruleCheckedAt, $e.ruleAt] | max // 0)) >= 86400
        else (now - ($e.ruleCheckedAt // 0)) >= $ttl end))
      | [.id, (repo_of // "null"), (.build_settings.repo_branch // "main"), (.build_settings.base // "")] | @tsv')
  fi
  # The deploys of every site, eight at a time (one after another took seconds to minutes for
  # 40 sites), one file each, read once at the end.
  par_tmp tmpd
  # DEPLOYS_PARALLEL counts here too (parallel_limit, lib/http.sh); 8 by default.
  local lim=8; ! declare -F parallel_limit >/dev/null || lim="$(parallel_limit 8)"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    n=$((n + 1))
    ( netlify_site_deploys "$s" > "$tmpd/$n.json" \
        || printf '%s' "$s" | jq -c '. + {_d:{fetchError:"could not read the deploys of this site"}}' > "$tmpd/$n.json" ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(echo "$sites" | jq -c '.[]')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"} || true
  # (no file at all is an empty list; an answer jq cannot read is an error, not "no deploys")
  out="$({ cat "$tmpd"/*.json 2>/dev/null || true; } | jq -s '.')" || { par_tmp_rm "$tmpd"; die "Netlify: could not read the answers"; }
  par_tmp_rm "$tmpd"
  echo "$out" | jq --slurpfile hs "$(netlify_hooks_file)" "$NETLIFY_JQ"'
    ($hs[0] // {}) as $h | [ .[] | ($h[.id] // {}) as $hk | (.build_settings // {}) as $b
      | ((._d.deploys // []) | map(select(skipped | not))) as $ds
      | ($ds[0] // {}) as $new | (.published_deploy // {}) as $live
      | {name, id,
         auto:((repo_of != null) and ($hk.rule != true)),
         paused:($b.stop_builds == true),
         # A hook made for another branch (the production branch changed since) builds the old
         # one: not deployable until autodeploy-off moves it.
         deployable:((repo_of != null) and ($hk.url != null) and ($hk.rule == true) and ($b.stop_builds != true)
           and (($hk.ref // null) == null or $hk.ref == ($b.repo_branch // "main"))),
         repo:repo_of, ref:($b.repo_branch // null), rootDir:($b.base // "" | if . == "" then null else . end),
         domain:(.custom_domain // ((.ssl_url // .url // "") | sub("^https?://";"") | if . == "" then null else . end)),
         url:(.ssl_url // .url // null), dashboardUrl:(.admin_url // null),
         lastAt:(($new.published_at // $new.created_at) | t), lastState:($new.state // null),
         liveAt:(($live.published_at // $live.created_at) | t),
         lastSha:($live.commit_ref // null),
         lastMsg:(($live.title // null) | if . then split("\n")[0] else null end),
         fetchError:(._d.fetchError // null), phase:($new.state // null | phase),
         latestId:($new.id // null), latestSha:($new.commit_ref // null)} ]
    | sort_by((.name // "") | ascii_downcase)'
}

# netlify_off <site> [--rule-added]: build hook + the netlify.toml step. --rule-added records the
# rule by hand for repos gh cannot read (GitLab, Bitbucket, a private repo without access).
# netlify_on <site>|--all [--dry-run]: take our build hook away again. The ignore rule lives in the repo's
# netlify.toml, which only you can change: the step is named.
# shellcheck source=../lib/onmany.sh
declare -F on_many >/dev/null || [ ! -f "${BASH_SOURCE[0]%/*}/../lib/onmany.sh" ] || . "${BASH_SOURCE[0]%/*}/../lib/onmany.sh"
netlify_on() { on_many netlify "Netlify" netlify_on_one "$(jq -r 'keys[]' "$(netlify_hooks_file)" 2>/dev/null)" "$@"; }
netlify_on_one() {
  local site="$1" id rec hook repo ref base rule
  id="$(netlify_id_of "$site")" || die "Netlify site $site not found"
  rec="$(jq -c --arg id "$id" '.[$id] // empty' "$(netlify_hooks_file)")"
  [ -n "$rec" ] || { echo "Netlify: $site was not switched off by this tool; nothing to do."; return 0; }
  hook="$(printf '%s' "$rec" | jq -r '.hookId // empty')"
  case "$hook" in *[!A-Za-z0-9_-]*) hook="" ;; esac
  # A hook that is already gone (removed in the dashboard) is what `on` wants: 404 goes on.
  local err=""
  [ -z "$hook" ] || err="$(netlify_call DELETE "/sites/$id/build_hooks/$hook" 2>&1 >/dev/null)" \
    || case "$err" in *"-> HTTP 404"*) ;; *) die "Netlify: could not remove the build hook of $site: $err" ;; esac
  repo="$(printf '%s' "$rec" | jq -r '.repo // "the repo"')"; ref="$(printf '%s' "$rec" | jq -r '.ref // "main"')"; base="$(printf '%s' "$rec" | jq -r '.base // ""')"
  rule="$(printf '%s' "$rec" | jq -r '.rule == true')"
  netlify_hooks_edit --arg id "$id" 'del(.[$id])' || die "Netlify: could not update the hooks file"
  echo "Netlify: the build hook of $site is removed."
  if [ "$rule" = true ]; then
    echo "One step left: remove this line (or your production-only variant) from ${base:+$base/}netlify.toml in $repo ($ref), or pushes are still skipped:"
    echo "    $NETLIFY_IGNORE_LINE"
  fi
}
netlify_cli_autodeploy_on() { netlify_on "$@"; }

netlify_off() {
  # --all (docs/PROVIDERS.md): every site, one by one. One that fails does not stop the rest;
  # they are counted and the exit code says so. The list first, on its own: a failed read stops here.
  if [ "${1:-}" = --all ]; then
    local _names _n _name _bad=0 _left=""
    _names="$(netlify_sites | jq -r '.[] | select(.id) | "\(.id)\t\(.name // .id)"')" || die "Netlify: could not list the sites"
    while IFS=$'\t' read -r _n _name; do
      [ -n "$_n" ] || continue
      ( netlify_off_one "$_n" ) || { _bad=$((_bad + 1)); continue; }
      # Exit 0 also with "one step left": without the rule in netlify.toml every push still builds.
      [ "$(jq -r --arg id "$_n" '.[$id].rule == false' "$(netlify_hooks_file)" 2>/dev/null)" != true ] || _left="$_left${_left:+, }$_name"
    done <<< "$_names"
    [ -z "$_left" ] || echo "Netlify: pushes still build for $_left, until the line is in netlify.toml (see above)." >&2
    [ "$_bad" = 0 ] || die "$_bad Netlify site$([ "$_bad" = 1 ] || echo s) could not be switched off (see above); the others are done"
    [ -z "$_left" ] || return 1
    echo "Done. No Netlify site deploys on push any more."
    return 0
  fi
  netlify_off_one "$@"
}

netlify_off_one() {
  local site="$1" by_hand="${2:-}" id info hooks hook url repo ref base rule
  id="$(netlify_id_of "$site")" || die "Netlify site $site not found"
  info="$(netlify_call GET "/sites/$id")" || die "Netlify: could not read $site"
  repo="$(echo "$info" | jq -r "$NETLIFY_JQ"'repo_of // empty')"
  ref="$(echo "$info" | jq -r '.build_settings.repo_branch // "main"')"
  base="$(echo "$info" | jq -r '.build_settings.base // empty')"
  [ -n "$repo" ] || { echo "Netlify: $site has no linked repo, so a push cannot deploy it (and a build hook cannot either)."; return 0; }
  [ "$(echo "$info" | jq '.build_settings.stop_builds == true')" = true ] \
    && echo "Netlify: builds are stopped for $site (Project configuration > Developer settings > Continuous deployment). That also stops our build hook: turn \"Stop builds\" off again."

  hooks="$(netlify_call GET "/sites/$id/build_hooks")" || die "Netlify: could not read the build hooks of $site"
  hook="$(echo "$hooks" | jq -c --arg t "$NETLIFY_HOOK_TITLE" '[.[] | select(.title==$t)][0] // empty')"
  if [ -z "$hook" ]; then
    hook="$(netlify_call POST "/sites/$id/build_hooks" "$(jq -nc --arg t "$NETLIFY_HOOK_TITLE" --arg b "$ref" '{title:$t, branch:$b}')")" \
      || die "Netlify: could not create a build hook for $site"
    echo "Netlify: created the build hook \"$NETLIFY_HOOK_TITLE\" for $site"
  fi
  # Made for another branch (the production branch changed since): it would build the old one.
  # Moved to the branch in place (PUT), so its URL stays.
  if [ "$(echo "$hook" | jq -r --arg b "$ref" '(.branch // $b) != $b')" = true ]; then
    netlify_call PUT "/sites/$id/build_hooks/$(echo "$hook" | jq -r '.id')" "$(jq -nc --arg t "$NETLIFY_HOOK_TITLE" --arg b "$ref" '{title:$t, branch:$b}')" >/dev/null \
      || die "Netlify: could not move the build hook of $site to $ref"
    hook="$(echo "$hook" | jq -c --arg b "$ref" '.branch = $b')"
    echo "Netlify: the build hook of $site now builds $ref"
  fi
  url="$(echo "$hook" | jq -r '.url // empty')"
  [ -n "$url" ] || die "Netlify: the build hook of $site has no URL"

  if [ "$by_hand" = --rule-added ]; then rule=yes; else rule="$(netlify_rule_in_repo "$repo" "$ref" "$base")"; fi
  # The hook (its URL is a secret) reaches jq through the environment, not as an argument `ps` shows.
  DEPLOYS_NETLIFY_HOOK="$hook" netlify_hooks_edit --arg id "$id" --arg r "$repo" --arg ref "$ref" --arg base "$base" --arg rule "$rule" \
    '(env.DEPLOYS_NETLIFY_HOOK | fromjson) as $hk | .[$id] = ((.[$id] // {}) + {hookId:$hk.id, url:$hk.url, repo:$r, ref:$ref, base:$base, rule:($rule=="yes")}
      + (if $rule=="yes" then {ruleAt:(now|floor)} else {} end) + {offAt:(.[$id].offAt // (now|floor))})' \
    || die "Netlify: could not save the build hook of $site"

  if [ "$rule" = yes ]; then
    echo "Netlify: $site no longer deploys on push (the ignore rule is in $repo). Deploy with: deploys netlify deploy $site"
    return 0
  fi
  cat <<EOF
Netlify: one step left for $site. Netlify's API cannot turn off "build on push" without also
blocking our own deploys, so the switch goes into the repo. Add this to ${base:+$base/}netlify.toml in $repo ($ref):

  [build]
    $NETLIFY_IGNORE_LINE

Why: Netlify runs the ignore command before every build and skips the build when it exits 0.
INCOMING_HOOK_TITLE is only set when a build hook started the build, so pushes (and deploy
previews) are skipped; "deploys netlify deploy" posts to the hook and builds.
If netlify.toml already has a [build] section, add only the ignore line to it.

On Netlify's credit-based plans deploy previews and branch deploys cost no credits; only a
production deploy does. There, use this line instead: it skips only production builds from pushes.
    $NETLIFY_IGNORE_PROD_LINE
On older plans billed by build minutes every build costs minutes, so the first line saves more.

To keep deploy previews for one branch (or for pull requests), let the rule build there:
  [context.deploy-preview]
    ignore = "exit 1"        # every pull request preview builds again
  [context.staging]
    ignore = "exit 1"        # only the branch "staging"
On a minute-based plan each such build costs minutes again.
EOF
  local how=gh; case "$repo" in *.*/*/*) how="glab or GITLAB_TOKEN" ;; esac
  case "$rule" in
    no) echo "Not found in $repo yet. Once it is on $ref, run: deploys netlify autodeploy-off $site" ;;
    *) echo "Could not read $repo with $how. Once the line is on $ref, run: deploys netlify autodeploy-off $site --rule-added" ;;
  esac
}

# netlify_deploy_json <site> [--no-cache] [--preview --branch <b>] — post to the hook, then find the deploy it started.
# A branch deploy is the hook's own `?trigger_branch=<b>&trigger_title=…` (the site needs Branch deploys on for that branch).
netlify_deploy_json() {
  local site="$1" id hk before list new lock="" i polls hurl nocache="" preview="" branch="" enc="" sep="?"
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview|preview) preview=1 ;;
      --branch) branch="${2:-}"; [ $# -ge 2 ] || die "--branch needs a branch name"; shift ;;
      --sha) die "Netlify cannot deploy a given commit: a build hook always builds the newest commit of the branch" ;;
      --no-cache) nocache=1 ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <site> [--no-cache] [--preview --branch <b>]" ;;
    esac; shift
  done
  [ -z "$preview" ] || [ -n "$branch" ] || die "Netlify: a preview is a branch deploy; say which branch: --preview --branch <b> (the site needs Branch deploys on for it)"
  [ -z "$branch" ] || [ -n "$preview" ] || die "Netlify: --branch starts a branch deploy, not a production deploy; add --preview"
  if [ -n "$branch" ]; then
    # What goes into the hook's URL: no option look-alike, no character that needs more than %-escaping of "/".
    [[ "$branch" =~ ^[A-Za-z0-9_][A-Za-z0-9_./-]*$ ]] || die "Netlify: \"$branch\" is not a branch name"
    enc="${branch//\//%2F}"
  fi
  id="$(netlify_id_of "$site")" || die "Netlify site $site not found"
  hk="$(jq -c --arg id "$id" '.[$id] // empty' "$(netlify_hooks_file)")"
  [ -n "$hk" ] && [ "$(echo "$hk" | jq -r '.url // empty')" != "" ] \
    || die "$site has no build hook yet. Run: deploys netlify autodeploy-off $site"
  [ "$(echo "$hk" | jq '.rule == true')" = true ] \
    || die "$site is not deployable yet: the netlify.toml ignore rule was not found. Run: deploys netlify autodeploy-off $site"
  # A preview of the production branch is a production build: the branch must be known and must differ from it.
  if [ -n "$branch" ]; then
    local prodbr
    prodbr="$(netlify_call GET "/sites/$id" 2>/dev/null | jq -r '.build_settings.repo_branch // empty' 2>/dev/null)" || prodbr=""
    [ -n "$prodbr" ] || die "Netlify: the production branch of $site could not be read, so a preview of \"$branch\" is not started"
    [ "$prodbr" != "$branch" ] || die "Netlify: \"$branch\" is the production branch of $site: that is a production deploy, not a preview"
  fi
  # "Lock publishing" in Netlify: the build runs, but the live site keeps the old one. Say so
  # before starting; a read that fails is no reason to stop the deploy.
  if netlify_call GET "/sites/$id" 2>/dev/null | jq -e '.published_deploy.locked == true' >/dev/null 2>&1; then
    echo "Netlify: publishing is locked for $site. The build will not go live until you unlock it: deploys netlify unlock $site --yes" >&2
  fi
  if declare -F start_lock >/dev/null; then lock="$(start_lock "netlify-$id")" || exit 1; fi
  # The deploys that exist before the call: the new one is the first id not among them. Ids, not
  # times, so a clock that is off by a minute cannot pick an old deploy.
  before="$(netlify_call GET "/sites/$id/deploys?per_page=20")" || { rm -f "$lock"; die "Netlify: could not read the deploys of $site"; }
  before="$(echo "$before" | jq -ce '[.[].id]' 2>/dev/null)" || { rm -f "$lock"; die "Netlify: the deploys of $site came back without a list"; }
  hurl="$(echo "$hk" | jq -r '.url')"
  # clear_cache=true: the build hook starts the build without the cached dependencies.
  case "$hurl" in *\?*) sep="&" ;; esac
  if [ -n "$nocache" ]; then hurl="$hurl${sep}clear_cache=true"; sep="&"; fi
  if [ -n "$enc" ]; then hurl="$hurl${sep}trigger_branch=$enc&trigger_title=deploy-center"; fi
  start_post netlify_call POST "$hurl" '{"source":"deploy-center"}' >/dev/null \
    || { start_unlock "$lock"; die "Netlify: the build hook of $site did not take the deploy"; }
  polls="${DEPLOYS_NETLIFY_POLLS:-15}"
  for ((i = 0; i < polls; i++)); do
    list="$(netlify_call GET "/sites/$id/deploys?per_page=5" 2>/dev/null)" || list="[]"
    # Not the first unknown id: a deploy preview or another branch can start at the same moment.
    new="$(echo "$list" | jq -c --argjson b "$before" --arg br "$branch" "$NETLIFY_JQ"'[.[] | select((.id as $x | $b | index($x) | not) and (skipped | not)
        and (if $br == "" then (.context // "production") == "production" else (.branch // $br) == $br end))] | first // empty | deploy_out')"
    [ -n "$new" ] && { echo "$new" | jq '{id, url, state, phase}'; return 0; }
    sleep 2
  done
  # The hook took it; Netlify has not listed the build yet. Not an error: it will start.
  echo "Netlify: the deploy of $site was accepted but has not shown up yet" >&2
  jq -n '{id:null, url:null, state:"enqueued", phase:"queued"}'
}

# The deploy as JSON (for people and for logs): {id, state, phase, url, dashboardUrl, sha, msg, ...}.
# netlify_status_json [<site>] <deploy-id>
netlify_status_json() {
  local d="${2:-$1}" out
  case "$d" in ''|*[!A-Za-z0-9_-]*) die "Netlify: \"$d\" is not a deploy id" ;; esac
  out="$(netlify_call GET "/deploys/$d")" || die "Netlify: could not read deploy $d"
  echo "$out" | jq "$NETLIFY_JQ"'deploy_out'
}

# netlify_deploys_paged <site id> <per_page>: the production deploys, newest first. A page that
# is all "skipped" (the ignore rule skips many pushes) says nothing about the site, so the next
# page is read too, up to 5 pages, until one has a deploy that was not skipped.
netlify_deploys_paged() {
  local id="$1" n="$2" page=1 acc="[]" chunk q
  while [ "$page" -le 5 ]; do
    q=""; [ "$page" -gt 1 ] && q="&page=$page"
    chunk="$(netlify_call GET "/sites/$id/deploys?production=true&per_page=$n$q")" || return 1
    if ! echo "$chunk" | jq -e 'type == "array"' >/dev/null 2>&1; then
      # Page 1 not a list: hand it back as it is (the caller reports it); later pages: stop here.
      [ "$page" -eq 1 ] && { printf '%s' "$chunk"; return 0; }
      break
    fi
    acc="$(printf '%s\n%s' "$acc" "$chunk" | jq -cs '.[0] + .[1]')"
    [ "$(echo "$chunk" | jq 'length')" -ge "$n" ] || break
    # "skipped" as the rest of this file means it: "no content change" cancels count too
    [ "$(echo "$chunk" | jq "$NETLIFY_JQ"'[.[] | select(skipped | not)] | length')" -eq 0 ] || break
    page=$((page + 1))
  done
  printf '%s' "$acc"
}

# The newest production deploy that was not skipped by the ignore rule, as JSON (null: none).
netlify_latest_json() {
  local id out
  id="$(netlify_id_fast "$1")" || die "Netlify site $1 not found"
  out="$(netlify_deploys_paged "$id" 20)" || die "Netlify: could not read the deploys of $1"
  echo "$out" | jq "$NETLIFY_JQ"'map(select(skipped | not)) | .[0] // null | if . then deploy_out else null end'
}

# The contract (watch, deploy --wait): deployId<TAB>phase<TAB>state, "none" when there is none.
NETLIFY_TSV='if . == null then "none\t\tnone" else "\(.id // "none")\t\(.phase // "")\t\(.state // "?")" end'
# A failed or empty read fails here (a pipe would hide it and print nothing with exit 0).
netlify_status() { local j; j="$(netlify_status_json "$@")" || return 1; [ -n "$j" ] || { echo "Netlify: no answer for the deploy" >&2; return 1; }; printf '%s\n' "$j" | jq -r "$NETLIFY_TSV"; }
netlify_latest() { local j; j="$(netlify_latest_json "$@")" || return 1; [ -n "$j" ] || { echo "Netlify: no answer for the latest deploy" >&2; return 1; }; printf '%s\n' "$j" | jq -r "$NETLIFY_TSV"; }
# `deploys netlify status|latest` keeps printing the JSON.
netlify_cli_status() { netlify_status_json "$@"; }
netlify_cli_latest() { netlify_latest_json "$@"; }

# netlify_cli_previews <site>: the deploy previews of pull requests, newest per pull request:
# [{id, pr, branch, url, state, phase, at, title}]. Netlify does not say whether the PR is still
# open; the list is what the newest 50 preview deploys hold (`deploy-previews`, the API's documented filter;
# https://open-api.netlify.com/#tag/deploy/operation/listSiteDeploys).
netlify_cli_previews() {
  local id out
  id="$(netlify_id_of "${1:?site}")" || die "Netlify site $1 not found"
  out="$(netlify_call GET "/sites/$id/deploys?per_page=50&deploy-previews=true")" || die "Netlify: could not read the deploys of $1"
  # A skipped preview (the ignore rule) does not hide the working one of the same PR.
  echo "$out" | jq "$NETLIFY_JQ"'[.[] | select(.context == "deploy-preview" and (skipped | not)) | {id, pr:(.review_id // null), branch:(.branch // null),
      url:(.deploy_ssl_url // .deploy_url // null), state, phase:(.state | phase), at:(.created_at | t), title:(.title // null)}]
    | group_by(.pr // .id) | map(max_by(.at // 0)) | sort_by(-(.at // 0))'
}

# netlify_previews <site id>: [{id, createdAt, url, branch, protected}] of the finished deploy previews and branch
# deploys, for `deploys prune` (never production; the published deploy and the newest of each branch deploy stay).
netlify_previews() {
  local id site pub page=1 chunk all=""
  id="$(netlify_id_fast "${1:?site}")" || return 1
  site="$(netlify_call GET "/sites/$id")" || return 1
  pub="$(printf '%s' "$site" | jq -r '.published_deploy.id // ""')"
  while :; do
    chunk="$(netlify_call GET "/sites/$id/deploys?per_page=100&page=$page")" || return 1
    printf '%s' "$chunk" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Netlify: no deploy list in the answer" >&2; return 1; }
    all="$all$(printf '%s' "$chunk" | jq -c --arg p "$pub" "$NETLIFY_JQ"'.[] | select((.context == "deploy-preview" or .context == "branch-deploy")
        and (.state == "ready" or .state == "error") and .id != $p)
      | {id, createdAt:(.created_at | t), url:(.deploy_ssl_url // .deploy_url // null), branch:(.branch // null), context}')"$'\n'
    [ "$(printf '%s' "$chunk" | jq length)" -ge 100 ] && [ "$page" -lt 30 ] || break
    page=$((page + 1))
  done
  printf '%s' "$all" | jq -sc 'sort_by(-(.createdAt // 0)) | ([.[] | select(.context == "branch-deploy")] | group_by(.branch) | map(max_by(.createdAt // 0).id)) as $live
    | map(. as $d | {id, createdAt, url, branch, protected: any($live[]; . == $d.id)})'
}

# netlify_preview_delete <site id> <deploy id>: 0 deleted, 1 failed.
netlify_preview_delete() {
  case "${2:-}" in ''|*[!A-Za-z0-9]*) echo "Netlify: \"${2:-}\" is not a deploy id" >&2; return 1 ;; esac
  netlify_call DELETE "/deploys/$2" >/dev/null
}

# netlify_history <site> <n>: the last n deploys, a table (WHEN (UTC), STATE, COMMIT, TRIGGER = context, TOOK).
netlify_history() {
  local n="${2:-20}"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  local id; id="$(netlify_id_of "$1")" || return 1
  netlify_call GET "/sites/$id/deploys?per_page=$n" | jq -r "$JQ_T"' def when: t | if . then strftime("%Y-%m-%d %H:%M") else null end; def took($a; $b): ($a | t) as $x | ($b | t) as $y | if $x and $y then "\($y - $x)s" else "" end;
    .[] | [(.created_at | when), (.state // "?"), ((.commit_ref // "")[0:7]), (.context // ""),
       (if .published_at then took(.created_at; .published_at) else "" end),
       ((.committer // "") | tostring | gsub("[^A-Za-z0-9._@+-]"; ""))]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\tBY\n'; cat) | table
}

# netlify_cancel [<site>] <deploy-id>
netlify_cancel() {
  local d="${2:-$1}"
  case "$d" in ''|*[!A-Za-z0-9_-]*) die "Netlify: \"$d\" is not a deploy id" ;; esac
  local out
  out="$(netlify_call POST "/deploys/$d/cancel")" || die "Netlify: could not cancel $d"
  [ "$(printf '%s' "$out" | jq -r '.state // ""' 2>/dev/null)" != ready ] || die "Netlify: deploy $d had already finished, nothing was canceled"
  jq -nc --arg d "$d" '{id:$d, state:"canceled", phase:"canceled", message:"Netlify: deploy \($d) canceled"}'
}

# Back to the ready production deploy before the one that is live. A restore publishes files
# Netlify already has: no build, no credits.
# netlify_rollback_target <site>: the deploy a rollback restores (reads only), as
# {id, sha, createdAt (epoch s), wasLive, liveId}. `deploys rollback --dry-run` shows it; netlify_rollback
# restores the same one.
netlify_rollback_target() {
  local id info live list t
  id="$(netlify_id_of "$1")" || die "Netlify site $1 not found"
  info="$(netlify_call GET "/sites/$id")" || die "Netlify: could not read $1"
  live="$(echo "$info" | jq -r '.published_deploy.id // empty')"
  list="$(netlify_call GET "/sites/$id/deploys?production=true&state=ready&per_page=20")" || die "Netlify: could not read the deploys of $1"
  # The list is newest first. Only deploys older than the live one count: a newer ready one is
  # what an earlier rollback went back from.
  # The live deploy not among the newest 20: the newest ready one may be what an earlier rollback left; refuse.
  if [ -n "$live" ] && ! echo "$list" | jq -e --arg live "$live" 'type == "array" and any(.[]; .id == $live)' >/dev/null 2>&1; then
    die "Netlify: the live deploy of $1 is not among the newest 20; nothing was rolled back (name the deploy to go back to)"
  fi
  # Not the live commit either: the build hook rebuilds the newest commit, so two deploys in a row often share it.
  t="$(echo "$list" | jq -c --arg live "$live" "$NETLIFY_JQ"'(map(.id) | index($live)) as $i
    | ([.[] | select(.id == $live) | .commit_ref // empty][0] // null) as $ls
    | (if $i == null then . else .[($i + 1):] end)
    # Never published (built while publishing was locked): it was never the live site, so it is no way back.
    | [.[] | select(.state=="ready" and .id != $live and ((has("published_at") | not) or .published_at != null) and ($ls == null or .commit_ref == null or .commit_ref != $ls))][0] // empty
    | {id, sha:(.commit_ref // null), createdAt:(.created_at | t), wasLive:true,
       liveId:(if $live == "" then null else $live end)}')"
  [ -n "$t" ] || die "Netlify: $1 has no earlier ready production deploy to go back to"
  printf '%s\n' "$t"
}

netlify_rollback() {
  local id prev="${2:-}" lock=""
  case "$prev" in *[!A-Za-z0-9_-]*) die "Not a deploy id: $prev" ;; esac
  id="$(netlify_id_of "$1")" || die "Netlify site $1 not found"
  # Held until it goes stale, and taken before the target is picked: a second run would count from
  # the new live deploy and go back one step further.
  if declare -F start_lock >/dev/null; then lock="$(start_lock "netlify-$id")" || exit 1; fi
  [ -n "$prev" ] || prev="$(netlify_rollback_target "$1" | jq -r .id)" || prev=""
  [ -n "$prev" ] || { rm -f "$lock"; exit 1; }
  start_post netlify_call POST "/sites/$id/deploys/$prev/restore" >/dev/null || { start_unlock "$lock"; die "Netlify: could not restore $prev"; }
  # A restore publishes files Netlify has: live at once, nothing builds.
  jq -nc --arg d "$prev" --arg s "$1" '{id:$d, state:"ready", phase:"ready", message:"Netlify: \($s) is back on deploy \($d)"}'
}

# Netlify's REST API has no build log (the dashboard streams it), so caps.logs is false. This
# refuses, and says what the API does say about the deploy, and where the full log is.
netlify_logs() {
  local site="$1" d="" out where
  shift
  # `deploys logs` calls <site> <lines> <deployId>, positional; --id <deploy> works too.
  while [ $# -gt 0 ]; do case "$1" in
    --id) [ $# -ge 2 ] || die "--id needs a deploy id"; d="$2"; shift 2 ;;
    -*) die "Unknown option $1. Usage: netlify_logs <site> [lines] [deployId | --id <deploy>]" ;;
    ''|*[!0-9]*) d="$1"; shift ;;
    *) shift ;;
  esac; done
  # No log through the API (caps.logs is false): refused as the contract says, with the state
  # and where the full log is.
  if [ -n "$d" ]; then out="$(netlify_status_json "$d" 2>/dev/null)" || out=null
  else out="$(netlify_latest_json "$site" 2>/dev/null)" || out=null; fi
  [ -n "$out" ] || out=null
  where="$(echo "$out" | jq -r 'if . == null then "the site dashboard" else "\(.dashboardUrl // "the site dashboard") (deploy \(.id): \(.state)\(if .error then " — " + .error else "" end))" end' 2>/dev/null)"
  die "Netlify cannot show a build log through its API. The full log: ${where:-the site dashboard}"
}

# deploys netlify lock|unlock <site> [--yes]: lock the published deploy (later builds do not go
# live) or unlock it again. Without --yes it only says what it would do.
netlify_publish_lock() {  # <lock|unlock> <site> [--yes]
  local what="$1" site="${2:-}" id info d want=true locked
  [ -n "$site" ] && [ "${site:0:1}" != - ] && [ "$#" -le 3 ] && { [ "$#" -lt 3 ] || [ "$3" = --yes ]; } \
    || die "Usage: deploys netlify $what <site> [--yes]"
  [ "$what" = lock ] || want=false
  id="$(netlify_id_of "$site")" || die "Netlify site $site not found"
  info="$(netlify_call GET "/sites/$id")" || die "Netlify: could not read $site"
  d="$(echo "$info" | jq -r '.published_deploy.id // empty')"
  case "$d" in ''|*[!A-Za-z0-9_-]*) die "Netlify: $site has no published deploy to $what" ;; esac
  locked="$(echo "$info" | jq -r '.published_deploy.locked == true')"
  if [ "$locked" = "$want" ]; then echo "Netlify: publishing of $site is already ${what}ed."; return 0; fi
  if [ "${3:-}" != --yes ]; then
    case "$what" in
      lock) echo "Would lock $site on deploy $d: later builds would not go live. Do it: deploys netlify lock $site --yes" ;;
      unlock) echo "Would unlock $site (deploy $d): new production deploys would publish again. Do it: deploys netlify unlock $site --yes" ;;
    esac
    return 0
  fi
  ! declare -F require_write >/dev/null || require_write "netlify $what"   # observer mode refuses it
  netlify_call POST "/deploys/$d/$what" >/dev/null || die "Netlify: could not $what $site"
  echo "Netlify: publishing of $site is ${what}ed (deploy $d)."
}
netlify_cli_lock() { netlify_publish_lock lock "$@"; }
netlify_cli_unlock() { netlify_publish_lock unlock "$@"; }

# netlify_url <site> [--dashboard]
netlify_url() {
  local id info
  id="$(netlify_id_of "$1")" || die "Netlify site $1 not found"
  info="$(netlify_call GET "/sites/$id")" || die "Netlify: could not read $1"
  if [ "${2:-}" = --dashboard ]; then echo "$info" | jq -r '.admin_url // empty'
  else echo "$info" | jq -r '.ssl_url // .url // empty'; fi
}

# The token on stdin. Tried against /user first, saved only when Netlify takes it.
netlify_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  # A key copied with a CR (Windows) or spaces around it: trimmed; spaces, quotes or a backslash inside are refused.
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys netlify set-key"
  key_shape_ok "$key" || die "That does not look like a Netlify token"
  ( NETLIFY_AUTH_TOKEN="$key"; key_of() { printf '%s' "$NETLIFY_AUTH_TOKEN"; }; netlify_call GET /user >/dev/null ) \
    || die "Netlify did not accept that token; nothing was saved"
  # On stdin to `security -i`, so the token is never an argument anyone can see.
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$NETLIFY_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Netlify token saved and working."
}

netlify_doctor() {
  local src="missing" ok=false err="" n=null hooks h rl=null
  if [ -n "${NETLIFY_AUTH_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${NETLIFY_AUTH_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$NETLIFY_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    h="$(mktemp)"
    if err="$(NETLIFY_HEADERS="$h" netlify_call GET /user 2>&1 >/dev/null)"; then ok=true; err=""
      n="$(netlify_sites 2>/dev/null | jq 'length' 2>/dev/null)" || n=null
    fi
    rl="$(netlify_ratelimit "$h")"; rm -f "$h"
  fi
  hooks="$(jq 'length' "$(netlify_hooks_file)" 2>/dev/null)" || hooks=0
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --argjson h "${hooks:-0}" \
    --argjson gh "$(type -P gh >/dev/null 2>&1 && echo true || echo false)" --argjson rl "${rl:-null}" \
    '{provider:"netlify", key:$src, tokenOk:$ok, error:(if $err == "" then null else $err end),
      sites:$n, hooks:$h, gh:$gh, expiresAt:null, rateLimit:$rl}'
}
