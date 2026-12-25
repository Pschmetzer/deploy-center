# shellcheck shell=bash
# lib/bitbucket.sh — the Bitbucket Cloud side of "what waits" (head, comparison, pull requests, CI).
#
# Sourced by lib/githost.sh, whose dispatchers call these for a `bitbucket.org/<workspace>/<repo>`
# slug. It uses githost.sh's helpers (gitlab_enc, gitlab_wait, githost_split_v, githost_cache_name,
# the jq of GITLAB_JQ) and writes the same records, so nothing downstream tells the hosts apart.
#
# Everything is a read of https://api.bitbucket.org/2.0. Built from Atlassian's published OpenAPI
# description; not yet tried against a real account (docs/BITBUCKET.md).
#
# The key: BITBUCKET_TOKEN, else the keychain item deploy-center-bitbucket (`deploys bitbucket
# set-token`). "email:api-token" (or BITBUCKET_EMAIL next to the token) is sent as Basic auth, a
# bare access token as Bearer. It goes to curl on stdin, never in argv, and only to api.bitbucket.org.
# A public repository needs no key.

BITBUCKET_KEYCHAIN="deploy-center-bitbucket"
BITBUCKET_API_BASE="https://api.bitbucket.org/2.0"

bitbucket_token() {
  local t="${BITBUCKET_TOKEN:-}"
  if [ -z "$t" ] && command -v security >/dev/null 2>&1; then
    t="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$BITBUCKET_KEYCHAIN" -w 2>/dev/null)" || t=""
  fi
  [ -n "$t" ] || return 0
  case "$t" in *:*) ;; *) [ -z "${BITBUCKET_EMAIL:-}" ] || t="$BITBUCKET_EMAIL:$t" ;; esac
  printf '%s' "$t"
}

# GET one path (with query) or one full "next" URL; the body on stdout. On failure "bitbucket:
# HTTP <code>: …" on stderr, exit 1. A 429, a 5xx or no answer is asked again, three times in all.
bitbucket_api() {
  local url="$1" tok out code try cerr
  # A "next" link is followed only on the API's own address: the key never goes anywhere else.
  case "$url" in
    "$BITBUCKET_API_BASE"/*) ;;
    *://*) echo "bitbucket: an address outside $BITBUCKET_API_BASE was not asked" >&2; return 1 ;;
    *) url="$BITBUCKET_API_BASE/$url" ;;
  esac
  tok="$(bitbucket_token)"
  # The token goes into a line of curl's config: a quote, backslash or line break would add a directive.
  case "$tok" in *[\"\\]*|*[[:cntrl:]]*) echo "bitbucket: the token has a character a token cannot have (quote, backslash or line break): set it again" >&2; return 1 ;; esac
  cerr="$(umask 077; mktemp)"
  local cfg=""
  case "$tok" in '') ;; *:*) cfg="user = \"$tok\"" ;; *) cfg="header = \"Authorization: Bearer $tok\"" ;; esac
  for try in 1 2 3; do
    out="$( { [ -z "$cfg" ] || printf '%s\n' "$cfg"; } \
      | curl -sS --proto =https --connect-timeout 10 --max-time 60 -H "Accept: application/json" -D "$cerr.h" -K - -w '\n%{http_code}' \
        "$url" 2>"$cerr")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    case "$code" in 429|5*|000)
      if [ "$try" -lt 3 ]; then sleep "$(gitlab_wait "$try" "$code" "$(cat "$cerr.h" 2>/dev/null)")"; continue; fi ;;
    esac
    break
  done
  if [[ "$code" != 2* ]]; then
    [ -n "$out" ] || out="$(tail -n 1 "$cerr" 2>/dev/null | cut -c1-200)"
    rm -f "$cerr" "$cerr.h"
    echo "bitbucket: HTTP $code: $(printf '%s' "$out" | head -c 300)" >&2
    case "$code:$tok" in 401:|403:|404:) echo "bitbucket: no key is set; a private repository needs one (deploys bitbucket set-token, docs/BITBUCKET.md)" >&2 ;; esac
    return 1
  fi
  rm -f "$cerr" "$cerr.h"
  printf '%s' "$out"
}

# Every value of a paged list as one JSON array, up to <pages> pages (default 5). .partial is true
# when there was more. Prints {values, partial}.
bitbucket_list() {
  local url="$1" max="${2:-5}" page=0 chunk all=""
  while [ -n "$url" ] && [ "$page" -lt "$max" ]; do
    chunk="$(bitbucket_api "$url")" || return 1
    printf '%s' "$chunk" | jq -e '.values | type == "array"' >/dev/null 2>&1 || { echo "bitbucket: an answer without a list" >&2; return 1; }
    all="$all"$'\n'"$(printf '%s' "$chunk" | jq -c .values)"
    url="$(printf '%s' "$chunk" | jq -r '.next // empty')"
    page=$((page + 1))
  done
  printf '%s\n' "$all" | jq -s -c --argjson p "$([ -n "$url" ] && echo true || echo false)" '{values:(add // []), partial:$p}'
}

# "repositories/<workspace>/<repo>" of a slug.
bitbucket_repo() {
  githost_split_v "$1"
  local ws="${GITHOST_PATH%%/*}" name="${GITHOST_PATH#*/}"
  printf 'repositories/%s/%s' "$(gitlab_enc "$ws")" "$(gitlab_enc "$name")"
}

