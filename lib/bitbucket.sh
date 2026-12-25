# shellcheck shell=bash
# lib/bitbucket.sh — Bitbucket Cloud (bitbucket.org), the "what waits" side only: branch head, waiting commits,
# open pull requests, default branch. Sourced by lib/githost.sh; see docs/GITLAB.md.
#
# A Bitbucket repo counts only when a token is there: BITBUCKET_TOKEN, else the keychain item
# deploy-center-bitbucket. Without one it stays "not supported", as before. The token goes to curl on stdin
# (http_call of lib/http.sh) and only to api.bitbucket.org. Every call is a GET.

BITBUCKET_KEYCHAIN="deploy-center-bitbucket"
bitbucket_token() {
  if [ -n "${BITBUCKET_TOKEN:-}" ]; then printf '%s' "$BITBUCKET_TOKEN"; return 0; fi
  command -v security >/dev/null 2>&1 || return 0
  security find-generic-password -a "${USER:-$(id -un)}" -s "$BITBUCKET_KEYCHAIN" -w 2>/dev/null || true
}

# bitbucket_api <path below /2.0/ or a full "next" address>: the body; on failure http_call's line on stderr, exit 1.
bitbucket_api() {
  local url="$1"
  case "$url" in
    https://api.bitbucket.org/2.0/*) ;;
    *://*) echo "bitbucket: refusing to send the token to another address" >&2; return 1 ;;
    *) url="https://api.bitbucket.org/2.0/$url" ;;
  esac
  ( HTTP_AUTH="Authorization: Bearer $(bitbucket_token)" HTTP_FIX="set BITBUCKET_TOKEN again (docs/GITLAB.md)" http_call Bitbucket GET "$url" )
}

# "repositories/<workspace>/<name>" of a slug.
bitbucket_repo() { githost_split_v "$1"; printf 'repositories/%s' "$GITHOST_PATH"; }

# jq: Bitbucket's dates carry fractions and an offset.
BITBUCKET_JQ='def bbdate: if . == null then null else sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601 end;'

# bitbucket_commits <repo path> <include> <exclude>: {commits, partial} of include that exclude does not have;
# 5 pages of 100 at most.
bitbucket_commits() {
  local url page chunk all=""
  url="$1/commits?pagelen=100&include=$(gitlab_enc "$2")&exclude=$(gitlab_enc "$3")"
  for page in 1 2 3 4 5; do
    chunk="$(bitbucket_api "$url")" || return 1
    printf '%s' "$chunk" | jq -e '.values | type == "array"' >/dev/null 2>&1 || { echo "bitbucket: no list of commits" >&2; return 1; }
    all="$all$(printf '%s' "$chunk" | jq -c '.values[]')"$'\n'
    url="$(printf '%s' "$chunk" | jq -r '.next // empty')"
    [ -n "$url" ] || break
  done
  printf '%s' "$all" | jq -s -c --argjson p "$([ -z "$url" ] && echo false || echo true)" '{commits:., partial:$p}'
}

bitbucket_head_of() {
  local repo="$1" ref="$2" out="$3" f ans
  f="$out/$(githost_cache_name "$repo@$ref").json"
  if ans="$(bitbucket_api "$(bitbucket_repo "$repo")/refs/branches/$(gitlab_enc "$ref")" 2>"$f.err")"; then
    printf '%s' "$ans" | jq -c --arg k "$repo@$ref" "$BITBUCKET_JQ"'{key:$k, value:{at:(.target.date | bbdate), msg:((.target.message // "") | split("\n")[0]), sha:.target.hash}}' \
      > "$f" 2>/dev/null || rm -f "$f"
  elif declare -F head_why >/dev/null; then
    jq -nc --arg k "$repo@$ref" --arg e "$(head_why "$f.err" Bitbucket | sed 's/(gh auth login)/(BITBUCKET_TOKEN)/')" '{key:$k, value:{error:$e}}' > "$f" 2>/dev/null || true
  fi
  rm -f "$f.err"
}

