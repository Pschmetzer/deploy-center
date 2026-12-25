# shellcheck shell=bash
# lib/bitbucket.sh — the Bitbucket Cloud side of "what waits": branch head, comparison, open pull requests.
# Sourced by lib/githost.sh. A Bitbucket repo is written bitbucket.org/<workspace>/<repo> in `.repo`.
# Only reads (API 2.0, https://api.bitbucket.org/2.0). Bitbucket Data Center is not covered.
#
# Auth: BITBUCKET_TOKEN (a repository or workspace access token, sent as Bearer), or with BITBUCKET_EMAIL an API
# token of that account (Basic); else the keychain item deploy-center-bitbucket. Without one only public repos
# answer. The token goes to curl on stdin, never in argv, and only to api.bitbucket.org.

BITBUCKET_KEYCHAIN="deploy-center-bitbucket"
BITBUCKET_API="https://api.bitbucket.org/2.0"

bitbucket_token() {
  if [ -n "${BITBUCKET_TOKEN:-}" ]; then printf '%s' "$BITBUCKET_TOKEN"; return 0; fi
  command -v security >/dev/null 2>&1 || return 0
  security find-generic-password -a "${USER:-$(id -un)}" -s "$BITBUCKET_KEYCHAIN" -w 2>/dev/null || true
}

