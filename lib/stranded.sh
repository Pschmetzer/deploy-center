# shellcheck shell=bash
# lib/stranded.sh — work left behind in local checkouts, and a rescue to a draft pull request.
#
#   deploys repos stranded [--json] [--cached] [--max-age <minutes>]
#                                                   checkouts and worktrees with uncommitted changes or commits that
#                                                   are on no remote; read-only. --cached: the last result, no git.
#   deploys repos rescue <folder> [--yes] [--json]  without --yes what it would do; with --yes the changes go to a new
#                                                   branch rescue/<folder>-<time> on origin and a draft pull request.
#
# Why: a session archived by mistake (or one that stopped) leaves its worktree with work nobody pushed.
# Which folders: every work tree (`git worktree list`, including .claude/worktrees) of the repos `deploys repos` looks
# at (repos.json, clean.json, else ~/Documents/Claude). Left out: a folder a live Claude Code process works in, and one
# changed within the last hour. The rest is sorted: its desktop session archived, no session known, idle the longest.
#
# The rescue never touches the folder: no checkout, no commit on its branch, not even its index. The commit is built
# in a temporary index (read-tree HEAD, add -A, write-tree, commit-tree) and pushed as a new branch, never forced.
# It refuses when the changes hold a secret-like file name (.env, *.pem, *.key, id_rsa, credentials ...) or a token
# (ghp_, github_pat_, sk-, AKIA, xox?-, a private key), a file over 5 MB, more than 300 files, or a nested repo. It says when
# the repo is public: pushing there publishes the work. One rescue per state: the same changes twice are skipped.
#
#   deploys repos rescue --auto [--yes] [--json]    the unattended mode: rescues, without asking, the folders left over from
#                                                   an archived Claude session or idle for 24 h (rescue.json "idleHours").
#   deploys repos rescue schedule on|off|status     a LaunchAgent: `rescue --auto --yes` every hour; `on` is the opt-in.
# The automatic mode keeps every refusal above and adds its own: never a folder a running session works in (also
# `claude agents --json`), never a public repo or one whose visibility gh cannot tell (pushing publishes; "public": true
# in rescue.json allows it), at most "perRun" (3) rescues per run and "perDay" (10) per day (0: no limit). Without --yes it only shows.
# rescue.json in the config folder: {"auto":true,"perRun":3,"perDay":10,"idleHours":24,"public":false}.
# Bash 3.2. Sourced by deploys; uses CONFIG_DIR, journal_add, repos_list and repos_git from lib/repos.sh.
#
# Tests: DEPLOYS_DESKTOP_SESSIONS_BASE and DEPLOYS_LOCAL_SESSIONS_DIR point at made-up session files,
# DEPLOYS_STRANDED_NOW fixes the clock, DEPLOYS_STRANDED_NO_PERF=1 skips the load check, gh and claude are stubs on PATH
# (DEPLOYS_STRANDED_NO_AGENTS=1 skips `claude agents`).

# shellcheck source=lib/x-joblock.sh
declare -F job_lock >/dev/null || . "${BASH_SOURCE[0]%/*}/x-joblock.sh"
STRANDED_MAX_FILES="${DEPLOYS_STRANDED_MAX_FILES:-300}"
STRANDED_MAX_KB="${DEPLOYS_STRANDED_MAX_KB:-5120}"
STRANDED_RECENT_MIN="${DEPLOYS_STRANDED_RECENT_MIN:-60}"
# The worktrees under a main checkout are folders of their own, not changes of it.
STRANDED_NOT_WT=':(exclude).claude/worktrees'

stranded_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_STRANDED_NOW:-}" ]; then echo "$DEPLOYS_STRANDED_NOW"; else date +%s; fi; }
stranded_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || true; }
declare -F git_net >/dev/null || . "${BASH_SOURCE[0]%/*}/netbound.sh"   # git with a time limit for fetch, push, clone
stranded_git() { git_net -c core.hooksPath=/dev/null --no-optional-locks "$@"; }

# Every work tree of the repos, one path per line.
stranded_trees() {
  local r
  repos_list | while IFS= read -r r; do
    git -C "$r" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p'
  done | awk '!seen[$0]++'
}

