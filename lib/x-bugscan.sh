# shellcheck shell=bash
# lib/x-bugscan.sh — `deploys bugscan`: OpenAI Codex reads what landed on the default branch of each repo and lists bugs.
#
#   deploys bugscan [--only <repo>] [--full] [--dry-run] [--json] [--no-notify]   scan the repos (new commits only)
#   deploys bugscan last [--json]                                                 the newest saved result
#   deploys bugscan schedule on [HH:MM] | off | status [--json]                   every day (launchd, 06:00 by default)
#
# Which repos: the same list as `deploys repos` (repos.json, see lib/repos.sh). Per repo: `git fetch origin`, then the
# commits on origin/<default> since the last scan (bugscan-state.json). Nothing new: skipped, no Codex call. The first
# scan of a repo (or --full) reads the whole tree; later ones only the commits since the last scan.
# Codex runs on a detached worktree of origin/<default> in a temporary folder (hooks off), never in your checkout, with
# its sandbox read-only (`codex exec -s read-only --ephemeral`): it cannot change a file, run a fix or push. Its answer
# is JSON (--output-schema); the findings go to bugscan/<date>.json in the config folder, one notification says how
# many. Nothing is fixed, merged or deployed: a finding is text for you (or a session) to look at. No limits, no gate:
# a scan never holds back a merge or a deploy. While the load guard steps back (lib/loadguard.sh) a scheduled run
# waits for the next one.
# Needs the Codex CLI (`npm i -g @openai/codex` or `brew install --cask codex`), signed in once by running `codex`
# (or CODEX_API_KEY in the environment); the key stays with Codex, Deploy Center never reads it.
# DEPLOYS_CODEX: another codex binary (tests use a fake); DEPLOYS_CODEX_MODEL: a model for `codex exec -m`;
# DEPLOYS_BUGSCAN_TIMEOUT: seconds one Codex run may take (1800).
# Exit: 0 done (findings or not), 1 an error, 2 usage, 3 Codex is missing.
# Sourced by deploys; uses CONFIG_DIR, die, die_usage, require_write, atomic_write, af_notify, job_on, job_off,
# job_plist, repos_list, repos_git, repos_default, lg_check and with_timeout.
# x-command: bugscan | OpenAI Codex reads the new commits of each repo and lists bugs (read-only; nothing is fixed) | deploys bugscan [--only <repo>] [--full] [--dry-run] [--json] | last | schedule on [HH:MM]|off|status

BUGSCAN_LABEL="app.deploycenter.bugscan"

bugscan_dir() { echo "$CONFIG_DIR/bugscan"; }
bugscan_state_file() { echo "$CONFIG_DIR/bugscan-state.json"; }
bugscan_state() { { [ -s "$(bugscan_state_file)" ] && jq -c 'if type == "object" then . else {} end' "$(bugscan_state_file)" 2>/dev/null; } || echo '{}'; }
bugscan_codex() { command -v "${DEPLOYS_CODEX:-codex}" 2>/dev/null; }
BUGSCAN_INSTALL="Install the Codex CLI and sign in once: npm i -g @openai/codex (or brew install --cask codex), then run codex and choose Sign in."

# The answer Codex must give: a list of findings, nothing else.
bugscan_schema() {
  cat <<'JSON'
{"type":"object","additionalProperties":false,"required":["findings"],
 "properties":{"findings":{"type":"array","items":{"type":"object","additionalProperties":false,
   "required":["severity","file","line","title","detail"],
   "properties":{"severity":{"type":"string","enum":["high","medium","low"]},
     "file":{"type":"string"},"line":{"type":"integer"},
     "title":{"type":"string"},"detail":{"type":"string"}}}}}}
JSON
}

# bugscan_prompt <from sha or empty> <to sha>
bugscan_prompt() {
  local scope
  if [ -n "$1" ]; then scope="Look only at what changed between commit $1 and commit $2 (git diff $1 $2, git log $1..$2) and at the code it touches."
  else scope="Look at the whole repository at commit $2."; fi
  cat <<EOF
You are a careful code reviewer looking for real bugs. $scope
Report only defects that make the program behave wrongly: crashes, wrong results, data loss, security holes,
race conditions, broken error handling, a build that would fail. No style, naming, formatting or "could be nicer".
Do not change any file. For each bug give severity (high, medium, low), the file path relative to the repo root,
the line, a one-line title and a short detail: what goes wrong, with which input, and the fix in one sentence.
No bug found: an empty list. Answer with JSON that matches the schema, nothing else.
EOF
}

# bugscan_codex_run <worktree> <prompt> <out file> <schema file>: Codex, read-only, its last message into <out file>.
bugscan_codex_run() {
  local codex args
  codex="$(bugscan_codex)" || return 3
  args=(exec --sandbox read-only --ephemeral --skip-git-repo-check --cd "$1" --output-schema "$4" --output-last-message "$3")
  [ -z "${DEPLOYS_CODEX_MODEL:-}" ] || args+=(--model "$DEPLOYS_CODEX_MODEL")
  printf '%s\n' "$2" | with_timeout "${DEPLOYS_BUGSCAN_TIMEOUT:-1800}" "$codex" "${args[@]}" - >/dev/null 2>"$3.err"
}