# The record pending_of writes. No risk: the diff is not read (null, as for anything not compared).
bitbucket_pending_of() {
  local repo="$1" base="$2" ref="$3" out="$4" key f path ahead behind lv
  key="$repo@$base@$ref"; f="$out/$(githost_cache_name "$key").json"; path="$(bitbucket_repo "$repo")"
  if ! ahead="$(bitbucket_commits "$path" "$ref" "$base" 2>"$f.err")"; then
    # A 404 with the branch still readable: the live commit is gone (the branch was rewritten).
    if grep -q 'HTTP 404' "$f.err" && bitbucket_api "$path/refs/branches/$(gitlab_enc "$ref")" >/dev/null 2>&1; then
      jq -nc --arg k "$key" '{key:$k, value:{rewritten:true}}' > "$f"
    fi
    rm -f "$f.err"; return 0
  fi
  rm -f "$f.err"
  behind="$(bitbucket_commits "$path" "$base" "$ref" 2>/dev/null | jq '.commits | length' 2>/dev/null)" || behind=""
  lv="$(bitbucket_api "$path/commit/$(gitlab_enc "$base")" 2>/dev/null | jq -r '.date // empty' 2>/dev/null)" || lv=""
  printf '%s' "$ahead" | jq -c --arg k "$key" --argjson bb "${behind:-null}" --arg lv "$lv" "$GITLAB_JQ$BITBUCKET_JQ"'
      .commits as $c | ($c | length) as $n
      | [$c[] | (.message // "" | capture("\\(pull request #(?<n>[0-9]+)\\)") | .n) // empty] as $prs
      | (($c[0] as $h | if $h == null then null else ($h | landed($c; .; .hash; .parents[0].hash?)) end | .date | bbdate)
          // ([$c[].date | bbdate] | min)) as $o
      | {key:$k, value:{commits:$n, prs:($prs | unique | length), partial:.partial, behindBy:$bb, risk:null,
          status:(if $bb == null then null elif $n > 0 and $bb > 0 then "diverged" elif $n > 0 then "ahead" elif $bb > 0 then "behind" else "identical" end),
          oldestAt:(if $o == null or $lv == "" then $o else [$o, ($lv | bbdate)] | max end)}}' > "$f" 2>/dev/null || rm -f "$f"
}

# The record open_prs_of writes; 10 pages of 50 at most.
bitbucket_open_prs_of() {
  local repo="$1" out="$2" url page chunk all=""
  url="$(bitbucket_repo "$repo")/pullrequests?state=OPEN&pagelen=50"
  for page in 1 2 3 4 5 6 7 8 9 10; do
    chunk="$(bitbucket_api "$url" 2>/dev/null)" || return 0
    printf '%s' "$chunk" | jq -e '.values | type == "array"' >/dev/null 2>&1 || return 0
    all="$all$(printf '%s' "$chunk" | jq -c '.values[]')"$'\n'
    url="$(printf '%s' "$chunk" | jq -r '.next // empty')"
    [ -n "$url" ] || break
  done
  printf '%s' "$all" | jq -s -c --arg k "$repo" --argjson p "$([ -z "$url" ] && echo false || echo true)" \
    '{key:$k, value:{all:length, partial:$p, drafts:(map(select(.draft == true)) | length),
       bots:(map(select((.author.type // "") == "app_user" or ((.author.display_name // "") | test("dependabot|renovate|\\[bot\\]|(^|[-_ ])bot$"; "i")))) | length)}}' \
    > "$out/$(githost_cache_name "$repo").json" 2>/dev/null || true
}

bitbucket_default_branch() { bitbucket_api "$(bitbucket_repo "$1")" 2>/dev/null | jq -r '.mainbranch.name // empty' 2>/dev/null || true; }

par_fn bitbucket_token bitbucket_api bitbucket_repo bitbucket_commits bitbucket_head_of bitbucket_pending_of bitbucket_open_prs_of \
  die http_call curl_cfg_quote curl_url_cfg http_retry_after http_trace http_notfound_hint
export BITBUCKET_KEYCHAIN BITBUCKET_JQ