# Folders with a live Claude Code process: the cwd of ~/.claude/sessions/*.json whose pid is alive.
stranded_live_cwds() {
  local d f p c; d="${DEPLOYS_LOCAL_SESSIONS_DIR:-$HOME/.claude/sessions}"
  for f in "$d"/*.json; do
    [ -f "$f" ] || continue
    p="$(jq -r '.pid // empty' "$f" 2>/dev/null)"; c="$(jq -r '.cwd // empty' "$f" 2>/dev/null)"
    case "$p" in ""|*[!0-9]*) continue ;; esac
    if [ -n "$c" ] && kill -0 "$p" 2>/dev/null; then echo "$c"; fi
  done
  # Plus the sessions `claude agents --json` knows (background ones too). Read once per run: STRANDED_AGENTS.
  # A failed query is no answer: with STRANDED_STRICT=1 (automatic runs) it fails, so nothing is pushed or removed.
  if [ -z "${STRANDED_AGENTS+x}" ]; then
    STRANDED_AGENTS="$(stranded_agent_cwds)" || { STRANDED_AGENTS=""; [ "${STRANDED_STRICT:-}" != 1 ] || return 1; }
  fi
  [ -z "$STRANDED_AGENTS" ] || printf '%s\n' "$STRANDED_AGENTS"
}
stranded_agent_cwds() {  # exit 1 when claude is there but its answer is not a list
  [ "${DEPLOYS_STRANDED_NO_AGENTS:-}" != 1 ] && command -v claude >/dev/null 2>&1 || return 0
  local out; out="$(perl -e 'alarm 20; exec @ARGV' claude agents --json </dev/null 2>/dev/null)" || return 1
  jq -e 'type == "array"' >/dev/null 2>&1 <<<"$out" || return 1
  jq -r '.[] | .cwd // empty' <<<"$out"
}

STRANDED_PICK='select(type == "object" and (.cwd | type) == "string")
  | {cwd, archived: (.isArchived == true), title: (.title // "" | tostring), at: (.lastActivityAt // 0)}'
IFS= read -r -d '' STRANDED_READ <<'SH' || true  # read, not $(cat): no process at every start
[ $# -gt 0 ] || exit 0
jq -c "$F" "$@" 2>/dev/null || for f in "$@"; do jq -c "$F" "$f" 2>/dev/null; done
SH
# The desktop sessions by folder, archived ones too: JSON {cwd: {archived, title}} (the newest per folder wins).
stranded_sessions() {
  local base="${DEPLOYS_DESKTOP_SESSIONS_BASE:-$HOME/Library/Application Support/Claude/claude-code-sessions}"
  [ -d "$base" ] || { echo '{}'; return 0; }
  find "$base" -mindepth 3 -maxdepth 3 -type f -name 'local_*.json' -print0 2>/dev/null \
    | F="$STRANDED_PICK" xargs -0 sh -c "$STRANDED_READ" _ \
    | jq -sc 'sort_by(.at) | map({key: .cwd, value: {archived, title}}) | from_entries'
}

# One row (JSON) per work tree with something left, or nothing.
stranded_one() {  # stranded_one <tree> <now> <live cwds, newline separated> <sessions JSON>
  local t="$1" now="$2" st n up last m f i=0 repo br remotes
  [ -d "$t" ] || return 0
  st="$(stranded_git -C "$t" status --porcelain -- . "$STRANDED_NOT_WT" 2>/dev/null)" || return 0
  n=0; [ -z "$st" ] || n="$(printf '%s\n' "$st" | wc -l | tr -d ' ')"
  remotes="$(git -C "$t" remote 2>/dev/null)"
  up=0
  local stashes=0 other=0
  if git -C "$t" rev-parse -q --verify HEAD >/dev/null 2>&1; then
    # Without a remote every commit is only here.
    up="$(git -C "$t" rev-list --count HEAD --not --remotes 2>/dev/null || echo 0)"
    # Stashes and other branches belong to the repository: counted once, at its main checkout.
    if [ "$(git -C "$t" rev-parse --absolute-git-dir 2>/dev/null)" = "$(git -C "$t" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" ]; then
      stashes="$(git -C "$t" stash list 2>/dev/null | wc -l | tr -d ' ')"
      other="$(git -C "$t" rev-list --count --branches --not HEAD --remotes 2>/dev/null || echo 0)"
    fi
  fi
  [ "$n" -gt 0 ] || [ "$up" -gt 0 ] || [ "$stashes" -gt 0 ] || [ "$other" -gt 0 ] || return 0
  # The newest change: the changed files (at most 200 looked at), else the last commit.
  last=0
  while IFS= read -r f; do
    i=$((i+1)); [ "$i" -le 200 ] || break
    m="$(stranded_mtime "$t/$f" || true)"; [ -n "$m" ] && [ "$m" -gt "$last" ] && last="$m"
  done <<<"$(stranded_paths "$t")"
  [ "$last" -gt 0 ] || last="$(git -C "$t" log -1 --format=%ct 2>/dev/null || echo 0)"
  [ $(( (now - last) / 60 )) -ge "$STRANDED_RECENT_MIN" ] || return 0
  # A session in the tree or below it. One in a worktree under .claude/worktrees works there, not in <tree>.
  repos_under "$t" "$t/.claude/worktrees" <<<"$3" && return 0
  repo="$(git -C "$t" rev-parse --path-format=absolute --git-common-dir 2>/dev/null | sed 's#/\.git$##' || true)"
  br="$(git -C "$t" symbolic-ref -q --short HEAD 2>/dev/null || echo "")"
  # Rescued before? stranded-rescued.json (written by `repos rescue --yes`) names the branch and pull request; "newSince"
  # says whether the folder changed after that (unknown for an entry from before the time was recorded).
  local resc='null' rec="$CONFIG_DIR/stranded-rescued.json"
  [ ! -s "$rec" ] || resc="$(jq -c --arg p "$t" '(.[$p] // null) | if . == null then null else {branch, pr: (.pr // null), at: (.at // null)} end' "$rec" 2>/dev/null || echo null)"
  [ -n "$resc" ] || resc='null'
  jq -nc --arg path "$t" --arg repo "$repo" --arg branch "$br" --argjson changed "$n" --argjson unpushed "$up" \
    --argjson stashes "$stashes" --argjson other "$other" --argjson last "$last" --argjson now "$now" --argjson s "$4" --arg remote "$([ -n "$remotes" ] && echo yes)" --argjson resc "$resc" '
    ($s[$path] // null) as $x
    | {path: $path, name: ($path | split("/") | last), repo: $repo, repoName: ($repo | split("/") | last),
       branch: $branch, changed: $changed, unpushed: $unpushed, stashes: $stashes, otherUnpushed: $other, hasRemote: ($remote == "yes"),
       lastChange: $last, idleHours: ((($now - $last) / 3600) | floor),
       session: (if $x == null then "none" elif $x.archived then "archived" else "open" end),
       title: ($x.title // ""),
       rescued: (if $resc == null then null else $resc + {newSince: (if $resc.at == null then null else ($last > $resc.at) end)} end)}
    | . + {class: (if .session == "archived" then "archived" elif .session == "none" then "no-session" else "idle" end)}'
}

stranded_scan() {
  local now live sess t
  now="$(stranded_now)"
  if [ "${DEPLOYS_STRANDED_NO_PERF:-}" != 1 ] && declare -F perf_snapshot >/dev/null; then
    if [ "$(perf_snapshot 2>/dev/null | jq -r '.level // "green"' 2>/dev/null)" = red ]; then
      [ -f "$CONFIG_DIR/stranded-last.json" ] && { jq -c '. + {skipped: "the Mac is overloaded; last result shown"}' "$CONFIG_DIR/stranded-last.json"; return 0; }
      echo '{"ranAt":null,"skipped":"the Mac is overloaded","items":[],"summary":{"folders":0,"archived":0,"noSession":0,"files":0,"unpushed":0}}'; return 0
    fi
  fi
  live="$(stranded_live_cwds)"; sess="$(stranded_sessions)"; [ -n "$sess" ] || sess='{}'
  # Eight folders at a time; the rows go out in the order of the list.
  local d i=0 j
  d="$(mktemp -d "$(tmp_base)/stranded.XXXXXX")" || return 1
  while IFS= read -r t; do
    i=$((i + 1))
    stranded_one "$t" "$now" "$live" "$sess" </dev/null > "$d/$i" &
    [ $((i % 8)) != 0 ] || wait
  done < <(stranded_trees)
  wait
  { j=0; while [ "$j" -lt "$i" ]; do j=$((j + 1)); cat "$d/$j" 2>/dev/null; done; rm -rf "$d"; } \
    | jq -sc --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
      sort_by((if .class == "archived" then 0 elif .class == "no-session" then 1 else 2 end), -.idleHours) as $i
      | {ranAt: $at, items: $i,
         summary: {folders: ($i | length), archived: ([$i[] | select(.class == "archived")] | length),
                   noSession: ([$i[] | select(.class == "no-session")] | length),
                   files: ([$i[].changed] | add // 0), unpushed: ([$i[] | .unpushed + (.otherUnpushed // 0)] | add // 0),
                   stashes: ([$i[].stashes // 0] | add // 0)}}'
}

stranded_print() {
  jq -r '
    (if .skipped then "Note: \(.skipped)." else empty end),
    "Work left behind: \(.summary.folders) folder\(if .summary.folders == 1 then "" else "s" end), \(.summary.files) changed file\(if .summary.files == 1 then "" else "s" end), \(.summary.unpushed) commit\(if .summary.unpushed == 1 then "" else "s" end) on no remote",
    (.items[] | "  \(.class | if . == "archived" then "archived  " elif . == "no-session" then "no session" else "idle      " end)  \(.name) [\(.branch // "-")]  \(.changed) files, \(.unpushed) unpushed\(if (.otherUnpushed // 0) > 0 then ", \(.otherUnpushed) on other branches" else "" end)\(if (.stashes // 0) > 0 then ", \(.stashes) stashes" else "" end)\(if .rescued then ", rescued to \(.rescued.branch)\(if .rescued.pr then " (\(.rescued.pr))" else " (open a pull request by hand)" end)\(if .rescued.newSince then ", new changes since" else "" end)" else "" end)\(if .hasRemote == false then ", only local (no remote)" else "" end), idle \(.idleHours) h  \(.path)"),
    (if .summary.folders > 0 then "Rescue one to a draft pull request: deploys repos rescue <folder> (shows first; --yes does it)" else empty end)'
}

stranded_main() {
  local cached=0 age=0 usage="Usage: deploys repos stranded [--json] [--cached] [--max-age <minutes>]"
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --cached) cached=1 ;;
      --max-age) [[ "${2:-}" =~ ^[0-9]{1,5}$ ]] || die "$usage"; age=$((10#$2)); shift ;;
      *) die "$usage" ;;
    esac
    shift
  done
  local res
  # A scan young enough (the app's hourly look after the hourly rescue made one): no second round of git over every folder.
  if [ "$age" -gt 0 ] && [ -f "$CONFIG_DIR/stranded-last.json" ] \
     && jq -e --argjson s "$((age * 60))" '.ranAt != null and (now - (.ranAt | fromdateiso8601)) < $s' "$CONFIG_DIR/stranded-last.json" >/dev/null 2>&1; then cached=1; fi
  if [ "$cached" = 1 ]; then
    if [ -f "$CONFIG_DIR/stranded-last.json" ]; then res="$(cat "$CONFIG_DIR/stranded-last.json")"
    else res='{"ranAt":null,"items":[],"summary":{"folders":0,"archived":0,"noSession":0,"files":0,"unpushed":0}}'; fi
  else
    res="$(stranded_scan)" || return 1
    if [ -z "$(jq -r '.skipped // empty' <<<"$res")" ]; then
      mkdir -p "$CONFIG_DIR"
      printf '%s\n' "$res" | atomic_write "$CONFIG_DIR/stranded-last.json"
    fi
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$res"; else stranded_print <<<"$res"; fi
}

# What counts as a key or token inside a file: GitHub, GitLab, npm, OpenAI/Anthropic (sk-), Stripe (sk_/rk_),
# Google (AIza), Slack, AWS, Vercel Blob, a JWT, a private key, a database address with its password (not on this
# Mac, not a $VARIABLE), and a NAME_SECRET/TOKEN/PASSWORD/API_KEY=<long value> line. Long hex alone is not listed:
# commit hashes and checksums would refuse almost every rescue.
STRANDED_SECRET_RE='ghp_[A-Za-z0-9]{20,}|gh[ousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|npm_[A-Za-z0-9]{30,}'
STRANDED_SECRET_RE="$STRANDED_SECRET_RE"'|sk-[A-Za-z0-9_-]{20,}|(sk|rk)_(live|test)_[A-Za-z0-9]{16,}|whsec_[A-Za-z0-9]{24,}|AIza[0-9A-Za-z_-]{30,}|AKIA[0-9A-Z]{16}'
STRANDED_SECRET_RE="$STRANDED_SECRET_RE"'|xox[abprs]-[A-Za-z0-9-]{10,}|vercel_blob_rw_[A-Za-z0-9_]{20,}|eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY'
STRANDED_SECRET_RE="$STRANDED_SECRET_RE"'|(postgres(ql)?|mysql|mongodb(\+srv)?|redis|amqp)s?://[^:/@[:space:]"]*:[^@/$<{*[:space:]"]{6,}@[^[:space:]"'"'"'/?#]+'
STRANDED_SECRET_RE="$STRANDED_SECRET_RE"'|[A-Z0-9_]*(SECRET|TOKEN|PASSWORD|API_KEY|PRIVATE_KEY)[A-Z0-9_]*=["'"'"']?[A-Za-z0-9+/_-]{24,}'
# Any spelling (apiKey: "...", client_secret = '...'): then the value must be quoted, so code that only names one passes.
STRANDED_SECRET_RE="$STRANDED_SECRET_RE"'|([Ss][Ee][Cc][Rr][Ee][Tt]|[Tt][Oo][Kk][Ee][Nn]|[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]|[Aa][Pp][Ii]_?[Kk][Ee][Yy]|[Pp][Rr][Ii][Vv][Aa][Tt][Ee]_?[Kk][Ee][Yy])[A-Za-z0-9_]*["'"'"']?[[:space:]]*[:=][[:space:]]*["'"'"'][A-Za-z0-9+/_-]{24,}["'"'"']'

# A key or token in the text on stdin. A database address on this Mac (localhost, 127.0.0.1) is none.
# grep -c reads to the end: with grep -q the first grep met a closed pipe once its matches passed 4 KB (exit 141 under
# pipefail), and a file full of keys counted as none.
stranded_has_secret() {
  local n; n="$(grep -oIE -e "$STRANDED_SECRET_RE" 2>/dev/null | grep -cvE '://[^@]*@(localhost|127\.0\.0\.1)(:[0-9]*)?$')" || true
  [ "${n:-0}" -gt 0 ]
}
stranded_secret_name() {  # stranded_secret_name <path>
  local n="${1##*/}"
  # A template or source code of such a name holds no secret by its name; what is inside is still scanned.
  case "$n" in
    .env.example|.env.*.example|.env.sample|.env.*.sample|.env.template|.env.*.template|.env.dist|.env.*.dist) return 1 ;;
    credentials.example|credentials.sample|credentials.template|credentials.dist|credentials.*.example|credentials.*.sample|credentials.*.template|credentials.*.dist) return 1 ;;
    credentials.ts|credentials.tsx|credentials.js|credentials.jsx|credentials.mjs|credentials.cjs|credentials.swift|credentials.py|credentials.rb|credentials.go|credentials.rs|credentials.java|credentials.kt|credentials.php|credentials.cs) return 1 ;;
  esac
  case "$n" in
    .env|.env.*|*.pem|*.key|*.p12|*.pfx|id_rsa|id_rsa*|id_ed25519*|id_ecdsa*|credentials|credentials.*|.npmrc|.pypirc|.netrc|*.keychain*|*.env|service-account*.json|serviceaccount*.json|*.jks|*.keystore) return 0 ;;
  esac
  return 1
}
# Commits that are on no remote go to GitHub with the rescue: what they add is checked too, also a file that a
# later commit removed again (it stays in the history).
stranded_check_commits() {  # stranded_check_commits <tree>
  local t="$1" f
  git -C "$t" -c core.quotepath=off log --format= --name-only --diff-filter=AMR --cc HEAD --not --remotes 2>/dev/null \
    | sort -u | while IFS= read -r f; do
      [ -n "$f" ] || continue
      if stranded_secret_name "$f"; then echo "secret-like file in an unpushed commit: $f"; fi
      if git -C "$t" --literal-pathspecs log -p --cc --no-ext-diff --no-textconv --format= HEAD --not --remotes -- "$f" 2>/dev/null \
           | grep -E '^ *\+' | stranded_has_secret; then echo "looks like a key or token in an unpushed commit: $f"; fi
    done
}