# bugscan_one <repo path> <full 0|1> <dry 0|1> <state JSON>: one JSON line {repo, status, from, to, findings, error}.
bugscan_one() {
  local repo="$1" full="$2" dry="$3" st="$4" name def to from wt out sc rc err
  name="${repo##*/}"
  if ! err="$(repos_git -C "$repo" fetch -q origin 2>&1)"; then
    jq -nc --arg r "$name" --arg p "$repo" --arg e "${err:0:200}" '{repo:$r, path:$p, status:"error", error:("git fetch: " + $e)}'; return 0
  fi
  def="$(repos_default "$repo")"
  to="$(repos_git -C "$repo" rev-parse -q --verify "origin/$def^{commit}" 2>/dev/null)" \
    || { jq -nc --arg r "$name" --arg p "$repo" --arg d "$def" '{repo:$r, path:$p, status:"error", error:("no origin/" + $d)}'; return 0; }
  from="$(jq -r --arg r "$repo" '.[$r].sha // empty' <<<"$st")"
  [ "$full" = 0 ] || from=""
  # A last scan that is no longer in the history (a force-push): the whole tree again.
  [ -z "$from" ] || repos_git -C "$repo" merge-base --is-ancestor "$from" "$to" 2>/dev/null || from=""
  if [ -n "$from" ] && [ "$from" = "$to" ]; then
    jq -nc --arg r "$name" --arg p "$repo" --arg t "$to" '{repo:$r, path:$p, status:"unchanged", to:$t, findings:[]}'; return 0
  fi
  if [ "$dry" = 1 ]; then
    jq -nc --arg r "$name" --arg p "$repo" --arg f "$from" --arg t "$to" \
      '{repo:$r, path:$p, status:"would scan", from:(if $f == "" then null else $f end), to:$t, findings:[]}'; return 0
  fi
  wt="$(mktemp -d "${TMPDIR:-/tmp}/deploys-bugscan.XXXXXX")" || return 1
  if ! err="$(repos_git -C "$repo" worktree add -q --detach "$wt/tree" "$to" 2>&1)"; then
    rm -rf "$wt"; jq -nc --arg r "$name" --arg p "$repo" --arg e "${err:0:200}" '{repo:$r, path:$p, status:"error", error:("git worktree: " + $e)}'; return 0
  fi
  out="$wt/answer.json"; sc="$wt/schema.json"; bugscan_schema > "$sc"
  rc=0; bugscan_codex_run "$wt/tree" "$(bugscan_prompt "$from" "$to")" "$out" "$sc" || rc=$?
  err="$(tail -c 300 "$out.err" 2>/dev/null | tr '\n' ' ')"
  repos_git -C "$repo" worktree remove --force "$wt/tree" >/dev/null 2>&1 || true
  repos_git -C "$repo" worktree prune >/dev/null 2>&1 || true
  if [ "$rc" = 0 ] && jq -e '.findings | type == "array"' "$out" >/dev/null 2>&1; then
    jq -c --arg r "$name" --arg p "$repo" --arg f "$from" --arg t "$to" \
      '{repo:$r, path:$p, status:"scanned", from:(if $f == "" then null else $f end), to:$t,
        findings:[.findings[] | {severity, file, line, title, detail}]}' "$out"
  else
    jq -nc --arg r "$name" --arg p "$repo" --arg e "codex exited $rc: ${err:0:280}" '{repo:$r, path:$p, status:"error", error:$e}'
  fi
  rm -rf "$wt"
  [ "$rc" != 3 ] || return 3
  return 0
}

