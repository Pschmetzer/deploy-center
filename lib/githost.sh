# shellcheck shell=bash
# lib/githost.sh — where a repo lives (GitHub or GitLab), and the GitLab side of "what waits".
#
# Sourced by `deploys` after its GitHub functions (head_of, pending_of, open_prs_of). GitHub stays
# exactly as it was: the dispatchers below hand a GitHub repo to those functions unchanged.
#
# How a repo is written in the JSON (`.repo`):
#   owner/name                    GitHub, as before
#   gitlab.com/group/sub/name     GitLab: the host first, then the full project path
#   git.example.com/group/name    a self-managed GitLab (see githost_of for when it counts as one)
#
# GitLab is read with `glab api` when glab is installed, else with curl against
# https://${GITLAB_HOST:-gitlab.com}/api/v4. GITLAB_TOKEN goes to curl on stdin, never in argv,
# and only to the host GITLAB_HOST names (gitlab.com by default): a repo URL from a platform
# must not be able to send the token elsewhere. See docs/GITLAB.md.

# The GitLab host the token is for, without scheme or trailing slash.
gitlab_host() { local h="${GITLAB_HOST:-gitlab.com}"; h="${h#*://}"; echo "${h%/}"; }

# "host path" of a repo URL or slug: https://, ssh:// and git@host:path forms, .git dropped.
# A bare owner/name is GitHub. A port stays with the host (git.example.com:8443): the API is
# asked there. Only an ssh:// port is dropped, since that is the SSH port, not the web one.
githost_split() {
  githost_split_v "${1:-}"
  printf '%s %s\n' "$GITHOST_HOST" "$GITHOST_PATH"
}
# The same, into GITHOST_HOST and GITHOST_PATH: no subshell, no tr (a list of hundreds of repos asks once per repo).
githost_split_v() {
  local r="${1:-}" ssh=""
  r="${r%/}"; r="${r%.git}"
  case "$r" in
    ssh://*|git+ssh://*) r="${r#*://}"; r="${r#*@}"; ssh=1 ;;
    *://*) r="${r#*://}"; r="${r#*@}" ;;
    git@*:*) r="${r#git@}"; r="${r/://}" ;;
  esac
  local first="${r%%/*}"
  [ -z "$ssh" ] || first="${first%%:*}"
  case "$first" in
    *.*|*:*)
      # tr only for a host with capitals (rare): bash 3.2 has no ${first,,}.
      case "$first" in *[A-Z]*) first="$(printf '%s' "$first" | tr '[:upper:]' '[:lower:]')" ;; esac
      GITHOST_HOST="$first"; GITHOST_PATH="${r#*/}" ;;
    *) GITHOST_HOST="github.com"; GITHOST_PATH="$r" ;;
  esac
}

# github | gitlab | unknown, from a repo URL or the slug in `.repo`.
# GitLab: gitlab.com, the host in GITLAB_HOST, a host in DEPLOYS_GITLAB_HOSTS (spaces between),
# or a host with "gitlab" in its name that glab itself knows (its config.yml lists it): a name alone
# is not enough, or a shared deploy-center.json could send project paths to any "gitlab.<other>" host
# that glab holds a token for. Anything else (Bitbucket, Gitea, ...) is unknown.
glab_knows_host() {  # glab_knows_host <host>
  local c="${GLAB_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/glab-cli}/config.yml"
  [ -f "$c" ] && grep -qE "^[[:space:]]+$(printf '%s' "$1" | sed 's/[.[\*^$]/\\&/g'):[[:space:]]*$" "$c" 2>/dev/null
}
githost_of() {
  local host path h
  githost_split_v "${1:-}"; host="$GITHOST_HOST"; path="$GITHOST_PATH"
  [ -n "$path" ] && [ "$path" != "$host" ] || { echo unknown; return; }
  case "$host" in
    github.com|www.github.com) echo github; return ;;
    gitlab.com|"$(gitlab_host)") echo gitlab; return ;;
  esac
  for h in ${DEPLOYS_GITLAB_HOSTS:-}; do [ "$host" = "$h" ] && { echo gitlab; return; }; done
  case "$host" in *gitlab*) if glab_knows_host "$host"; then echo gitlab; else echo unknown; fi ;; *) echo unknown ;; esac
}