# The files of the rescue that must not go out, one reason per line: "secret: .env", "big: x.zip (9 MB)" ...
stranded_check() {  # stranded_check <tree> <changed paths, one per line>
  local t="$1" f k n=0
  # Count first: over the limit the rescue is refused anyway, so no file is read (a node_modules not ignored is tens of thousands).
  n="$(printf '%s\n' "$2" | grep -c .)" || n=0
  if [ "$n" -gt "$STRANDED_MAX_FILES" ]; then
    echo "too many files: $n (at most $STRANDED_MAX_FILES; build output or node_modules not ignored?)"
    return 0
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ "$f" = "(a file name with a line break)" ]; then echo "file name with a line break: cannot be checked"; continue; fi
    # A deleted file publishes nothing: only one that is still there counts (also one only taken out of the index).
    if stranded_secret_name "$f" && { [ -e "$t/$f" ] || [ -L "$t/$f" ]; }; then echo "secret-like file: $f"; fi
    if [ -d "$t/$f" ] && [ -e "$t/$f/.git" ]; then echo "nested repository: $f"; continue; fi
    [ -f "$t/$f" ] || continue
    k="$(du -k "$t/$f" 2>/dev/null | cut -f1)"
    [ -z "$k" ] || [ "$k" -le "$STRANDED_MAX_KB" ] || echo "file over $((STRANDED_MAX_KB / 1024)) MB: $f"
    if stranded_has_secret < "$t/$f"; then
      echo "looks like a key or token inside: $f"
    fi
  done <<<"$2"
  [ "$n" -le "$STRANDED_MAX_FILES" ] || echo "too many files: $n (at most $STRANDED_MAX_FILES; build output or node_modules not ignored?)"
}