bugscan_text() {  # stdin: the result object
  jq -r '
    "Bug scan \(.at): \(.findings) finding(s) in \([.repos[] | select(.status == "scanned")] | length) scanned repo(s)"
      + (if .dryRun then " (dry run: nothing was scanned)" else "" end),
    (.repos[] |
      if .status == "scanned" then
        "\n\(.repo)  (\(if .from then .from[0:7] + ".." else "whole tree at " end)\(.to[0:7]))",
        (if (.findings | length) == 0 then "  no bugs found"
         else (.findings | sort_by({"high":0,"medium":1,"low":2}[.severity] // 3)[] | "  [\(.severity)] \(.file):\(.line)  \(.title)\n      \(.detail)") end)
      elif .status == "error" then "\n\(.repo)  error: \(.error)"
      elif .status == "would scan" then "\n\(.repo)  would scan \(if .from then .from[0:7] + ".." else "the whole tree at " end)\(.to[0:7])"
      else empty end)'
}

bugscan_last() {
  local f; f="$(printf '%s\n' "$(bugscan_dir)"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*.json | sort -r | head -n 1)"
  [ -f "$f" ] || { echo "No bug scan yet. Run one: deploys bugscan" >&2; return 1; }
  if [ "${json:-0}" = 1 ]; then jq . "$f"; else bugscan_text < "$f"; fi
}

bugscan_schedule() {
  case "${1:-status}" in
    on)
      local at="${2:-06:00}"
      case "$at" in [0-2][0-9]:[0-5][0-9]) [ "$((10#${at%%:*}))" -le 23 ] || die "The time is HH:MM, 00:00 to 23:59." ;; *) die "The time is HH:MM, 00:00 to 23:59." ;; esac
      require_write "bugscan schedule"
      bugscan_codex >/dev/null || echo "Note: Codex is not installed yet. $BUGSCAN_INSTALL" >&2
      job_on "$BUGSCAN_LABEL" "@$at" DeployCenter-bugscan bugscan --scheduled
      echo "The bug scan runs every day at $at (results: deploys bugscan last)." ;;
    off) job_off "$BUGSCAN_LABEL"; echo "The bug scan no longer runs by itself." ;;
    status)
      local on=false codex=false p; p="$(job_plist "$BUGSCAN_LABEL")"
      [ -f "$p" ] && { ! command -v launchctl >/dev/null 2>&1 || launchctl print "gui/$(id -u)/$BUGSCAN_LABEL" >/dev/null 2>&1; } && on=true
      ! bugscan_codex >/dev/null || codex=true
      if [ "${json:-0}" = 1 ]; then jq -n --argjson on "$on" --argjson codex "$codex" '{scheduled:$on, codex:$codex}'
      else echo "$([ "$on" = true ] && echo on || echo off), codex $([ "$codex" = true ] && echo installed || echo "not installed")"; fi ;;
    *) die_usage "Usage: deploys bugscan schedule on [HH:MM] | off | status [--json]" ;;
  esac
}

x_bugscan_main() {
  local only="" full=0 dry=0 notify=1 scheduled=0 st repos=() r line all="" res f rc
  case "${1:-}" in
    schedule) shift; bugscan_schedule "$@"; return ;;
    last) shift; [ "${1:-}" != --json ] || json=1; bugscan_last; return ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --only) [ -n "${2:-}" ] || die_usage "--only needs a repo name"; only="$2"; shift ;;
      --full) full=1 ;;
      --dry-run) dry=1 ;;
      --json) json=1 ;;
      --no-notify) notify=0 ;;
      --scheduled) scheduled=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys bugscan [--only <repo>] [--full] [--dry-run] [--json] [--no-notify] | last [--json] | schedule on [HH:MM]|off|status" ;;
    esac
    shift
  done
  if [ "$dry" = 0 ] && ! bugscan_codex >/dev/null; then echo "Codex is not installed. $BUGSCAN_INSTALL" >&2; return 3; fi
  if [ "$scheduled" = 1 ] && declare -F lg_check >/dev/null && [ "$(lg_check 2>/dev/null)" = throttled ]; then
    echo "The Mac is overloaded (load guard): the bug scan waits for its next run."; return 0
  fi
  [ "$dry" = 1 ] || require_write "bugscan"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    [ -z "$only" ] || [ "${r##*/}" = "$only" ] || continue
    repos+=("$r")
  done < <(repos_list)
  [ ${#repos[@]} -gt 0 ] || die "No repo to scan${only:+ named $only} (the repos of deploys repos: repos.json in the config folder)."
  st="$(bugscan_state)"
  for r in "${repos[@]}"; do
    [ "${json:-0}" = 1 ] || [ "$dry" = 1 ] || echo "Scanning ${r##*/} ..." >&2
    rc=0; line="$(bugscan_one "$r" "$full" "$dry" "$st")" || rc=$?
    [ "$rc" != 3 ] || { echo "Codex is not installed. $BUGSCAN_INSTALL" >&2; return 3; }
    [ -n "$line" ] || continue
    all="$all$line"$'\n'
    if [ "$(jq -r '.status' <<<"$line")" = scanned ]; then
      st="$(jq -c --arg r "$r" --arg t "$(jq -r .to <<<"$line")" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.[$r] = {sha:$t, at:$at}' <<<"$st")"
    fi
  done
  res="$(printf '%s' "$all" | jq -s -c --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson dry "$([ "$dry" = 1 ] && echo true || echo false)" \
    '{at:$at, dryRun:$dry, findings:([.[].findings // [] | length] | add // 0), repos:.}')"
  if [ "$dry" = 0 ]; then
    printf '%s' "$st" | atomic_write "$(bugscan_state_file)"
    mkdir -p "$(bugscan_dir)"; f="$(bugscan_dir)/$(date +%Y-%m-%d-%H%M%S).json"
    printf '%s\n' "$res" > "$f"
    if [ "$notify" = 1 ] && jq -e '[.repos[] | select(.status == "scanned")] | length > 0' >/dev/null <<<"$res"; then
      af_notify "$(jq -r '"Bug scan: \(.findings) finding(s)" + ([.repos[] | select((.findings // []) | length > 0) | "\(.repo) \(.findings | length)"]
        | if length == 0 then "" else " (" + join(", ") + ")" end) + ". deploys bugscan last"' <<<"$res")" >/dev/null
    fi
  fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$res"; else bugscan_text <<<"$res"; fi
}