# The commit at a branch or a commit id. refs/branches first: a branch with "/" in its name cannot
# be a commit revision.
bitbucket_commit() {  # bitbucket_commit <repo> <branch or sha>
  local base out
  base="$(bitbucket_repo "$1")"
  if out="$(bitbucket_api "$base/refs/branches/$(gitlab_enc "$2")" 2>/dev/null)"; then
    printf '%s' "$out" | jq -ce '.target | select(.hash)'
    return
  fi
  bitbucket_api "$base/commit/$(gitlab_enc "$2")" | jq -ce 'select(.hash)'
}

# jq: the lines of a diffstat as .files (apart from BITBUCKET_JQ, which needs GITLAB_JQ's helpers).
BITBUCKET_JQ_FILES='def bbfiles: {files:[.values[]? | {filename:(.new.path // .old.path), additions:(.lines_added // 0), deletions:(.lines_removed // 0)}]};'
# jq, after GITLAB_JQ: the author's name of a commit ("Name <mail>" when no account is linked),
# and the pull request a merge commit names.
# (read from a here-document: a quoted string with quotes in it, exported, is what shellcheck warns about)
IFS= read -r -d '' BITBUCKET_JQ <<'JQ' || true
def bbname: (.author.user.display_name // ((.author.raw // "") | sub(" *<[^>]*>$"; ""))) | if . == "" then null else . end;
  def bbbot: {author_name:bbname, author_email:((.author.raw // "") | (capture("<(?<m>[^>]*)>").m) // ""), bot:(.author.user.type == "app_user")} | glbot;
  def bbpr: (.message // "" | capture("\\(pull request #(?<n>[0-9]+)\\)") | .n | tonumber) // null;
  def bbat: (.date // null) | gldate;
JQ
BITBUCKET_JQ="$BITBUCKET_JQ$BITBUCKET_JQ_FILES"

bitbucket_head_of() {
  local repo="$1" ref="$2" out="$3" f ans
  f="$out/$(githost_cache_name "$repo@$ref").json"
  if ans="$(bitbucket_commit "$repo" "$ref" 2>"$f.err")"; then
    printf '%s' "$ans" | jq -c --arg k "$repo@$ref" "$GITLAB_JQ$BITBUCKET_JQ"'{key:$k, value:{at:bbat, msg:((.message // "") | split("\n")[0]), sha:.hash}}' \
      > "$f" 2>/dev/null || rm -f "$f"
  elif declare -F head_why >/dev/null; then
    jq -nc --arg k "$repo@$ref" --arg e "$(head_why "$f.err" Bitbucket | sed 's/(gh auth login)/(deploys bitbucket set-token)/')" '{key:$k, value:{error:$e}}' > "$f" 2>/dev/null || true
  fi
  rm -f "$f.err"
}

# The commits reachable from <include> and not from <exclude>: {values, partial}.
bitbucket_commits() {  # bitbucket_commits <repo> <include> <exclude>
  bitbucket_list "$(bitbucket_repo "$1")/commits?include=$(gitlab_enc "$2")&exclude=$(gitlab_enc "$3")&pagelen=100"
}

# Bitbucket reads "a..b" the other way round than git: what a changed compared with b.
bitbucket_diffstat() {  # bitbucket_diffstat <repo> <base sha> <head sha>
  bitbucket_list "$(bitbucket_repo "$1")/diffstat/$(gitlab_enc "$3")..$(gitlab_enc "$2")?pagelen=100"
}

# The same record pending_of writes.
bitbucket_pending_of() {
  local repo="$1" base="$2" ref="$3" out="$4" key f head ahead behind stat lv
  key="$repo@$base@$ref"; f="$out/$(githost_cache_name "$key").json"
  head="$(bitbucket_commit "$repo" "$ref" 2>/dev/null)" || return 0   # the branch itself is not readable: not known
  head="$(printf '%s' "$head" | jq -r .hash)"
  if ! lv="$(bitbucket_api "$(bitbucket_repo "$repo")/commit/$(gitlab_enc "$base")" 2>"$f.err")"; then
    # Only a 404 (the live commit is gone: the branch was rewritten) is a record.
    ! grep -q 'HTTP 404' "$f.err" || jq -nc --arg k "$key" '{key:$k, value:{rewritten:true}}' > "$f"
    rm -f "$f.err"; return 0
  fi
  rm -f "$f.err"
  ahead="$(bitbucket_commits "$repo" "$head" "$base" 2>/dev/null)" || return 0
  behind="$(bitbucket_commits "$repo" "$base" "$head" 2>/dev/null)" || behind=null
  stat="$(bitbucket_diffstat "$repo" "$base" "$head" 2>/dev/null)" || stat='{"values":[]}'
  printf '%s\n%s\n%s\n%s\n' "$ahead" "$behind" "$stat" "$lv" | jq -s -c --arg k "$key" --arg head "$head" "${RISK_DEF:-def risk: null;}$GITLAB_JQ$BITBUCKET_JQ"'
    .[0] as $a | .[1] as $b | (.[2] | bbfiles) as $f | (.[3] | bbat) as $lv
    | $a.values as $c | ($c | length) as $n | (if $b == null then null else ($b.values | length) end) as $bb
    | {key:$k, value:{commits:$n,
        status:(if $bb == null then null elif $bb == 0 then (if $n > 0 then "ahead" else "identical" end)
                elif $n > 0 then "diverged" else "behind" end),
        behindBy:$bb,
        authors:([$c[] | select(bbbot | not) | bbname // empty] | reverse | reduce .[] as $x ([]; if index($x) then . else . + [$x] end) | .[0:10]),
        prs:([$c[] | bbpr // empty] | unique | length),
        partial:$a.partial,
        oldestAt:((landed($c; first($c[] | select(.hash == $head)) // null; .hash; .parents[0].hash?) | bbat)
                  // ([$c[] | bbat] | min) | if . == null or $lv == null then . else [., $lv] | max end),
        risk:($f | risk)}}' > "$f" 2>/dev/null || rm -f "$f"
}

# Open pull requests: all, drafts, bots. The same record open_prs_of writes (up to 500).
bitbucket_open_prs_of() {
  local repo="$1" out="$2" l
  l="$(bitbucket_list "$(bitbucket_repo "$repo")/pullrequests?state=OPEN&pagelen=50" 10 2>/dev/null)" || return 0
  printf '%s' "$l" | jq -c --arg k "$repo" "$GITLAB_JQ"'{key:$k, value:{all:(.values | length), partial:.partial,
      drafts:([.values[] | select(.draft // false)] | length),
      bots:([.values[] | select({username:(.author.nickname // .author.display_name // ""), bot:(.author.type == "app_user")} | glbot)] | length)}}' \
    > "$out/$(githost_cache_name "$repo").json" 2>/dev/null || true
}

# {total, failed, running} of a commit's build statuses.
bitbucket_checks() {  # bitbucket_checks <repo> <sha>
  local l
  l="$(bitbucket_list "$(bitbucket_repo "$1")/commit/$(gitlab_enc "$2")/statuses?pagelen=100" 2 2>/dev/null)" || return 1
  printf '%s' "$l" | jq -c '.values | {total:length, failed:([.[] | select(.state == "FAILED" or .state == "STOPPED")] | length),
    running:([.[] | select(.state == "INPROGRESS")] | length)}'
}

# `deploys details` for a Bitbucket repo: the same JSON as for GitHub.
bitbucket_details() {
  local repo="$1" base="${2:-}" ref="${3:-main}" path dt head="" cmperr=""
  githost_split_v "$repo"; path="$GITHOST_PATH"
  dt="$(mktemp -d)"; echo null > "$dt/cmp"; echo null > "$dt/stat"; echo null > "$dt/checks"; echo '[]' > "$dt/open"
  head="$(bitbucket_commit "$repo" "$ref" 2>/dev/null | jq -r .hash)" || head=""
  if [ -n "$base" ] && [ "$base" != "null" ]; then
    if [ -n "$head" ] && bitbucket_commits "$repo" "$head" "$base" > "$dt/cmp.t" 2>/dev/null; then
      mv "$dt/cmp.t" "$dt/cmp"
      bitbucket_diffstat "$repo" "$base" "$head" > "$dt/stat.t" 2>/dev/null && mv "$dt/stat.t" "$dt/stat"
    else cmperr="Bitbucket could not compare $base with $ref"; fi
  fi
  if [ -n "$head" ]; then bitbucket_checks "$repo" "$head" > "$dt/checks.t" && mv "$dt/checks.t" "$dt/checks"; fi
  bitbucket_list "$(bitbucket_repo "$repo")/pullrequests?state=OPEN&sort=-updated_on&pagelen=50" 1 2>/dev/null \
    | jq "$GITLAB_JQ"'[.values[] | {number:.id, title, author:(.author.nickname // .author.display_name),
          bot:({username:(.author.nickname // .author.display_name // ""), bot:(.author.type == "app_user")} | glbot),
          draft:(.draft // false), updatedAt:.updated_on, url:.links.html.href, ci:"none"}]' > "$dt/open.t" 2>/dev/null \
    && mv "$dt/open.t" "$dt/open"
  jq -n --slurpfile c "$dt/cmp" --slurpfile s "$dt/stat" --slurpfile checks "$dt/checks" --slurpfile open "$dt/open" --arg cmperr "$cmperr" \
     --arg web "https://bitbucket.org/$path" --arg base "$base" --arg head "$head" "${RISK_DEF:-}$GITLAB_JQ$BITBUCKET_JQ"'
    ($c[0].values // []) as $cm | (($s[0] // {values:[]}) | bbfiles) as $f |
    {commits:[$cm[] | {sha:.hash[0:7], full:.hash, url:(.links.html.href // "\($web)/commits/\(.hash)"), msg:((.message // "") | split("\n")[0]),
               author:bbname, bot:bbbot, at:bbat, pr:bbpr}] | sort_by(.at) | reverse,
     files:($f.files | length), additions:($f.files | map(.additions) | add // 0), deletions:($f.files | map(.deletions) | add // 0),
     risky:($f | risky_files), onlyDocs:($f | only_docs),
     onlyBots:($cm | length > 0 and all(bbbot)),
     compareUrl:(if $c[0] == null then null else "\($web)/branches/compare/\($head)%0D\($base)" end),
     checks:$checks[0], open:$open[0], compareError:(if $cmperr == "" then null else $cmperr end)}'
  rm -rf "$dt"
}

# `deploys ci` and --when-green: the build statuses of the commit, as the line ci_of gives.
bitbucket_ci_of() {  # bitbucket_ci_of <slug> <sha or branch>
  local sha c e
  e="$(mktemp)"
  if ! sha="$(bitbucket_commit "$1" "$2" 2>"$e")" || ! c="$(bitbucket_checks "$1" "$(printf '%s' "$sha" | jq -r .hash)")"; then
    jq -nc --arg w "$(if declare -F head_why >/dev/null; then head_why "$e" Bitbucket; else tail -n 1 "$e" | cut -c1-150; fi)" \
      '{state:"unknown", final:true, reason:"Bitbucket could not be asked: \($w)"}'
    rm -f "$e"; return 0
  fi
  rm -f "$e"
  printf '%s' "$c" | jq -c '{checks:.total, failed, running} as $n
    | if $n.checks == 0 then {state:"none", reason:"no build status on this commit"} + $n
      elif $n.failed > 0 then {state:"red", reason:"\($n.failed) of \($n.checks) build statuses failed"} + $n
      elif $n.running > 0 then {state:"pending", reason:"\($n.running) of \($n.checks) builds are still running"} + $n
      else {state:"green", reason:"\($n.checks) build statuses passed"} + $n end'
}

# `deploys risk`: fails when Bitbucket cannot compare the two.
bitbucket_risk_of() {  # bitbucket_risk_of <slug> <base> <ref>
  local head stat
  head="$(bitbucket_commit "$1" "$3" 2>/dev/null | jq -r .hash)" || return 1
  [ -n "$head" ] || return 1
  stat="$(bitbucket_diffstat "$1" "$2" "$head" 2>/dev/null)" || return 1
  printf '%s' "$stat" | jq -ce "$RISK_DEF$BITBUCKET_JQ_FILES"'bbfiles | risk' 2>/dev/null
}

bitbucket_default_branch() {
  bitbucket_api "$(bitbucket_repo "$1")" 2>/dev/null | jq -r '.mainbranch.name // empty' 2>/dev/null || true
}

# The account's name, for `deploys where`; empty without a key.
bitbucket_user() {
  [ -n "$(bitbucket_token)" ] || return 0
  bitbucket_api user 2>/dev/null | jq -r '.username // .nickname // .display_name // empty' 2>/dev/null
}

# `deploys bitbucket set-token | forget-token`: the token from stdin into the keychain, tried first.
bitbucket_cli() {
  local key=""
  case "${1:-}" in
    set-token)
      if [ -t 0 ]; then printf 'Bitbucket token (or email:api-token): ' >&2; IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
      key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
      [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys bitbucket set-token"
      key_shape_ok "$key" || die "That does not look like a Bitbucket token"
      # This list answers for an account's token and for a workspace or repository access token.
      ( BITBUCKET_TOKEN="$key" bitbucket_api "repositories?role=member&pagelen=1" >/dev/null 2>&1 ) \
        || die "bitbucket.org did not accept that token; nothing was saved"
      # On stdin to `security -i`: the token is never an argument anyone can see.
      printf 'add-generic-password -U -a %s -s %s -w %s\n' "$USER" "$BITBUCKET_KEYCHAIN" "$key" | security -i >/dev/null \
        || die "The token works, but could not be saved in the keychain"
      echo "Bitbucket token saved and working."
      [ -z "${BITBUCKET_TOKEN:-}" ] || echo "Note: BITBUCKET_TOKEN is set in this shell and wins over the keychain. Remove it from your shell profile." ;;
    forget-token)
      security delete-generic-password -a "$USER" -s "$BITBUCKET_KEYCHAIN" >/dev/null 2>&1 && echo "Bitbucket token removed." || echo "No Bitbucket token was saved." ;;
    *) die "Usage: pbpaste | deploys bitbucket set-token | deploys bitbucket forget-token" ;;
  esac
}

par_fn gitlab_wait bitbucket_token bitbucket_api bitbucket_list bitbucket_repo bitbucket_commit bitbucket_commits bitbucket_diffstat \
  bitbucket_head_of bitbucket_pending_of bitbucket_open_prs_of
export BITBUCKET_KEYCHAIN BITBUCKET_API_BASE BITBUCKET_JQ