# jq: a platform's repo URL to the `.repo` slug. GitHub stays owner/name, as before; any other
# host keeps its name in front (gitlab.com/group/name).
# shellcheck disable=SC2016,SC2089,SC2034
GITHOST_SLUG_JQ='(sub("^https://github.com/";"") | sub("^https?://";"") | sub("\\.git$";"") | sub("/$";""))'
# jq: the slug of a Vercel link: GitHub {org, repo}; GitLab {projectUrl} or {projectNamespace, projectName}.
# Used by deploys (vercel json, vercel_off).
# shellcheck disable=SC2016,SC2089,SC2034
GITHOST_VERCEL_LINK_JQ='(if .type == "gitlab" then
    (if .projectUrl then (.projectUrl | '"$GITHOST_SLUG_JQ"') elif .projectNamespace and .projectName
     then "gitlab.com/\(.projectNamespace)/\(.projectName)" else null end)
  elif (.type == "github" or .type == null) and .org and .repo then "\(.org)/\(.repo)"
  # Bitbucket (owner/slug) and anything else: not a repo the git-host code can ask, so none.
  else null end)'

# The GitLab token: GITLAB_TOKEN, else the keychain entry `deploys gitlab set-token` saved.
# Empty when there is none. Never printed anywhere else. Another host than GITLAB_HOST gets only
# its own entry, deploy-center-gitlab:<host> (docs/GITLAB.md), never the main token.
GITLAB_KEYCHAIN="deploy-center-gitlab"
gitlab_token() {  # gitlab_token [host]
  if [ -n "${1:-}" ] && [ "$1" != "$(gitlab_host)" ]; then
    command -v security >/dev/null 2>&1 || return 0
    security find-generic-password -a "${USER:-$(id -un)}" -s "$GITLAB_KEYCHAIN:$1" -w 2>/dev/null || true
    return 0
  fi
  if [ -n "${GITLAB_TOKEN:-}" ]; then printf '%s' "$GITLAB_TOKEN"; return 0; fi
  command -v security >/dev/null 2>&1 || return 0
  security find-generic-password -a "${USER:-$(id -un)}" -s "$GITLAB_KEYCHAIN" -w 2>/dev/null || true
}

# Whether any git host can be asked at all. Without one, `with_heads` adds no heads.
githost_available() {
  type -P gh >/dev/null 2>&1 || type -P glab >/dev/null 2>&1 || [ -n "$(gitlab_token)" ]
}

# ---------- dispatch: same arguments and output files as the GitHub functions ----------

githost_head_of() {
  case "$(githost_of "$1")" in github) head_of "$@" ;; gitlab) gitlab_head_of "$@" ;; esac
  return 0
}
githost_pending_of() {
  case "$(githost_of "$1")" in github) pending_of "$@" ;; gitlab) gitlab_pending_of "$@" ;; esac
  return 0
}
githost_open_prs_of() {
  case "$(githost_of "$1")" in github) open_prs_of "$@" ;; gitlab) gitlab_open_prs_of "$@" ;; esac
  return 0
}

# ---------- GitLab ----------

# GET one API path (with query) on a GitLab host; the body on stdout. On failure: "HTTP <code>"
# (and the answer) on stderr, exit 1. glab when installed (DEPLOYS_GITLAB_CURL=1 forces curl).
# Every call is a read: a rate limit (429), a server error (5xx), no answer or a hung glab
# (DEPLOYS_GITLAB_TIMEOUT seconds, 60) is asked again, three times in all, 2 s then 4 s apart.
gitlab_api() {
  local host="$1" path="$2" out code tok="" try err rc
  if [ -z "${DEPLOYS_GITLAB_CURL:-}" ] && type -P glab >/dev/null 2>&1; then
    err="$(mktemp)"
    for try in 1 2 3; do
      rc=0
      # limit_run (deploys), not alarm and exec: glab is a Go program, which ignores SIGALRM. A hung one ends with 124.
      if command -v perl >/dev/null 2>&1; then
        out="$(limit_run "${DEPLOYS_GITLAB_TIMEOUT:-60}" "" glab api --hostname "$host" "$path" 2>"$err")" || rc=$?
      else
        out="$(glab api --hostname "$host" "$path" 2>"$err")" || rc=$?
      fi
      [ "$rc" = 0 ] && break
      [ "$try" -lt 3 ] && { [ "$rc" = 124 ] || grep -qE 'HTTP (429|5[0-9][0-9])|timed? ?out|connection (refused|reset)' "$err"; } \
        || break
      sleep $((try * 2))
    done
    [ "$rc" = 124 ] && echo "gitlab: no answer from glab in ${DEPLOYS_GITLAB_TIMEOUT:-60} s" >> "$err"
    cat "$err" >&2; rm -f "$err"
    [ "$rc" = 0 ] || return 1
    printf '%s\n' "$out"; return 0
  fi
  tok="$(gitlab_token "$host")"
  # The token goes into a line of curl's config: a quote, backslash or line break would add a directive.
  case "$tok" in *[\"\\]*|*[[:cntrl:]]*) echo "gitlab: the token has a character a token cannot have (quote, backslash or line break): set GITLAB_TOKEN again" >&2; return 1;; esac
  local cerr; cerr="$(umask 077; mktemp)"
  local wait ra
  for try in 1 2 3; do
    # The token on stdin as a curl config line, so it never shows in the process list.
    out="$( { [ -z "$tok" ] || printf 'header = "PRIVATE-TOKEN: %s"\n' "$tok"; } \
      | curl -sS --connect-timeout 10 --max-time 60 -H "Accept: application/json" -D "$cerr.h" -K - -w '\n%{http_code}' \
        "https://$host/api/v4/$path" 2>"$cerr")" || out=$'\n000'
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    case "$code" in 429|5*|000)
      if [ "$try" -lt 3 ]; then
        # A rate limit says how long to wait (Retry-After, in seconds); at most a minute is waited.
        wait=$((try * 2)); ra=""
        [ "$code" != 429 ] || ra="$(sed -n 's/^[Rr][Ee][Tt][Rr][Yy]-[Aa][Ff][Tt][Ee][Rr]:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$cerr.h" 2>/dev/null | head -n 1)"
        if [ -n "$ra" ]; then [ "${#ra}" -le 4 ] || ra=60; wait=$((10#$ra)); [ "$wait" -le 60 ] || wait=60; fi
        sleep "$wait"; continue
      fi ;;
    esac
    break
  done
  if [[ "$code" != 2* ]]; then
    # HTTP 000 has no body: curl's own line says why (certificate, DNS, timeout).
    [ -n "$out" ] || out="$(tail -n 1 "$cerr" 2>/dev/null | cut -c1-200)"
    rm -f "$cerr" "$cerr.h"; echo "gitlab: HTTP $code: $(printf '%s' "$out" | head -c 300)" >&2
    case "$code:$tok" in 401:|403:|404:)
      [ "$host" = "$(gitlab_host)" ] || echo "gitlab: no token was sent to $host (the main token goes to $(gitlab_host) only): save one for it, see docs/GITLAB.md" >&2 ;;
    esac
    return 1
  fi
  rm -f "$cerr" "$cerr.h"
  printf '%s' "$out"
}