# The changed paths of a work tree, one per line, unquoted: read NUL-separated (-z), so a name with a quote, a
# backslash, a tab or a non-ASCII byte is the real name and its size and token checks run. For a rename the record
# after it (the old name) is skipped. A name with a newline in it is refused by stranded_check (it cannot be listed).
stranded_paths() {  # stranded_paths <tree>
  local rec skip=0
  stranded_git -C "$1" status --porcelain -z -uall -- . "$STRANDED_NOT_WT" 2>/dev/null | while IFS= read -r -d '' rec; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    case "${rec:0:2}" in R?|?R|C?|?C) skip=1 ;; esac   # a rename or copy, staged or not: its old name follows
    rec="${rec:3}"
    case "$rec" in *$'\n'*) echo "(a file name with a line break)"; continue ;; esac
    printf '%s\n' "$rec"
  done
}

stranded_rescue() {
  local yes=0 t="" a
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --json) json=1 ;; -*) die "Unknown option $a" ;; *) t="$a" ;; esac; done
  [ -n "$t" ] || die "Usage: deploys repos rescue <folder> [--yes] [--json]"
  [ "$yes" != 1 ] || require_write "repos rescue --yes"   # pushes and opens pull requests
  t="${t%/}"; [ -d "$t" ] || die "No folder $t"
  t="$(cd "$t" && pwd -P)"
  local top; top="$(git -C "$t" rev-parse --show-toplevel 2>/dev/null)" || die "$t is not a git work tree"
  [ "$(cd "$top" && pwd -P)" = "$t" ] || die "$t is not the top of its work tree ($top)"
  git -C "$t" remote get-url origin >/dev/null 2>&1 || die "$t has no remote named origin"
  local live; live="$(stranded_live_cwds)" || die "Could not ask claude agents --json which sessions are running; $t is left alone."
  if repos_under "$t" "$t/.claude/worktrees" <<<"$live"; then
    die "A Claude Code session is working in $t; rescue it after that session ends."
  fi
  local files head base tree commit name branch vis problems now
  now="$(stranded_now)"
  files="$(stranded_paths "$t")"
  head="$(git -C "$t" rev-parse -q --verify HEAD 2>/dev/null || echo "")"
  problems="$(stranded_check "$t" "$files")"
  local cp; cp="$(stranded_check_commits "$t")"
  [ -z "$cp" ] || problems="$problems${problems:+$'\n'}$cp"
  base="$(git -C "$t" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)"; [ -n "$base" ] || base=main
  name="$(basename "$t" | tr -c 'A-Za-z0-9._-' '-' | sed 's/-*$//' | cut -c1-40)"
  branch="rescue/$name-$(date -u -r "$now" +%Y%m%d-%H%M 2>/dev/null || date -u -d "@$now" +%Y%m%d-%H%M)"
  vis="$(cd "$t" && gh repo view --json visibility -q .visibility 2>/dev/null || echo UNKNOWN)"
  local nfiles=0; [ -z "$files" ] || nfiles="$(printf '%s\n' "$files" | wc -l | tr -d ' ')"
  local up=0; [ -z "$head" ] || up="$(git -C "$t" rev-list --count HEAD --not --remotes 2>/dev/null || echo 0)"
  summary() {  # summary <state> <note>
    jq -nc --arg path "$t" --arg branch "$branch" --arg base "$base" --arg vis "$vis" --argjson files "$nfiles" --argjson unpushed "$up" \
      --arg problems "$problems" --arg state "$1" --arg note "$2" --arg pr "${3:-}" \
      '{path: $path, branch: $branch, base: $base, visibility: $vis, files: $files, unpushed: $unpushed,
        problems: ($problems | split("\n") | map(select(. != ""))), state: $state, note: $note, pr: (if $pr == "" then null else $pr end)}'
  }
  say() { if [ "${json:-0}" = 1 ]; then summary "$@"; else printf '%s\n' "$2"; [ -z "$problems" ] || printf '  %s\n' "$problems"; fi; }
  if [ "$nfiles" = 0 ] && [ "$up" = 0 ]; then say nothing "Nothing to rescue in $t."; return 0; fi
  # With --json the refusal is an answer (exit 0, state "refused", the problems listed) so the app can show the files.
  if [ -n "$problems" ]; then
    say refused "Not rescued: the changes in $t hold something that must not be pushed. Fix or ignore these first:"
    [ "${json:-0}" = 1 ] && return 0; return 1
  fi
  # The commit, built beside the folder's own index.
  local idx; idx="$(mktemp "$(tmp_base)/stranded-idx.XXXXXX")"
  if [ -n "$head" ]; then GIT_INDEX_FILE="$idx" git -C "$t" read-tree HEAD; else rm -f "$idx"; fi
  # Only when there is something to leave out: with an ignored folder named in it, git add refuses.
  local not_wt=()
  [ -z "$(git -C "$t" ls-files --others --exclude-standard -- .claude/worktrees 2>/dev/null)" ] || not_wt=("$STRANDED_NOT_WT")
  GIT_INDEX_FILE="$idx" git -C "$t" add -A . ${not_wt[@]+"${not_wt[@]}"} 2>/dev/null || { rm -f "$idx"; say error "Could not stage the changes in $t."; return 1; }
  tree="$(GIT_INDEX_FILE="$idx" git -C "$t" write-tree)"; rm -f "$idx"
  local rec="$CONFIG_DIR/stranded-rescued.json" prev
  prev="$( [ -f "$rec" ] && jq -r --arg p "$t" --arg k "$tree:$head" '.[$p] | select(.key == $k) | .branch' "$rec" 2>/dev/null || true)"
  if [ -n "$prev" ]; then say done-before "Already rescued as $prev; nothing new since."; return 0; fi
  local what; what="$nfiles changed file$([ "$nfiles" = 1 ] || echo s)"; [ "$up" = 0 ] || what="$what and $up commit$([ "$up" = 1 ] || echo s) on no remote"
  local warn=""; [ "$vis" != PUBLIC ] || warn=" The repo is PUBLIC: pushing publishes this work."
  [ "$vis" != UNKNOWN ] || warn=" The visibility of the repo could not be read (gh): it may be public."
  # Automatic runs (STRANDED_PRIVATE_ONLY=1) check the visibility again right before the push.
  if [ "$yes" = 1 ] && [ "${STRANDED_PRIVATE_ONLY:-}" = 1 ] && [ "$vis" != PRIVATE ] && [ "$vis" != INTERNAL ]; then
    say public "Not pushed: the repo is $(printf '%s' "$vis" | tr '[:upper:]' '[:lower:]')."; return 0
  fi
  if [ "$yes" != 1 ]; then
    say plan "Would push $what from $t to a new branch $branch on origin and open a draft pull request into $base. The folder itself is not changed.$warn Add --yes."
    return 0
  fi
  if [ -n "$head" ] && [ "$tree" = "$(git -C "$t" rev-parse "HEAD^{tree}")" ]; then commit="$head"
  else
    local msg; msg="Rescue: uncommitted changes from $(basename "$t")"
    if [ -n "$head" ]; then commit="$(git -C "$t" commit-tree "$tree" -p "$head" -m "$msg")"
    else commit="$(git -C "$t" commit-tree "$tree" -m "$msg")"; fi
  fi
  [ -n "$commit" ] || { say error "Could not build the rescue commit."; return 1; }
  local there; there="$(stranded_git -C "$t" ls-remote --heads origin "$branch" 2>/dev/null)" || { say error "origin did not answer; nothing was pushed."; return 1; }
  if [ -n "$there" ]; then say error "Branch $branch already exists on origin; try again in a minute."; return 1; fi
  local perr
  if ! perr="$(stranded_git -C "$t" push -q origin "$commit:refs/heads/$branch" 2>&1)"; then
    perr="$(printf '%s\n' "$perr" | sed 's#://[^/@[:space:]]*@#://***@#g' | { if declare -F af_mask >/dev/null; then af_mask; else cat; fi; } | grep -v '^[[:space:]]*$' | tail -n 3 | cut -c1-200 | tr '\n' ' ')"
    say error "The push of $branch failed: ${perr:-no message from git}"; return 1
  fi
  local pr
  pr="$(cd "$t" && gh pr create --draft --head "$branch" --base "$base" --title "Rescue: $(basename "$t")" \
        --body "Changes left in a local folder ($(basename "$t"), branch $(git -C "$t" symbolic-ref -q --short HEAD 2>/dev/null || echo detached)), pushed by \`deploys repos rescue\`. The folder was not changed. Check before merging." 2>/dev/null | tail -n 1 || true)"
  mkdir -p "$CONFIG_DIR"
  # A record that cannot be read is kept as .bad and started again: else no entry is ever written and the same state is rescued at every run.
  if [ -s "$rec" ] && ! jq -e 'type == "object"' "$rec" >/dev/null 2>&1; then cp -f "$rec" "$rec.bad" 2>/dev/null || true; echo "Warning: $rec cannot be read; kept as $rec.bad and started again." >&2; echo '{}' > "$rec"; fi
  jq -n --argjson cur "$( [ -s "$rec" ] && cat "$rec" || echo '{}')" --arg p "$t" --arg k "$tree:$head" --arg b "$branch" --arg pr "$pr" --argjson at "$now" \
    '$cur + {($p): {key: $k, branch: $b, pr: $pr, at: $at}}' > "$rec.tmp" 2>/dev/null && mv -f "$rec.tmp" "$rec"
  journal_add cli repos live "rescued $(basename "$t") to $branch${pr:+ ($pr)}" 2>/dev/null || true
  local tail="; draft pull request: $pr"; [ -n "$pr" ] || tail=" (no pull request: gh failed; open one for $branch by hand)"
  # With --yes there was no plan to carry the warning.
  say rescued "Pushed $what to $branch$tail${warn:+$'\n'${warn# }}" "$pr"
}

# ---- The automatic rescue ----------------------------------------------------------------------------------------
RESCUE_LABEL="com.deploycenter.rescue"
stranded_cfg() {  # stranded_cfg <jq path>: a value of rescue.json, empty without one
  [ -f "$CONFIG_DIR/rescue.json" ] || return 0
  jq -r "$1 // empty" "$CONFIG_DIR/rescue.json" 2>/dev/null || true
}
stranded_num() { case "$1" in ''|*[!0-9]*) echo "$2" ;; *) echo "$1" ;; esac; }

# One rescue, its JSON on stdout. In a subshell: stranded_rescue ends with die on a folder that went away or a
# session that started in the meantime, and that must cost this folder only, not the run.
stranded_try() {  # stranded_try <folder> [--yes]
  local e out; e="$(mktemp)"
  out="$( ( stranded_rescue "$@" --json ) 2>"$e" | tail -n 1)"
  if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$out"; then
    out="$(jq -nc --arg n "$(grep -v '^\s*$' "$e" | tail -n 1 | sed 's/^[^ ]*Error:[^ ]* //' | cut -c1-200)" '{state: "error", note: $n}')"
  fi
  rm -f "$e"; printf '%s\n' "$out"
}

stranded_auto() {
  local yes=0 a
  for a in "$@"; do case "$a" in --auto) ;; --yes) yes=1 ;; --json) json=1 ;; *) die "Usage: deploys repos rescue --auto [--yes] [--json]" ;; esac; done
  if [ "$yes" = 1 ] && [ "$(stranded_cfg .auto)" != true ]; then
    if [ "${json:-0}" = 1 ]; then echo '{"ranAt":null,"off":true,"items":[]}'
    else echo "The automatic rescue is off. Turn it on: deploys repos rescue schedule on (deploys repos rescue --auto shows what it would do)."; fi
    return 0
  fi
  [ "$yes" != 1 ] || require_write "repos rescue --auto --yes"   # pushes and opens pull requests, like rescue --yes
  local per_run per_day idle pub
  per_run="$(stranded_num "$(stranded_cfg .perRun)" 3)"; per_day="$(stranded_num "$(stranded_cfg .perDay)" 10)"
  idle="$(stranded_num "$(stranded_cfg .idleHours)" 24)"; pub="$(stranded_cfg .public)"
  mkdir -p "$CONFIG_DIR/locks"
  local lock="$CONFIG_DIR/locks/rescue.lock"
  if ! job_lock "$lock"; then echo "Another rescue run is going on." >&2; [ "${json:-0}" != 1 ] || echo '{"ranAt":null,"busy":true,"items":[]}'; return 0; fi
  trap_fn job_unlock "$lock"
  # The day's count: rescue-state.json {"day":"YYYY-MM-DD","count":n,"refused":{"<folder>":"<problems>"}}.
  local st="$CONFIG_DIR/rescue-state.json" day count refused
  day="$(date -u -r "$(stranded_now)" +%Y-%m-%d 2>/dev/null || date -u +%Y-%m-%d)"
  count="$( [ -f "$st" ] && jq -r --arg d "$day" 'if .day == $d then .count // 0 else 0 end' "$st" 2>/dev/null || echo 0)"
  refused="$( [ -f "$st" ] && jq -c '.refused // {}' "$st" 2>/dev/null || echo '{}')"; [ -n "$refused" ] || refused='{}'
  if ! STRANDED_AGENTS="$(stranded_agent_cwds)"; then
    job_unlock "$lock"; trap_pop
    if [ "${json:-0}" = 1 ]; then echo '{"ranAt":null,"skipped":"claude agents --json gave no answer","items":[]}'
    else echo "Not now: claude agents --json gave no answer, so it is unclear which folders are in use."; fi
    return 0
  fi
  export STRANDED_AGENTS
  local scan; scan="$(stranded_scan)"
  if [ -n "$(jq -r '.skipped // empty' <<<"$scan")" ]; then
    job_unlock "$lock"; trap_pop
    if [ "${json:-0}" = 1 ]; then jq -c '{ranAt: null, skipped, items: []}' <<<"$scan"; else echo "Not now: $(jq -r .skipped <<<"$scan")."; fi
    return 0
  fi
  printf '%s\n' "$scan" | atomic_write "$CONFIG_DIR/stranded-last.json"   # for --max-age and --cached
  local rows; rows="$(mktemp)"
  local item p plan state vis r done_now=0 note
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    p="$(jq -r .path <<<"$item")"; note=""
    if { [ "$per_run" -gt 0 ] && [ "$done_now" -ge "$per_run" ]; } || { [ "$per_day" -gt 0 ] && [ "$count" -ge "$per_day" ]; }; then state=capped; note="the limit of this run or day is reached; next run"   # 0: no limit
    else
      plan="$(stranded_try "$p")"; state="$(jq -r '.state // "error"' <<<"$plan")"; vis="$(jq -r '.visibility // "UNKNOWN"' <<<"$plan")"
      note="$(jq -r '.note // ""' <<<"$plan")"; r="$plan"
      if [ "$state" = plan ] && [ "$vis" != PRIVATE ] && [ "$vis" != INTERNAL ] && [ "$pub" != true ]; then
        state=public; note="the repo is $(printf '%s' "$vis" | tr '[:upper:]' '[:lower:]'): not pushed without asking. Rescue it by hand: deploys repos rescue $(printf '%q' "$p") --yes"
      elif [ "$state" = plan ] && [ "$yes" = 1 ]; then
        # The push asks again: a session started since the scan, a repo made public since the plan.
        r="$(unset STRANDED_AGENTS; STRANDED_STRICT=1 STRANDED_PRIVATE_ONLY="$([ "$pub" = true ] || echo 1)" stranded_try "$p" --yes)"; state="$(jq -r '.state // "error"' <<<"$r")"; note="$(jq -r '.note // ""' <<<"$r")"
        [ "$state" != rescued ] || { done_now=$((done_now+1)); count=$((count+1)); }
      elif [ "$state" = plan ]; then state=would-rescue
      fi
      if [ "$state" = refused ] && [ "$yes" = 1 ]; then
        local pr_s; pr_s="$(jq -r '.problems | join("; ")' <<<"$r")"
        if [ "$(jq -r --arg p "$p" '.[$p] // ""' <<<"$refused")" != "$pr_s" ]; then
          journal_add cli repos live "rescue of $(basename "$p") refused: $pr_s" 2>/dev/null || true
          refused="$(jq -c --arg p "$p" --arg v "$pr_s" '. + {($p): $v}' <<<"$refused")"
        fi
      fi
    fi
    [ -n "${r:-}" ] || r='{}'
    jq -c --arg state "$state" --arg note "$note" --argjson r "$r" \
      '{path, name, repoName, branch, class, session, idleHours, changed, unpushed, state: $state, note: $note,
        problems: ($r.problems // []), pr: ($r.pr // null), rescueBranch: ($r.branch // null), visibility: ($r.visibility // null)}' <<<"$item" >> "$rows"
    r=""
  done < <(jq -c --argjson h "$idle" '.items[] | select(.hasRemote) | select(.class == "archived" or .idleHours >= $h)' <<<"$scan")
  local res
  res="$(jq -sc --argjson applied "$yes" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson perRun "$per_run" --argjson perDay "$per_day" --argjson today "$count" '
    def n($s): [.[] | select(.state == $s)] | length;
    {ranAt: $at, applied: ($applied == 1), items: .,
     summary: {candidates: length, rescued: n("rescued"), wouldRescue: n("would-rescue"), public: n("public"),
               refused: n("refused"), capped: n("capped"), errors: n("error"), today: $today, perRun: $perRun, perDay: $perDay}}' < "$rows")"
  rm -f "$rows"
  if [ "$yes" = 1 ]; then
    jq -n --arg d "$day" --argjson c "$count" --argjson r "$refused" '{day: $d, count: $c, refused: $r}' > "$st.tmp" 2>/dev/null && mv -f "$st.tmp" "$st"
    journal_add cli repos live "Automatic rescue: $(jq -r '.summary | "\(.rescued) rescued, \(.refused) refused, \(.public) public (left), \(.capped) for later"' <<<"$res")" 2>/dev/null || true
  fi
  printf '%s\n' "$res" > "$CONFIG_DIR/rescue-last.json.tmp" && mv -f "$CONFIG_DIR/rescue-last.json.tmp" "$CONFIG_DIR/rescue-last.json"
  job_unlock "$lock"; trap_pop
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$res"; return 0; fi
  jq -r '
    (.items[] | "  \(.state | . + (" " * ([12 - length, 0] | max)))  \(.name) [\(.branch // "-")]  \(.changed) files, \(.unpushed) unpushed, \(.class), idle \(.idleHours) h\(if .pr then "  " + .pr elif .note != "" then "  (" + .note + ")" else "" end)"),
    (.summary | "Automatic rescue: \(.candidates) folders left over, \(.rescued) rescued, \(.wouldRescue) would be, \(.public) in public repos (left), \(.refused) refused, \(.capped) for a later run."),
    (if .applied then empty else "Nothing was pushed. To do it: deploys repos rescue --auto --yes" end)' <<<"$res"
}

stranded_schedule() {
  case "${1:-status}" in
    on)
      mkdir -p "$CONFIG_DIR"
      jq -n --argjson cur "$( [ -f "$CONFIG_DIR/rescue.json" ] && cat "$CONFIG_DIR/rescue.json" || echo '{}')" '$cur + {auto: true}' \
        > "$CONFIG_DIR/rescue.json.tmp" && mv -f "$CONFIG_DIR/rescue.json.tmp" "$CONFIG_DIR/rescue.json" \
        || { rm -f "$CONFIG_DIR/rescue.json.tmp"; die "$CONFIG_DIR/rescue.json is damaged: fix or remove it, then run this again (no job was set up)"; }
      job_on "$RESCUE_LABEL" 3600 deploys-rescue repos rescue --auto --yes
      echo "Left-behind work is rescued to draft pull requests every hour (archived sessions, or idle for a day; public repos only by hand). Log: ~/Library/Logs/deploys-rescue.log" ;;
    off)
      job_off "$RESCUE_LABEL"
      if [ -f "$CONFIG_DIR/rescue.json" ]; then jq '. + {auto: false}' "$CONFIG_DIR/rescue.json" > "$CONFIG_DIR/rescue.json.tmp" && mv -f "$CONFIG_DIR/rescue.json.tmp" "$CONFIG_DIR/rescue.json"; fi
      echo "The automatic rescue is off." ;;
    status)
      if [ "${json:-0}" = 1 ]; then
        jq -nc --argjson on "$([ -f "$(job_plist "$RESCUE_LABEL")" ] && [ "$(stranded_cfg .auto)" = true ] && echo true || echo false)" \
          --slurpfile l <(cat "$CONFIG_DIR/rescue-last.json" 2>/dev/null || true) '{on:$on, last:($l[0] | if . then {ranAt, summary} else null end)}'; return
      fi
      if [ -f "$(job_plist "$RESCUE_LABEL")" ] && [ "$(stranded_cfg .auto)" = true ]; then echo "on (every hour)"; else echo "off"; fi
      [ ! -f "$CONFIG_DIR/rescue-last.json" ] || jq -r '"last run \(.ranAt): \(.summary.rescued) rescued, \(.summary.public) public, \(.summary.refused) refused"' "$CONFIG_DIR/rescue-last.json" 2>/dev/null || true ;;
    *) die "Usage: deploys repos rescue schedule on|off|status" ;;
  esac
}
