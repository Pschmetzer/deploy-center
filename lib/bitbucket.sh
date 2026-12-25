# shellcheck shell=bash
# lib/bitbucket.sh — Bitbucket Cloud (bitbucket.org) as a source: the same records lib/githost.sh
# writes for GitLab. Sourced by lib/githost.sh. See docs/BITBUCKET.md.
#
# Login: BITBUCKET_TOKEN (a repository or workspace access token), with BITBUCKET_EMAIL set an
# Atlassian API token of that account; else the keychain item `deploys bitbucket set-token` saved.
# The token goes to curl on stdin and only to api.bitbucket.org (and, for a clone, bitbucket.org).

BITBUCKET_KEYCHAIN="deploy-center-bitbucket"
BITBUCKET_API="https://api.bitbucket.org/2.0"

bitbucket_token() {
  if [ -n "${BITBUCKET_TOKEN:-}" ]; then printf '%s' "$BITBUCKET_TOKEN"; return 0; fi
  command -v security >/dev/null 2>&1 || return 0
  security find-generic-password -a "${USER:-$(id -un)}" -s "$BITBUCKET_KEYCHAIN" -w 2>/dev/null || true
}

# bitbucket_get <path or a "next" address of this API>: the body on stdout; on failure "bitbucket:
# HTTP <code>" on stderr, exit 1. Every call is a read; 429, 5xx and no answer are asked again.
bitbucket_get() {
  local url="$1" tok auth="" out code try cerr
  case "$url" in "$BITBUCKET_API"/*) ;; *://*) echo "bitbucket: that next page is not on api.bitbucket.org; not asked" >&2; return 1 ;; *) url="$BITBUCKET_API/$url" ;; esac
  tok="$(bitbucket_token)"
  # The token goes into a line of curl's config: a quote, backslash or line break would add a directive.
  case "$tok${BITBUCKET_EMAIL:-}" in *[\"\\]*|*[[:cntrl:]]*) echo "bitbucket: the token or BITBUCKET_EMAIL has a character it cannot have (quote, backslash or line break)" >&2; return 1 ;; esac
  if [ -n "$tok" ]; then
    if [ -n "${BITBUCKET_EMAIL:-}" ]; then auth="Basic $(printf '%s:%s' "$BITBUCKET_EMAIL" "$tok" | base64 | tr -d '\r\n')"; else auth="Bearer $tok"; fi
  fi
  cerr="$(umask 077; mktemp)"
  for try in 1 2 3; do
    out="$( { [ -z "$auth" ] || printf 'header = "Authorization: %s"\n' "$auth"; } \
      | curl -sS --proto "=https" --connect-timeout 10 --max-time 60 -H "Accept: application/json" -K - -w '\n%{http_code}' "$url" 2>"$cerr")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    case "$code" in 429|5*|000) if [ "$try" -lt 3 ]; then sleep $((try * 2)); continue; fi ;; esac
    break
  done
  if [[ "$code" != 2* ]]; then
    [ -n "$out" ] || out="$(tail -n 1 "$cerr" 2>/dev/null | cut -c1-200)"
    rm -f "$cerr"; echo "bitbucket: HTTP $code: $(printf '%s' "$out" | head -c 300)" >&2; return 1
  fi
  rm -f "$cerr"
  printf '%s' "$out"
}

# "repositories/<workspace>/<repo>" of a slug (bitbucket.org/workspace/repo).
bitbucket_repo() { githost_split_v "$1"; printf 'repositories/%s/%s' "$(gitlab_enc "${GITHOST_PATH%%/*}")" "$(gitlab_enc "${GITHOST_PATH#*/}")"; }

# bitbucket_pages <path> <max pages>: {values:[…], more:bool} over the "next" links.
bitbucket_pages() {
  local next="$1" max="$2" n=0 chunk all=""
  while [ -n "$next" ] && [ "$n" -lt "$max" ]; do
    chunk="$(bitbucket_get "$next")" || return 1
    printf '%s' "$chunk" | jq -e '(.values | type) == "array"' >/dev/null 2>&1 || { echo "bitbucket: an answer without a list" >&2; return 1; }
    all="$all"$'\n'"$(printf '%s' "$chunk" | jq -c .)"
    next="$(printf '%s' "$chunk" | jq -r '.next // empty')"; n=$((n + 1))
  done
  printf '%s\n' "$all" | jq -s -c --argjson more "$([ -n "$next" ] && echo true || echo false)" '{values:(map(.values) | add // []), more:$more}'
}