# A path or ref for a URL: group/name -> group%2Fname. Byte by byte in the C locale, without a jq per call.
gitlab_enc() {
  local LC_ALL=C s="$1" out="" i c n h
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    case "$c" in
      [a-zA-Z0-9._~-]) out="$out$c" ;;
      # bash 3.2 gives a byte above 127 as a negative number.
      *) printf -v n '%d' "'$c"; printf -v h '%%%02X' $((n & 255)); out="$out$h" ;;
    esac
  done
  printf '%s' "$out"
}
# "host project-id" of a slug.
gitlab_project() { githost_split_v "$1"; printf '%s %s\n' "$GITHOST_HOST" "$(gitlab_enc "$GITHOST_PATH")"; }

# jq helpers: GitLab dates carry fractions and an offset (2026-01-02T01:00:00.000+01:00), which
# fromdateiso8601 does not read. Bots: GitLab marks few, so names decide (Renovate, Dependabot,
# project and group access-token bots).
# A jq program, not a command: SC2089/SC2090 do not apply.
# shellcheck disable=SC2016,SC2089
GITLAB_JQ='def gldate: (. // null) | if . == null then null else sub("\\.[0-9]+"; "")
    | if test("Z$") then fromdateiso8601
      else capture("^(?<d>.*T[0-9:]+)(?<s>[+-])(?<h>[0-9]{2}):?(?<m>[0-9]{2})$") as $c
        | ($c.d + "Z" | fromdateiso8601) - (if $c.s == "-" then -1 else 1 end) * (($c.h | tonumber) * 3600 + ($c.m | tonumber) * 60) end end;
  def glbot: ((.bot // false) or ((.username // .author_name // "") | test("\\[bot\\]|dependabot|renovate|^(project|group)_[0-9]+_bot|(^|[-_ ])bot$"; "i"))
    or ((.author_email // "") | test("\\[bot\\]|dependabot|renovate|noreply.*bot|bot@"; "i")));
  def glmr: (.message // "" | (capture("See merge request [^!\\s]*!(?<n>[0-9]+)") // capture("\\(!(?<n>[0-9]+)\\)")) | .n | tonumber) // null;
  # A comparison with the .files GitHub gives ({filename, additions, deletions}), for RISK_DEF.
  def glfiles: .files = [(.diffs // [])[] | {filename:(.new_path // .old_path),
      additions:((.diff // "") | split("\n") | map(select(startswith("+"))) | length),
      deletions:((.diff // "") | split("\n") | map(select(startswith("-"))) | length)}];
  # For both hosts. The commit that put the oldest waiting change on the branch ("waiting since" comes from it): the
  # end of the first-parent line of $head in the comparison (a branch commit is older than the day it was merged).
  # id and up name a commit and its first parent; null when the head or its parents are not known.
  def landed($cm; $head; id; up): ($cm | map({key: id, value: .}) | from_entries) as $by
    | def go: ($by[up // ""]) as $p | if $p then ($p | go) else . end;
      if $head == null or ($head | up) == null then null else ($head | go) end;'
# shellcheck disable=SC2090
export GITLAB_JQ

# The file name for a key like group/app@ref, the same as deploys' cache_name (used when it
# is there): "/" and "@" become "_"; a key with a "_" of its own also gets its checksum, so
# a_b/c@main and a/b_c@main do not meet in one file (PRV-129). Readers glob the folder and
# go by the key inside, so only the names change.
githost_cache_name() {
  if declare -F cache_name >/dev/null; then cache_name "$1"; return; fi
  local n; n="$(printf '%s' "$1" | tr '/@' '__')"
  case "$1" in *_*) n="$n-$(printf '%s' "$1" | cksum | cut -d' ' -f1)" ;; esac
  printf '%s' "$n"
}

gitlab_head_of() {
  local repo="$1" ref="$2" out="$3" host id
  local f ans; f="$out/$(githost_cache_name "$repo@$ref").json"
  read -r host id < <(gitlab_project "$repo")
  if ans="$(gitlab_api "$host" "projects/$id/repository/commits/$(gitlab_enc "$ref")" 2>"$f.err")"; then
    echo "$ans" | jq -c --arg k "$repo@$ref" "$GITLAB_JQ"'{key:$k, value:{at:(.committed_date | gldate), msg:(.title // (.message | split("\n")[0])), sha:.id}}' \
      > "$f" 2>/dev/null || rm -f "$f"
  elif declare -F head_why >/dev/null; then
    jq -nc --arg k "$repo@$ref" --arg e "$(head_why "$f.err" GitLab | sed 's/(gh auth login)/(glab auth login, or deploys gitlab set-token)/')" '{key:$k, value:{error:$e}}' > "$f" 2>/dev/null || true
  fi
  rm -f "$f.err"
}

# The same record pending_of writes: commits from the live commit to the branch, the merge
# requests among them, and how the branch stands to what is live. GitLab's compare has no
# ahead/behind, so: ahead = the commits listed; the merge base decides ahead, behind or diverged,
# and only when live is not an ancestor is the other direction compared for behindBy.
gitlab_pending_of() {
  local repo="$1" base="$2" ref="$3" out="$4" key f host id cmp mb status behind="null" n
  key="$repo@$base@$ref"; f="$out/$(githost_cache_name "$key").json"
  read -r host id < <(gitlab_project "$repo")
  if ! cmp="$(gitlab_api "$host" "projects/$id/repository/compare?from=$(gitlab_enc "$base")&to=$(gitlab_enc "$ref")" 2>"$f.err")"; then
    # As on GitHub, only a 404 (the live commit is gone: branch rewritten) is a record. GitLab
    # also answers 404 for a private project it will not show: rewritten only when the branch
    # itself can be read, else no record (not known), not "history rewritten" for every such repo.
    if grep -qE 'HTTP 404|404 Not Found|Ref Not Found' "$f.err" \
      && gitlab_api "$host" "projects/$id/repository/commits/$(gitlab_enc "$ref")" >/dev/null 2>&1; then
      jq -nc --arg k "$key" '{key:$k, value:{rewritten:true}}' > "$f"
    fi
    rm -f "$f.err"; return 0
  fi
  rm -f "$f.err"
  n="$(echo "$cmp" | jq '.commits | length' 2>/dev/null)" || return 0
  mb="$(gitlab_api "$host" "projects/$id/repository/merge_base?refs%5B%5D=$(gitlab_enc "$base")&refs%5B%5D=$(gitlab_enc "$ref")" 2>/dev/null | jq -r '.id // empty' 2>/dev/null)"
  if [ -z "$mb" ]; then status=null
  elif [ "${mb#"$base"}" != "$mb" ]; then  # live (full or short sha) is the merge base
    [ "$n" -gt 0 ] && status='"ahead"' || status='"identical"'; behind=0
  else
    behind="$(gitlab_api "$host" "projects/$id/repository/compare?from=$(gitlab_enc "$ref")&to=$(gitlab_enc "$base")" 2>/dev/null | jq '.commits | length' 2>/dev/null)" || behind=null
    [ -n "$behind" ] || behind=null
    [ "$n" -gt 0 ] && status='"diverged"' || status='"behind"'
  fi
  # Waiting since: never before the live commit (see pending_of).
  local lv; lv="$(gitlab_api "$host" "projects/$id/repository/commits/$(gitlab_enc "$base")" 2>/dev/null | jq -r '.committed_date // empty' 2>/dev/null)" || lv=""
  # The risk of the diff, as on GitHub, from the diffs of the same answer: no extra call.
  echo "$cmp" | jq -c --arg k "$key" --argjson st "$status" --argjson bb "$behind" --arg lv "$lv" "${RISK_DEF:-def risk: null;}$GITLAB_JQ"'
      (glfiles | risk) as $risk
      | [.commits[] | {sha:.id, n:glmr}] as $c
      | {key:$k, value:{commits:(.commits | length), status:$st, behindBy:$bb,
          nums:[$c[] | .n // empty],
          # GitLab lists every commit of a comparison: the count is never a floor.
          partial:false,
          oldestAt:(((.commit.id as $h | landed(.commits; first(.commits[] | select(.id == $h)) // null; .id; .parent_ids[0]?)
              | .committed_date | gldate) // ([.commits[].committed_date | gldate] | min)) as $o
            | if $o == null or $lv == "" then $o else [$o, ($lv | gldate)] | max end), risk:$risk,
          bare:([$c[] | select(.n == null) | .sha])}}' > "$f" 2>/dev/null || return 0
  # A squash or fast-forward merge often leaves no !number in the message. For a few such
  # commits, ask which merged MR they came from; numbers are counted once.
  # Which merged MR a commit came from does not change: each answer is kept, one file per commit
  # (gitlab_mrs_of), so a refresh asks only for commits it has not seen.
  local bare nums
  bare="$(jq -r '.value.bare | if length <= 10 then .[] else empty end' "$f")"
  nums="$(for s in $bare; do gitlab_mrs_of "$host" "$id" "$s"; done | jq -sc '.')"
  # --slurpfile, not --argjson: a long list is not put into one argument.
  printf '%s' "${nums:-[]}" > "$f.n"
  jq -c --slurpfile more "$f.n" '.value.prs = ((.value.nums + $more[0]) | unique | length) | del(.value.bare, .value.nums)' "$f" > "$f.t" && mv "$f.t" "$f"
  rm -f "$f.n"
}

# gitlab_mrs_of <host> <project id> <sha>: the iids of the merged MRs a commit came from, one a
# line. Kept in <config>/cache/gitlab-mrs/ once GitLab answered (an empty answer for ten minutes); a failed answer is not kept.
gitlab_mrs_of() {
  local d f out
  d="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/cache/gitlab-mrs"
  f="$d/$(printf '%s_%s_%s' "$1" "$2" "$3" | tr -c 'A-Za-z0-9._-' '_')"
  # An answer with numbers is kept for good; an empty one only for ten minutes (the MR may still be open).
  if [ -f "$f" ] && { [ -s "$f" ] || [ -z "$(find "$f" -mmin +10 2>/dev/null)" ]; }; then cat "$f"; return 0; fi
  out="$(gitlab_api "$1" "projects/$2/repository/commits/$3/merge_requests" 2>/dev/null)" || return 0
  out="$(printf '%s' "$out" | jq -r '.[] | select(.state == "merged") | .iid' 2>/dev/null)" || return 0
  if mkdir -p "$d" 2>/dev/null; then
    printf '%s\n' "$out" | grep . > "$f.$$" || : > "$f.$$"
    mv -f "$f.$$" "$f" 2>/dev/null || rm -f "$f.$$"
  fi
  printf '%s\n' "$out" | grep . || true
}

# Open merge requests: all, drafts, bots. The same record open_prs_of writes. Up to five pages
# of 100 (a page with fewer is the last); more than 500 count as 500.
gitlab_open_prs_of() {
  local repo="$1" out="$2" host id page=1 chunk all=""
  read -r host id < <(gitlab_project "$repo")
  while [ "$page" -le 5 ]; do
    chunk="$(gitlab_api "$host" "projects/$id/merge_requests?state=opened&per_page=100&page=$page" 2>/dev/null)" || return 0
    printf '%s' "$chunk" | jq -e 'type == "array"' >/dev/null 2>&1 || return 0
    # The pages are kept one to a line and added once at the end (jq -s add): adding page by page read the whole list again each time.
    all="$all"$'\n'"$(printf '%s' "$chunk" | jq -c .)"
    [ "$(printf '%s' "$chunk" | jq 'length')" -ge 100 ] || break
    page=$((page + 1))
  done
  all="$(printf '%s\n' "$all" | jq -s -c 'map(select(type == "array")) | add // []')"
  printf '%s' "$all" \
    | jq -c --arg k "$repo" "$GITLAB_JQ"'{key:$k, value:{all:length, partial:(length >= 500),
        drafts:(map(select(.draft // .work_in_progress // false)) | length), bots:(map(select(.author | glbot)) | length)}}' \
    > "$out/$(githost_cache_name "$repo").json" 2>/dev/null || true
}

# `deploys details` for a GitLab repo: the same JSON as for GitHub. Checks come from the commit
# statuses of the branch head (one per CI job). Open MRs have no CI state in GitLab's list: "none".
gitlab_details() {
  local repo="$1" base="${2:-}" ref="${3:-main}" host id path dt sha cmperr=""
  read -r host id < <(gitlab_project "$repo"); read -r _ path < <(githost_split "$repo")
  dt="$(mktemp -d)"; echo null > "$dt/cmp"
  if [ -n "$base" ] && [ "$base" != "null" ]; then
    # Through a file: with its diffs a comparison can be megabytes. The diffs are only counted.
    gitlab_api "$host" "projects/$id/repository/compare?from=$(gitlab_enc "$base")&to=$(gitlab_enc "$ref")" 2>/dev/null \
      | jq '.diffs = [(.diffs // [])[] | {filename:(.new_path // .old_path),
              additions:((.diff // "") | split("\n") | map(select(startswith("+"))) | length),
              deletions:((.diff // "") | split("\n") | map(select(startswith("-"))) | length)}]' > "$dt/cmp.t" 2>/dev/null \
      && [ -s "$dt/cmp.t" ] && mv "$dt/cmp.t" "$dt/cmp"
    # Not compared is not "0 commits": said in compareError, as details does for GitHub.
    [ "$(head -c 4 "$dt/cmp")" != null ] || cmperr="GitLab could not compare $base with $ref"
  fi
  sha="$(jq -r '.commit.id // empty' "$dt/cmp")"
  [ -n "$sha" ] || sha="$(gitlab_api "$host" "projects/$id/repository/commits/$(gitlab_enc "$ref")" 2>/dev/null | jq -r '.id // empty' 2>/dev/null)"
  { [ -n "$sha" ] && gitlab_api "$host" "projects/$id/repository/commits/$sha/statuses?per_page=100" 2>/dev/null \
      | jq '{total:length, failed:(map(select(.status == "failed" or .status == "canceled")) | length),
             running:(map(select(.status == "running" or .status == "pending" or .status == "created")) | length)}' 2>/dev/null; } > "$dt/checks" \
    || echo null > "$dt/checks"
  [ -s "$dt/checks" ] || echo null > "$dt/checks"
  gitlab_api "$host" "projects/$id/merge_requests?state=opened&per_page=50&order_by=updated_at" 2>/dev/null \
    | jq "$GITLAB_JQ"'[.[] | {number:.iid, title, author:.author.username, bot:(.author | glbot),
          draft:(.draft // .work_in_progress // false), updatedAt:.updated_at, url:.web_url, ci:"none"}]' > "$dt/open" 2>/dev/null \
    || echo '[]' > "$dt/open"
  [ -s "$dt/open" ] || echo '[]' > "$dt/open"
  # Same list of risky files as `details` for GitHub (risky_files of RISK_DEF in lib/risk.sh).
  jq -n --slurpfile c "$dt/cmp" --slurpfile checks "$dt/checks" --slurpfile open "$dt/open" --arg cmperr "$cmperr" \
     --arg url "https://$host/$path/-/compare/$base...$ref" "${RISK_DEF:-}$GITLAB_JQ"'
    ($c[0] // {}) as $c |
    {commits:[($c.commits // [])[] | {sha:.id[0:7], full:.id, url:.web_url, msg:(.title // (.message | split("\n")[0])),
               author:.author_name, bot:glbot, at:(.committed_date | gldate), pr:glmr}] | sort_by(.at) | reverse,
     files:($c.diffs // [] | length), additions:($c.diffs // [] | map(.additions) | add // 0),
     deletions:($c.diffs // [] | map(.deletions) | add // 0),
     risky:({files:($c.diffs // [])} | risky_files),
     onlyDocs:({files:($c.diffs // [])} | only_docs),
     onlyBots:(($c.commits // []) | length > 0 and all(glbot)),
     compareUrl:(if $c.commits then ($c.web_url // $url) else null end),
     checks:$checks[0], open:$open[0], compareError:(if $cmperr == "" then null else $cmperr end)}'
  rm -rf "$dt"
}

# `deploys ci` and --when-green for a GitLab repo: the newest pipeline of the commit, as one line
# of the same JSON ci_of gives for GitHub. GitLab already sums the jobs up (allow_failure jobs do
# not turn it red). A pipeline that waits for a person (manual, scheduled) is not "running": it
# would never end, so it counts as no checks. Not readable: unknown, final (no 30 minute wait).
gitlab_ci_of() {  # gitlab_ci_of <slug> <sha or branch>
  local host id c e
  read -r host id < <(gitlab_project "$1")
  e="$(mktemp)"
  if ! c="$(gitlab_api "$host" "projects/$id/repository/commits/$(gitlab_enc "$2")" 2>"$e")"; then
    jq -nc --arg w "$(if declare -F head_why >/dev/null; then head_why "$e" GitLab; else tail -n 1 "$e" | cut -c1-150; fi)" \
      '{state:"unknown", final:true, reason:"GitLab could not be asked: \($w)"}'
    rm -f "$e"; return 0
  fi
  rm -f "$e"
  echo "$c" | jq -c '(.last_pipeline // null) as $p
    | if $p == null then {state:"none", reason:"no pipeline on this commit", checks:0, failed:0, running:0}
      else ($p.status // "") as $s | "pipeline #\($p.id // "?")" as $n
        | if $s == "success" then {state:"green", reason:"\($n) passed", checks:1, failed:0, running:0}
          elif ($s | IN("failed", "canceled")) then {state:"red", reason:"\($n) \($s)", checks:1, failed:1, running:0}
          elif ($s | IN("created", "waiting_for_resource", "preparing", "pending", "running")) then {state:"pending", reason:"\($n) is \($s)", checks:1, failed:0, running:1}
          else {state:"none", reason:"\($n) is \($s) (nothing runs by itself)", checks:1, failed:0, running:0} end end' 2>/dev/null \
    || echo '{"state":"unknown","final":true,"reason":"GitLab gave an answer that could not be read"}'
}

# `deploys risk` for a GitLab repo: the risk of what waits between <base> and <ref>. Fails when
# GitLab cannot compare them.
gitlab_risk_of() {  # gitlab_risk_of <slug> <base> <ref>
  local host id
  read -r host id < <(gitlab_project "$1")
  gitlab_api "$host" "projects/$id/repository/compare?from=$(gitlab_enc "$2")&to=$(gitlab_enc "$3")" 2>/dev/null \
    | jq -ce "$RISK_DEF$GITLAB_JQ"'glfiles | risk' 2>/dev/null
}

# The default branch of a repo on GitLab; empty when it cannot be read.
gitlab_default_branch() {
  local host id; read -r host id < <(gitlab_project "$1")
  gitlab_api "$host" "projects/$id" 2>/dev/null | jq -r '.default_branch // empty' 2>/dev/null || true
}

# The project id Vercel's gitSource needs for a GitLab repo (`vercel map`).
gitlab_project_id() { local host id; read -r host id < <(gitlab_project "$1"); gitlab_api "$host" "projects/$id" 2>/dev/null | jq -r '.id // empty'; }

# For doctor: whether GitLab can be read with the login or token here.
gitlab_logged_in() {
  if type -P glab >/dev/null 2>&1 && glab auth status --hostname "$(gitlab_host)" >/dev/null 2>&1; then return 0; fi
  [ -n "$(gitlab_token)" ] && DEPLOYS_GITLAB_CURL=1 gitlab_api "$(gitlab_host)" user >/dev/null 2>&1
}
# The GitLab user, for `deploys where`.
gitlab_user() { gitlab_api "$(gitlab_host)" user 2>/dev/null | jq -r '.username // empty' 2>/dev/null; }

par_fn gitlab_host githost_cache_name githost_split githost_split_v githost_of githost_head_of githost_pending_of githost_open_prs_of \
  gitlab_api gitlab_enc gitlab_project gitlab_head_of gitlab_pending_of gitlab_open_prs_of gitlab_mrs_of gitlab_token
export GITLAB_KEYCHAIN

# diff_link <repo> <project row JSON>: the last line of `deploys diff`, the same comparison on GitHub (GitHub repos only).
diff_link() {
  local sh rf
  sh="$(jq -r '.lastSha // empty' <<<"$2")"; rf="$(jq -r '.ref // empty' <<<"$2")"
  [ -z "$sh" ] || [ -z "$rf" ] || [ "$(githost_of "$1")" != github ] || echo "In the browser: https://github.com/$1/compare/$sh...$rf"
}

# project_repo_url <platform> <id> <name>: the web address of the repository a project deploys from (`open --repo`).
project_repo_url() {
  local r
  r="$(DEPLOYS_ONLY="$3" DEPLOYS_ONLY_ID="$2" "$SELF" "$1" json | jq -r --arg p "$3" --arg id "$2" '[.[] | select(.id == $id or .name == $p)][0].repo // empty')"
  [ -n "$r" ] || die "$3 has no known repo"
  case "$(githost_of "$r")" in github) echo "https://github.com/$r" ;; *) echo "https://$r" ;; esac
}

# gh_key_row: the row of `deploys creds` for the GitHub token gh uses, or nothing without one (no gh, not logged in, no
# network). GitHub names the end of an expiring token in the header github-authentication-token-expiration of every answer
# ("2027-01-05 10:00:00 UTC", or with +0100); a token without an end has no such header. Only headers are read, never a key.
gh_key_row() {
  local head status exp src=login
  type -P gh >/dev/null 2>&1 || return 0
  head="$(gh api -i user 2>/dev/null | tr -d '\r' | sed '/^$/q')" || true
  status="$(printf '%s\n' "$head" | sed -n '1s|^HTTP/[0-9.]* \([0-9]\{3\}\).*|\1|p')"
  case "$status" in 200|401) ;; *) return 0 ;; esac
  [ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ] || src=environment
  exp="$(printf '%s\n' "$head" | grep -i '^github-authentication-token-expiration:' | head -n 1 | cut -d: -f2- | sed 's/^ *//; s/ *$//')" || exp=""
  jq -nc --arg s "$src" --arg st "$status" --arg e "$exp" '
    def when: (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}) (?<t>[0-9]{2}:[0-9]{2}:[0-9]{2}) (?:UTC|(?<sg>[+-])(?<h>[0-9]{2})(?<m>[0-9]{2}))$") // null)
      | if . == null then null else ("\(.d)T\(.t)Z" | fromdateiso8601) - (if .sg == null then 0 else ((.h | tonumber) * 3600 + (.m | tonumber) * 60) * (if .sg == "-" then -1 else 1 end) end) end;
    ($e | when) as $at
    | {platform:"github", label:"GitHub", source:$s, accepted:($st == "200"), state:(if $st == "200" then "ok" else "rejected" end),
       keyAgeDays:null, rotate:false, expiresAt:(if $at == null then null else ($at | todate) end),
       expiresInDays:(if $at == null then null else (($at - now) / 86400 | floor) end)}'
}

# `deploys diff <project> --files|--stat [--only risky]`: the files of the comparison live...branch, one a line; --stat adds
# the added and removed lines and a total; risky ones (RISK_DEF, as `risk` reads them) are marked, --only risky keeps those.
diff_files() {  # diff_files diff <project> [options]
  local usage='Usage: deploys diff <project> [--files | --stat] [--only risky] [--json]' p="" stat="" only="" j repo base ref out
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --files) ;; --stat) stat=1 ;;
      --only) [ "${2:-}" = risky ] || die_usage "--only takes: risky"; only=1; shift ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  safe_arg "$p"; resolve "$p"; p="$PNAME"
  j="$(DEPLOYS_ONLY="$p" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json | jq -c --arg p "$p" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // empty')"
  [ -n "$j" ] || die "$p not found"
  repo="$(jq -r '.repo // empty' <<<"$j")"; base="$(jq -r '.lastSha // empty' <<<"$j")"; ref="$(jq -r '.ref // empty' <<<"$j")"
  [ -n "$repo" ] || die "$p has no known repo"
  [ -n "$base" ] || die "The live commit of $p is not known, so there is nothing to compare."
  safe_repo "$repo"; safe_ref "$base"
  [ -n "$ref" ] || ref="$(default_branch_of "$repo")"; [ -n "$ref" ] || die "$p has no known branch"; safe_ref "$ref"
  [ "$(githost_of "$repo")" = github ] || die "diff --files and --stat read GitHub compare data; for GitLab: git diff --stat $base..$ref"
  # .risk is not asked for: the names are enough for risky_files, so no patch is kept.
  out="$(gh api --cache 5m "repos/$repo/compare/$base...$(ref_enc "$ref")" 2>/dev/null \
    | jq -c --arg p "$p" --arg only "$only" "$RISK_DEF"'
        risky_files as $r | (.files // []) as $f
        | {project:$p, partial:(($f | length) >= 300),
           files:[$f[] | .filename as $n | {file:$n, status:(.status // "modified"), additions:(.additions // 0), deletions:(.deletions // 0), risky:($r | index($n) != null)}
                  | select($only == "" or .risky)]}')" && [ -n "$out" ] || die "GitHub could not compare what is live with $ref (rewritten branch, or gh not logged in?)"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r --arg stat "$stat" --arg only "$only" '
    (if .files == [] then (if $only == "" then "No file differs from what is live." else "No risky file among what waits." end)
     else (.files[] | if $stat == "" then .file + (if .risky then "  (risky)" else "" end)
                      else "+\(.additions)\t-\(.deletions)\t\(.file)" + (if .status != "modified" then " [\(.status)]" else "" end) + (if .risky then "  (risky)" else "" end) end),
          (if $stat == "" then empty else "\(.files | length) file\(if (.files | length) == 1 then "" else "s" end), +\([.files[].additions] | add) -\([.files[].deletions] | add)" end) end),
    (if .partial then "GitHub lists 300 files at most: there may be more." else empty end)' <<<"$out"
}