# GET one path (with query) or a full next-page address of the API; the body on stdout. On failure "HTTP <code>"
# on stderr, exit 1. A rate limit, a server error or no answer is asked again, three times in all.
bitbucket_api() {
  local url="$1" tok cred="" out code try
  case "$url" in
    "$BITBUCKET_API"/*) ;;
    http*) echo "bitbucket: refused an address outside $BITBUCKET_API" >&2; return 1 ;;
    *) url="$BITBUCKET_API/$url" ;;
  esac
  tok="$(bitbucket_token)"
  case "$tok${BITBUCKET_EMAIL:-}" in *[\"\\]*|*[[:cntrl:]]*) echo "bitbucket: the token or email has a character it cannot have" >&2; return 1 ;; esac
  if [ -n "$tok" ]; then
    if [ -n "${BITBUCKET_EMAIL:-}" ]; then cred="user = \"$BITBUCKET_EMAIL:$tok\""; else cred="header = \"Authorization: Bearer $tok\""; fi
  fi
  for try in 1 2 3; do
    out="$( { [ -z "$cred" ] || printf '%s\n' "$cred"; } \
      | curl -sS --proto "=https" --connect-timeout 10 --max-time 60 -H "Accept: application/json" -K - -w '\n%{http_code}' "$url" 2>/dev/null)" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    case "$code" in 429|5*|000) if [ "$try" -lt 3 ]; then sleep $((try * 2)); continue; fi ;; esac
    break
  done
  if [[ "$code" != 2* ]]; then echo "bitbucket: HTTP $code: $(printf '%s' "$out" | head -c 200)" >&2; return 1; fi
  printf '%s' "$out"
}

# bitbucket_pages <path>: the .values of every page as one array, at most five pages; {values, partial}.
bitbucket_pages() {
  local next="$1" page=0 out all=""
  while [ -n "$next" ] && [ "$page" -lt 5 ]; do
    out="$(bitbucket_api "$next")" || return 1
    printf '%s' "$out" | jq -e '.values | type == "array"' >/dev/null 2>&1 || { echo "bitbucket: an answer without a list" >&2; return 1; }
    all="$all$(printf '%s' "$out" | jq -c '.values')"$'\n'
    next="$(printf '%s' "$out" | jq -r '.next // empty')"
    page=$((page + 1))
  done
  printf '%s' "$all" | jq -sc --argjson p "$([ -n "$next" ] && echo true || echo false)" '{values:(add // []), partial:$p}'
}

# "workspace/repo" of a slug, or status 1 when it does not have exactly those two parts.
bitbucket_repo() {
  githost_split_v "$1"
  case "$GITHOST_PATH" in */*/*|*[!A-Za-z0-9._/-]*|*..*|/*|*/) return 1 ;; */*) printf '%s' "$GITHOST_PATH" ;; *) return 1 ;; esac
}

# jq: Bitbucket dates carry fractions and an offset (2026-01-02T01:00:00.000000+00:00). A commit's pull request is read
# from the message Bitbucket writes on a merge. .diffstat as the .files RISK_DEF reads.
# shellcheck disable=SC2016,SC2089
BITBUCKET_JQ='def bbdate: (. // null) | if . == null then null else sub("\\.[0-9]+"; "")
    | if test("Z$") then fromdateiso8601
      else (capture("^(?<d>.*T[0-9:]+)(?<s>[+-])(?<h>[0-9]{2}):?(?<m>[0-9]{2})$") as $c
        | ($c.d + "Z" | fromdateiso8601) - (if $c.s == "-" then -1 else 1 end) * (($c.h | tonumber) * 3600 + ($c.m | tonumber) * 60)) end end;
  def bbbot: (((.author.user.display_name // .author.raw // .display_name // "") | test("\\[bot\\]|dependabot|renovate|(^|[-_ ])bot$"; "i")));
  def bbpr: (.message // "" | capture("\\(pull request #(?<n>[0-9]+)\\)") | .n | tonumber) // null;
  def bbfiles: {files:[.[] | {filename:(.new.path // .old.path), additions:(.lines_added // 0), deletions:(.lines_removed // 0)}]};'
# shellcheck disable=SC2090
export BITBUCKET_JQ

bitbucket_head_of() {
  local repo="$1" ref="$2" out="$3" path f ans
  f="$out/$(githost_cache_name "$repo@$ref").json"
  path="$(bitbucket_repo "$repo")" || return 0
  if ans="$(bitbucket_api "repositories/$path/refs/branches/$(gitlab_enc "$ref")" 2>"$f.err")"; then
    echo "$ans" | jq -c --arg k "$repo@$ref" "$BITBUCKET_JQ"'{key:$k, value:{at:(.target.date | bbdate), msg:((.target.message // "") | split("\n")[0]), sha:.target.hash}}' \
      > "$f" 2>/dev/null || rm -f "$f"
  elif declare -F head_why >/dev/null; then
    jq -nc --arg k "$repo@$ref" --arg e "$(head_why "$f.err" Bitbucket | sed 's/(gh auth login)/(set BITBUCKET_TOKEN, or deploys bitbucket set-token)/')" '{key:$k, value:{error:$e}}' > "$f" 2>/dev/null || true
  fi
  rm -f "$f.err"
}

# bitbucket_commits <workspace/repo> <include> <exclude>: the commits of <include> that <exclude> does not have.
bitbucket_commits() { bitbucket_pages "repositories/$1/commits?include=$(gitlab_enc "$2")&exclude=$(gitlab_enc "$3")&pagelen=100"; }

# The same record pending_of writes.
bitbucket_pending_of() {
  local repo="$1" base="$2" ref="$3" out="$4" key f path ahead behind files
  key="$repo@$base@$ref"; f="$out/$(githost_cache_name "$key").json"
  path="$(bitbucket_repo "$repo")" || return 0
  if ! ahead="$(bitbucket_commits "$path" "$ref" "$base" 2>"$f.err")"; then
    # As for GitLab: rewritten only when the live commit is unknown (404) and the branch itself can be read.
    if grep -q 'HTTP 404' "$f.err" && bitbucket_api "repositories/$path/refs/branches/$(gitlab_enc "$ref")" >/dev/null 2>&1; then
      jq -nc --arg k "$key" '{key:$k, value:{rewritten:true}}' > "$f"
    fi
    rm -f "$f.err"; return 0
  fi
  rm -f "$f.err"
  behind="$(bitbucket_commits "$path" "$base" "$ref" 2>/dev/null | jq '.values | length' 2>/dev/null)" || behind=""
  # The risk of the files: diffstat reads "<new>..<old>", the other way round from git.
  files="$(bitbucket_pages "repositories/$path/diffstat/$(gitlab_enc "$ref")..$(gitlab_enc "$base")?pagelen=100" 2>/dev/null | jq -c "$BITBUCKET_JQ"'.values | bbfiles' 2>/dev/null)" || files=""
  printf '%s' "$ahead" > "$f.a"; printf '%s' "${files:-null}" > "$f.d"
  jq -c --arg k "$key" --arg bb "$behind" --slurpfile d "$f.d" "${RISK_DEF:-def risk: null;}$BITBUCKET_JQ"'
      . as $a | (.values | length) as $n
      | (if $bb == "" then null else ($bb | tonumber) end) as $b
      | {key:$k, value:{commits:$n, behindBy:$b, partial:.partial,
          status:(if $b == null then null elif $n > 0 and $b > 0 then "diverged" elif $n > 0 then "ahead" elif $b > 0 then "behind" else "identical" end),
          prs:([.values[] | bbpr // empty] | unique | length),
          oldestAt:([.values[].date | bbdate] | min),
          risk:(if $d[0] == null then null else ($d[0] | risk) end)}}' "$f.a" > "$f" 2>/dev/null || rm -f "$f"
  rm -f "$f.a" "$f.d"
}

# The same record open_prs_of writes.
bitbucket_open_prs_of() {
  local repo="$1" out="$2" path list
  path="$(bitbucket_repo "$repo")" || return 0
  list="$(bitbucket_pages "repositories/$path/pullrequests?state=OPEN&pagelen=50" 2>/dev/null)" || return 0
  printf '%s' "$list" | jq -c --arg k "$repo" "$BITBUCKET_JQ"'{key:$k, value:{all:(.values | length), partial:.partial,
      drafts:([.values[] | select(.draft == true)] | length), bots:([.values[] | select(.author // {} | bbbot)] | length)}}' \
    > "$out/$(githost_cache_name "$repo").json" 2>/dev/null || true
}

# `deploys details` for a Bitbucket repo: the same JSON as for GitHub. Open pull requests have no CI state here: "none".
bitbucket_details() {
  local repo="$1" base="${2:-}" ref="${3:-main}" path dt cmperr=""
  path="$(bitbucket_repo "$repo")" || { echo "bitbucket: $repo is not a workspace/repo" >&2; return 1; }
  dt="$(mktemp -d)"; echo '{"values":[]}' > "$dt/commits"; echo '{"values":[]}' > "$dt/stat"
  if [ -n "$base" ] && [ "$base" != null ]; then
    { bitbucket_commits "$path" "$ref" "$base" > "$dt/commits" 2>/dev/null && bitbucket_pages "repositories/$path/diffstat/$(gitlab_enc "$ref")..$(gitlab_enc "$base")?pagelen=100" > "$dt/stat" 2>/dev/null; } \
      || { cmperr="Bitbucket could not compare $base with $ref"; echo '{"values":[]}' > "$dt/commits"; echo '{"values":[]}' > "$dt/stat"; }
  fi
  bitbucket_pages "repositories/$path/pullrequests?state=OPEN&pagelen=50" 2>/dev/null \
    | jq "$BITBUCKET_JQ"'[.values[] | {number:.id, title, author:(.author.display_name // null), bot:((.author // {}) | bbbot), draft:(.draft == true),
        updatedAt:.updated_on, url:.links.html.href, ci:"none"}]' > "$dt/open" 2>/dev/null || echo '[]' > "$dt/open"
  [ -s "$dt/open" ] || echo '[]' > "$dt/open"
  jq -n --slurpfile c "$dt/commits" --slurpfile d "$dt/stat" --slurpfile open "$dt/open" --arg cmperr "$cmperr" --arg base "$base" \
     --arg url "https://bitbucket.org/$path/branches/compare/$ref..$base" "${RISK_DEF:-}$BITBUCKET_JQ"'
    ($c[0].values) as $c | ($d[0].values | bbfiles) as $f
    | {commits:[$c[] | {sha:.hash[0:7], full:.hash, url:(.links.html.href // null), msg:((.message // "") | split("\n")[0]),
          author:(.author.user.display_name // (.author.raw // "" | sub(" *<.*"; ""))), bot:bbbot, at:(.date | bbdate), pr:bbpr}] | sort_by(.at) | reverse,
       files:($f.files | length), additions:($f.files | map(.additions) | add // 0), deletions:($f.files | map(.deletions) | add // 0),
       risky:($f | risky_files), onlyDocs:($f | only_docs), onlyBots:($c | length > 0 and all(bbbot)),
       compareUrl:(if $base == "" or $base == "null" or $cmperr != "" then null else $url end),
       checks:null, open:$open[0], compareError:(if $cmperr == "" then null else $cmperr end)}'
  rm -rf "$dt"
}

bitbucket_risk_of() {  # bitbucket_risk_of <slug> <base> <ref>
  local path; path="$(bitbucket_repo "$1")" || return 1
  bitbucket_pages "repositories/$path/diffstat/$(gitlab_enc "$3")..$(gitlab_enc "$2")?pagelen=100" 2>/dev/null \
    | jq -ce "$RISK_DEF$BITBUCKET_JQ"'.values | bbfiles | risk' 2>/dev/null
}

bitbucket_default_branch() {
  local path; path="$(bitbucket_repo "$1")" || return 0
  bitbucket_api "repositories/$path" 2>/dev/null | jq -r '.mainbranch.name // empty' 2>/dev/null || true
}

! declare -F par_fn >/dev/null || par_fn bitbucket_token bitbucket_api bitbucket_pages bitbucket_repo bitbucket_commits bitbucket_head_of bitbucket_pending_of bitbucket_open_prs_of
export BITBUCKET_KEYCHAIN BITBUCKET_API