# The newest commit of a branch (or the commit itself): {sha, at, msg}.
bitbucket_commit() {  # bitbucket_commit <slug> <branch or sha>
  local r out
  r="$(bitbucket_repo "$1")"
  out="$(bitbucket_get "$r/commits?include=$(gitlab_enc "$2")&pagelen=1")" || return 1
  printf '%s' "$out" | jq -ce "$GITLAB_JQ"'.values[0] | select(.hash) | {sha:.hash, at:(.date | gldate), msg:((.message // "") | split("\n")[0])}'
}

# jq: a Bitbucket commit in the shape the rest reads.
# (a jq program: its $ names are jq's, not the shell's)
# shellcheck disable=SC2016
BITBUCKET_JQ='def bbwho: (.author.user.display_name // ((.author.raw // "") | sub("\\s*<.*$"; "")));
  def bbbot: {username:bbwho, author_email:((.author.raw // "") | (capture("<(?<e>[^>]*)>") | .e) // "")} | glbot;
  def bbpr: ((.message // "") | (capture("\\(pull request #(?<n>[0-9]+)\\)") | .n | tonumber) // null);
  def bbfiles: {files:[.[] | {filename:(.new.path // .old.path // ""), additions:(.lines_added // 0), deletions:(.lines_removed // 0)}]};'

bitbucket_head_of() {
  local repo="$1" ref="$2" out="$3" f c
  f="$out/$(githost_cache_name "$repo@$ref").json"
  if c="$(bitbucket_commit "$repo" "$ref" 2>"$f.err")"; then
    printf '%s' "$c" | jq -c --arg k "$repo@$ref" '{key:$k, value:{at, msg, sha}}' > "$f" 2>/dev/null || rm -f "$f"
  elif declare -F head_why >/dev/null; then
    jq -nc --arg k "$repo@$ref" --arg e "$(head_why "$f.err" Bitbucket | sed 's/(gh auth login)/(deploys bitbucket set-token)/')" '{key:$k, value:{error:$e}}' > "$f" 2>/dev/null || true
  fi
  rm -f "$f.err"
}

# What waits between the live commit and the branch, as pending_of writes it.
bitbucket_pending_of() {
  local repo="$1" base="$2" ref="$3" out="$4" key f r ahead behind head="" lv files="null"
  key="$repo@$base@$ref"; f="$out/$(githost_cache_name "$key").json"
  r="$(bitbucket_repo "$repo")"
  if ! ahead="$(bitbucket_pages "$r/commits?include=$(gitlab_enc "$ref")&exclude=$(gitlab_enc "$base")&pagelen=100" 5 2>"$f.err")"; then
    # A live commit that is gone answers 404: rewritten only when the branch itself can be read.
    if grep -q 'HTTP 404' "$f.err" && bitbucket_commit "$repo" "$ref" >/dev/null 2>&1; then
      jq -nc --arg k "$key" '{key:$k, value:{rewritten:true}}' > "$f"
    fi
    rm -f "$f.err"; return 0
  fi
  rm -f "$f.err"
  behind="$(bitbucket_pages "$r/commits?include=$(gitlab_enc "$base")&exclude=$(gitlab_enc "$ref")&pagelen=100" 1 2>/dev/null | jq '.values | length' 2>/dev/null)" || behind=""
  lv="$(bitbucket_commit "$repo" "$base" 2>/dev/null | jq -r '.at // empty')" || lv=""
  head="$(printf '%s' "$ahead" | jq -r '.values[0].hash // empty')"
  # The risk of the changed files, as on the other hosts.
  [ -z "$head" ] || files="$(bitbucket_pages "$r/diffstat/$head..$(gitlab_enc "$base")?pagelen=500" 1 2>/dev/null | jq -c "$BITBUCKET_JQ"'.values | bbfiles' 2>/dev/null)" || files=null
  printf '%s' "$ahead" | jq -c --arg k "$key" --arg bb "$behind" --arg lv "$lv" --argjson files "${files:-null}" "${RISK_DEF:-def risk: null;}$GITLAB_JQ$BITBUCKET_JQ"'
      (.values) as $c | ($bb | if . == "" then null else tonumber end) as $b
      | (if $files then ($files | risk) else null end) as $risk
      | {key:$k, value:{commits:($c | length),
          status:(if $b == null then null elif ($c | length) > 0 then (if $b > 0 then "diverged" else "ahead" end) elif $b > 0 then "behind" else "identical" end),
          behindBy:$b,
          authors:([$c[] | select(bbbot | not) | bbwho | select(. != "")] | reverse | reduce .[] as $a ([]; if index($a) then . else . + [$a] end) | .[0:10]),
          prs:([$c[] | bbpr // empty] | unique | length),
          partial:.more,
          oldestAt:((($c[0].hash as $h | landed($c; first($c[] | select(.hash == $h)) // null; .hash; .parents[0]?.hash)
              | .date | gldate) // ([$c[].date | gldate] | min)) as $o
            | if $o == null or $lv == "" then $o else [$o, ($lv | tonumber)] | max end), risk:$risk}}' > "$f" 2>/dev/null || rm -f "$f"
}

bitbucket_open_prs_of() {
  local repo="$1" out="$2" r all
  r="$(bitbucket_repo "$repo")"
  all="$(bitbucket_pages "$r/pullrequests?state=OPEN&pagelen=50" 10 2>/dev/null)" || return 0
  printf '%s' "$all" | jq -c --arg k "$repo" "$GITLAB_JQ"'{key:$k, value:{all:(.values | length), partial:.more,
      drafts:(.values | map(select(.draft)) | length), bots:(.values | map(select({username:(.author.display_name // "")} | glbot)) | length)}}' \
    > "$out/$(githost_cache_name "$repo").json" 2>/dev/null || true
}

# `deploys details`: the same JSON as for GitHub and GitLab.
bitbucket_details() {
  local repo="$1" base="${2:-}" ref="${3:-main}" r path dt sha cmperr=""
  r="$(bitbucket_repo "$repo")"; githost_split_v "$repo"; path="$GITHOST_PATH"
  dt="$(mktemp -d)"; echo '{"values":[]}' > "$dt/cmp"; echo '{"files":[]}' > "$dt/files"
  sha="$(bitbucket_commit "$repo" "$ref" 2>/dev/null | jq -r '.sha // empty')" || sha=""
  if [ -n "$base" ] && [ "$base" != null ]; then
    if bitbucket_pages "$r/commits?include=$(gitlab_enc "$ref")&exclude=$(gitlab_enc "$base")&pagelen=100" 3 > "$dt/cmp.t" 2>/dev/null; then
      mv "$dt/cmp.t" "$dt/cmp"
      [ -z "$sha" ] || bitbucket_pages "$r/diffstat/$sha..$(gitlab_enc "$base")?pagelen=500" 2 2>/dev/null \
        | jq -c "$BITBUCKET_JQ"'.values | bbfiles' > "$dt/files.t" 2>/dev/null && mv "$dt/files.t" "$dt/files" || true
    else cmperr="Bitbucket could not compare $base with $ref"; fi
  fi
  { [ -n "$sha" ] && bitbucket_pages "$r/commit/$sha/statuses?pagelen=100" 1 2>/dev/null \
      | jq -c '.values | {total:length, failed:(map(select(.state == "FAILED" or .state == "STOPPED")) | length), running:(map(select(.state == "INPROGRESS")) | length)}'; } > "$dt/checks" 2>/dev/null || echo null > "$dt/checks"
  [ -s "$dt/checks" ] || echo null > "$dt/checks"
  bitbucket_pages "$r/pullrequests?state=OPEN&pagelen=50" 1 2>/dev/null | jq -c "$GITLAB_JQ"'[.values[] | {number:.id, title, author:(.author.display_name // null),
        bot:({username:(.author.display_name // "")} | glbot), draft:(.draft // false), updatedAt:.updated_on, url:.links.html.href, ci:"none"}]' > "$dt/open" 2>/dev/null || echo '[]' > "$dt/open"
  [ -s "$dt/open" ] || echo '[]' > "$dt/open"
  jq -n --slurpfile c "$dt/cmp" --slurpfile d "$dt/files" --slurpfile checks "$dt/checks" --slurpfile open "$dt/open" --arg cmperr "$cmperr" \
     --arg has "$([ -n "$base" ] && [ "$base" != null ] && [ -z "$cmperr" ] && echo 1)" --arg url "https://bitbucket.org/$path/branches/compare/${sha:-$ref}..$base" "${RISK_DEF:-}$GITLAB_JQ$BITBUCKET_JQ"'
    ($c[0].values) as $c | ($d[0]) as $d |
    {commits:[$c[] | {sha:.hash[0:7], full:.hash, url:.links.html.href, msg:((.message // "") | split("\n")[0]), author:bbwho, bot:bbbot, at:(.date | gldate), pr:bbpr}] | sort_by(.at) | reverse,
     files:($d.files | length), additions:($d.files | map(.additions) | add // 0), deletions:($d.files | map(.deletions) | add // 0),
     risky:($d | risky_files), onlyDocs:($d | only_docs), onlyBots:(($c | length) > 0 and all($c[]; bbbot)),
     compareUrl:(if $has == "1" then $url else null end), checks:$checks[0], open:$open[0], compareError:(if $cmperr == "" then null else $cmperr end)}'
  rm -rf "$dt"
}

# `deploys ci`: the build statuses of the commit, as ci_of answers for GitHub.
bitbucket_ci_of() {  # bitbucket_ci_of <slug> <sha or branch>
  local r sha s
  r="$(bitbucket_repo "$1")"
  sha="$(bitbucket_commit "$1" "$2" 2>/dev/null | jq -r '.sha // empty')" || sha=""
  if [ -z "$sha" ] || ! s="$(bitbucket_pages "$r/commit/$sha/statuses?pagelen=100" 1 2>/dev/null)"; then
    echo '{"state":"unknown","final":true,"reason":"Bitbucket could not be asked"}'; return 0
  fi
  printf '%s' "$s" | jq -c '.values | (map(select(.state == "FAILED" or .state == "STOPPED")) | length) as $f
    | (map(select(.state == "INPROGRESS")) | length) as $run | length as $n
    | if $n == 0 then {state:"none", reason:"no build status on this commit", checks:0, failed:0, running:0}
      else {state:(if $f > 0 then "red" elif $run > 0 then "pending" else "green" end),
            reason:"\($n) build status\(if $n == 1 then "" else "es" end), \($f) failed, \($run) running", checks:$n, failed:$f, running:$run} end'
}

bitbucket_risk_of() {  # bitbucket_risk_of <slug> <base> <ref>
  local r sha
  r="$(bitbucket_repo "$1")"
  sha="$(bitbucket_commit "$1" "$3" 2>/dev/null | jq -r '.sha // empty')" || return 1
  [ -n "$sha" ] || return 1
  bitbucket_pages "$r/diffstat/$sha..$(gitlab_enc "$2")?pagelen=500" 2 2>/dev/null | jq -ce "$RISK_DEF$BITBUCKET_JQ"'.values | bbfiles | risk' 2>/dev/null
}

bitbucket_default_branch() { bitbucket_get "$(bitbucket_repo "$1")" 2>/dev/null | jq -r '.mainbranch.name // empty' 2>/dev/null || true; }

# `deploys bitbucket set-token|forget-token`.
bitbucket_cli() {
  local key=""
  case "${1:-}" in
    set-token)
      if [ -t 0 ]; then printf 'Bitbucket token: ' >&2; IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
      key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
      [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys bitbucket set-token"
      key_shape_ok "$key" || die "That does not look like a Bitbucket token"
      # An access token of a repository or workspace has no user: the list of repositories is what it can read.
      ( BITBUCKET_TOKEN="$key"; bitbucket_get "repositories?role=member&pagelen=1" >/dev/null 2>&1 ) \
        || die "Bitbucket did not accept that token; nothing was saved (an Atlassian API token also needs BITBUCKET_EMAIL)"
      printf 'add-generic-password -U -a %s -s %s -w %s\n' "${USER:-$(id -un)}" "$BITBUCKET_KEYCHAIN" "$key" | security -i >/dev/null \
        || die "The token works, but could not be saved in the keychain"
      echo "Bitbucket token saved and working." ;;
    forget-token)
      security delete-generic-password -a "${USER:-$(id -un)}" -s "$BITBUCKET_KEYCHAIN" >/dev/null 2>&1 && echo "Bitbucket token removed." || echo "No Bitbucket token was saved." ;;
    *) die "Usage: pbpaste | deploys bitbucket set-token | deploys bitbucket forget-token" ;;
  esac
}

par_fn bitbucket_token bitbucket_get bitbucket_repo bitbucket_pages bitbucket_commit bitbucket_head_of bitbucket_pending_of bitbucket_open_prs_of
export BITBUCKET_KEYCHAIN BITBUCKET_API BITBUCKET_JQ
