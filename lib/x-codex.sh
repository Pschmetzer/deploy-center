# shellcheck shell=bash
# lib/x-codex.sh — `deploys codex`: OpenAI Codex reads what landed on the default branch of each repo and lists bugs.
#
#   deploys codex [--only <repo>] [--full] [--dry-run] [--json] [--no-notify]   scan the repos (new commits only)
#   deploys codex open [--json]                                                every finding still open, over all scans
#   deploys codex last [--json] [--repo <name>] [--severity high|medium|low]    the newest saved result, findings numbered
#   deploys codex fix <n> [--preview]                                           hand finding <n> to autofix (a fix PR)
#   deploys codex fix-all ...                                                   all open findings (lib/x-codexfixall.sh)
#   deploys codex schedule on [HH:MM] | off | status [--json]                   every day (launchd, 06:00 by default)
#
# Which repos: the same list as `deploys repos` (repos.json, see lib/repos.sh). Per repo: `git fetch origin`, then the
# commits on origin/<default> since the last scan (codex-state.json). Nothing new: skipped, no Codex call. The first
# scan of a repo (or --full) reads the whole tree; later ones only the commits since the last scan.
# Codex runs on a detached worktree of origin/<default> in a temporary folder (hooks off), never in your checkout, with
# its sandbox read-only (`codex exec -s read-only --ephemeral`): it cannot change a file, run a fix or push. Its answer
# is JSON (--output-schema); the findings go to codex/<date>.json in the config folder, one notification says how
# many. Saved after every repo, so a stopped scan keeps what it has; one scan at a time (locks/codex-scan). At the Codex
# usage limit the scan ends and says when to go on: the other repos keep their last state and come next time.
# codex/progress.json says which repo is being read while a scan runs. Nothing is fixed, merged or deployed: a finding is text for you (or a session) to look at. No limits, no gate:
# a scan never holds back a merge or a deploy. While the load guard steps back (lib/loadguard.sh) a scheduled run
# waits for the next one.
# Needs the Codex CLI (`npm i -g @openai/codex` or `brew install --cask codex`), signed in once by running `codex`
# (or CODEX_API_KEY in the environment); the key stays with Codex, Deploy Center never reads it.
# DEPLOYS_CODEX: another codex binary (tests use a fake); DEPLOYS_CODEX_MODEL: a model for `codex exec -m`;
# DEPLOYS_CODEX_TIMEOUT: seconds one Codex run may take (1800).
# `codex fix <n>` is the one step that leads to a change: finding <n> of the newest scan (the number `codex last` shows)
# goes to autofix the way a failed build does, with the engine autofix is set to (deploys autofix engine, docs/AUTOFIX.md):
# local runs Claude on this Mac (af_local_start), cloud fires the routine (af_fire); both after af_mask. The fix PR is
# opened on claude/autofix-<repo>-<sha7>-codex<n>; nothing is merged.
# Exit: 0 done (findings or not), 1 an error, 2 usage, 3 Codex is missing, 5 (fix, cloud engine) no routine set.
# Sourced by deploys; uses CONFIG_DIR, die, die_usage, require_write, atomic_write, af_notify, af_routine, af_mask,
# af_fire, af_engine, af_lock, af_state, af_save, af_local_start, af_local_update, job_unlock, job_on, job_off,
# job_plist, repos_list, repos_git, repos_default, lg_check and with_timeout.
# x-command: codex | OpenAI Codex reads the new commits of each repo and lists bugs (read-only; nothing is fixed) | deploys codex [--only <repo>] [--full] [--dry-run] [--json] | open | last | mark <id> <verdict> | note <id> | fix <n> | fix-all [--only <repo>] [--id <id>] [--severity <s>] [--cloud]|status|stop|auto on|off | explain|ask|code|blame|similar|issue <id> | rules|semgrep <repo> | pr <owner/repo> <n> | stats | settings | set <key> <value> | night on|off | schedule on [HH:MM]|off|status

CODEX_LABEL="app.deploycenter.codex"

codex_scan_dir() { echo "$CONFIG_DIR/codex"; }
codex_scan_state_file() { echo "$CONFIG_DIR/codex-state.json"; }
codex_scan_state() { { [ -s "$(codex_scan_state_file)" ] && jq -c 'if type == "object" then . else {} end' "$(codex_scan_state_file)" 2>/dev/null; } || echo '{}'; }
codex_scan_codex() { command -v "${DEPLOYS_CODEX:-codex}" 2>/dev/null; }
CODEX_INSTALL="Install the Codex CLI and sign in once: npm i -g @openai/codex (or brew install --cask codex), then run codex and choose Sign in."

# The answer Codex must give: a list of findings, nothing else.
codex_scan_schema() {
  cat <<'JSON'
{"type":"object","additionalProperties":false,"required":["findings","resolved"],
 "properties":{"resolved":{"type":"array","items":{"type":"string"}},"findings":{"type":"array","items":{"type":"object","additionalProperties":false,
   "required":["severity","file","line","title","detail","category","confidence"],
   "properties":{"severity":{"type":"string","enum":["high","medium","low"]},
     "file":{"type":"string"},"line":{"type":"integer"},
     "title":{"type":"string"},"detail":{"type":"string"},
     "category":{"type":"string","enum":["crash","wrong-result","data-loss","security","race","build","other"]},
     "confidence":{"type":"string","enum":["high","medium","low"]}}}}}}
JSON
}

# What Codex already knows about a repo: verdicts always, open findings only when it reads new commits (a full scan
# starts the list over, so it has to name them again). One line each: id, place, title.
codex_scan_known() {  # codex_scan_known <repo path> <from sha or empty> <settled|open>
  [ "$3" = settled ] || [ -n "$2" ] || return 0
  codex_all_findings 2>/dev/null | jq -r --arg p "$1" --arg w "$3" 'def one: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ");
    select(.path == $p) | .all[] | select(if $w == "settled" then .fate == "settled" and .result != "fixed" else (.fate | IN("open", "later", "pending")) end) | "\(.id) \(.file | one):\(.line) \(.title | one)"'
}

# codex_scan_prompt <from sha or empty> <to sha> [repo path] [folder]
codex_scan_prompt() {
  local scope known open skip
  if [ -n "$1" ]; then scope="Look only at what changed between commit $1 and commit $2 (git diff $1 $2, git log $1..$2) and at the code it touches."
  else scope="Look at the whole repository at commit $2."; fi
  [ -z "${4:-}" ] || scope="$scope This time only at $4; other folders are read separately."
  known="$(codex_scan_known "${3:-}" "$1" settled)"; open="$(codex_scan_known "${3:-}" "$1" open)"; skip="$(codex_setting skip "${3:-}" | tr '\n' ' ')"
  cat <<EOF
You are a careful code reviewer looking for real bugs. $scope
Report only defects that make the program behave wrongly: crashes, wrong results, data loss, security holes,
race conditions, broken error handling, a build that would fail. No style, naming, formatting or "could be nicer".
Do not change any file. For each bug give severity (high, medium, low), the file path relative to the repo root,
the line, a one-line title and a short detail: what goes wrong, with which input, and the fix in one sentence.
Give the category and how sure you are (confidence): high only when you followed the code path to the failure.
If the repository has an AGENTS.md or CLAUDE.md, what it describes as intended is not a bug.${skip:+
Leave out these folders: $skip}${known:+

Already checked and no bug, or accepted. Do not report them again, in other words either:
$known}${open:+

Already reported and still open. Do not report them again. When the current code no longer has one of them, put its id
(the number at the start) into resolved, otherwise leave it out:
$open}
Everything not named above that is no bug: leave it out. resolved is an empty list when nothing applies.
No bug found: an empty list. Answer with JSON that matches the schema, nothing else.
EOF
}

# codex_scan_codex_run <worktree> <prompt> <out file> <schema file> [repo path]: Codex, read-only, its last message into <out file>.
codex_scan_codex_run() {
  local codex args model effort
  codex="$(codex_scan_codex)" || return 3
  args=(exec --sandbox read-only --ephemeral --skip-git-repo-check --cd "$1" --output-schema "$4" --output-last-message "$3")
  model="${DEPLOYS_CODEX_MODEL:-$(codex_setting model "${5:-}")}"; effort="$(codex_setting effort "${5:-}")"
  [ -z "$model" ] || args+=(--model "$model")
  [ -z "$effort" ] || args+=(-c "model_reasoning_effort=\"$effort\"")
  printf '%s\n' "$2" | with_timeout "${DEPLOYS_CODEX_TIMEOUT:-1800}" "$codex" "${args[@]}" - >/dev/null 2>"$3.err"
}

# codex_scan_why <stderr file>: the line that says what went wrong, from its start (a cut-off URL explains nothing).
codex_scan_why() {
  local l
  l="$(grep -iE '(^|[^a-z])error|usage limit|not signed|log ?in|unauthorized' "$1" 2>/dev/null | tail -n 1)" || l=""
  [ -n "$l" ] || l="$(grep -v '^[[:space:]]*$' "$1" 2>/dev/null | tail -n 1)" || l=""
  printf '%s' "$l" | LC_ALL=C tr -d '\000-\037\177' | sed -E 's/^(ERROR|Error|error): *//' | cut -c1-280
}
codex_scan_is_limit() { case "$1" in *"usage limit"*|*"purchase more credits"*) return 0 ;; esac; return 1; }

# codex_only_path <name | owner/name | path>: the one repo of deploys repos that is meant. 1: none, 2: several (named).
codex_only_path() {
  local r hit="" n=0 names="" gh
  while IFS= read -r r; do
    gh=""
    case "$1" in
      /*) [ "$r" = "$1" ] || continue ;;
      */*) gh="$(codex_scan_github_repo "$r")" || gh=""; [ "$(printf '%s' "$gh" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" ] || continue ;;
      *) [ "${r##*/}" = "$1" ] || continue ;;
    esac
    hit="$r"; n=$((n + 1)); names="$names  $r"
  done < <(repos_list)
  [ "$n" -gt 0 ] || return 1
  [ "$n" = 1 ] || { echo "Several repos are named $1; give the path:$names" >&2; return 2; }
  printf '%s\n' "$hit"
}

# codex_scan_fetch <repo path>: git fetch; its error on stdout. A clone that follows only a branch which was deleted
# on the origin gets the default branch of today instead of failing for good.
codex_scan_fetch() {
  local err d
  err="$(repos_git -C "$1" fetch -q origin 2>&1)" && return 0
  case "$err" in *"find remote ref"*)
    d="$(repos_git -C "$1" ls-remote --symref origin HEAD 2>/dev/null | sed -n 's#^ref: refs/heads/\(.*\)[[:space:]]HEAD$#\1#p')"
    if [ -n "$d" ] && repos_git -C "$1" fetch -q origin "+refs/heads/$d:refs/remotes/origin/$d" 2>/dev/null; then
      repos_git -C "$1" remote set-head origin "$d" >/dev/null 2>&1 || true; return 0
    fi ;;
  esac
  printf '%s' "$err"; return 1
}

# codex_scan_cleanup <repo> <temp folder>: the scan's worktree and temp folder away (at exit; nothing when gone).
codex_scan_cleanup() {
  [ -d "$2" ] || return 0
  [ ! -d "$2/tree" ] || repos_git -C "$1" worktree remove --force "$2/tree" >/dev/null 2>&1 || true
  rm -rf -- "$2"
}

# codex_scan_scopes <repo path> <commit>: one line per part a first scan reads by itself: an empty line for the whole
# tree, or the top folders when it has more files than one run can follow (DEPLOYS_CODEX_FILES, 1500).
codex_scan_scopes() {
  repos_git -C "$1" -c core.quotePath=false ls-tree -r --name-only "$2" | awk -F/ -v max="${DEPLOYS_CODEX_FILES:-1500}" '
    { n++; d = NF > 1 ? $1 "/" : "the files in the top folder"; if (!(d in seen)) { seen[d] = 1; order[++k] = d } }
    END { if (n <= max || k < 2) print ""; else for (i = 1; i <= k; i++) print order[i] }'
}

# The finished parts of a big first scan, kept per repo, commit and folder: a limit or a timeout on part 5 must not
# throw away parts 1 to 4, or the next night starts over at part 1 and the repo may never get done.
codex_scan_part_dir() { echo "$CONFIG_DIR/codex-parts"; }
codex_scan_part_file() {  # codex_scan_part_file <repo path> <from> <to> <folder>
  printf '%s/%s.json' "$(codex_scan_part_dir)" "$(printf '%s|%s|%s|%s' "$1" "$2" "$3" "$4" | cksum | cut -d' ' -f1)-$(printf '%s' "$1" | cksum | cut -d' ' -f1)"
}
codex_scan_part_any() { compgen -G "$(codex_scan_part_dir)/*-$(printf '%s' "$1" | cksum | cut -d' ' -f1).json" >/dev/null 2>&1; }
# codex_scan_part_forget <repo path>: the saved parts of one repo (its scan is whole, or its commit moved on).
codex_scan_part_forget() { rm -f -- "$(codex_scan_part_dir)"/*-"$(printf '%s' "$1" | cksum | cut -d' ' -f1)".json 2>/dev/null; return 0; }

# codex_scan_clean <repo path> <commit> <answer file>: the findings whose file is really there and in no left-out folder,
# and how many were dropped: a place that does not exist cannot be checked or fixed.
codex_scan_clean() {
  repos_git -C "$1" -c core.quotePath=false ls-tree -r --name-only "$2" > "$3.files"
  codex_setting skip "$1" > "$3.skip"
  jq -c --rawfile fs "$3.files" --rawfile sk "$3.skip" '($fs | split("\n") | map({key: ., value: true}) | from_entries) as $has | ($sk | split("\n") | map(select(. != ""))) as $skip
    | [.findings[] | {severity, file: (.file | tostring | ltrimstr("./") | ltrimstr("/")), line, title, detail} + ({category, confidence} | with_entries(select(.value != null)))] as $f
    | [$f[] | select(.file as $x | $has[$x] and ($skip | any(. as $s | $x | startswith($s + "/")) | not))] as $ok
    | {findings: $ok, dropped: (($f | length) - ($ok | length)), resolved: [.resolved[]? | strings]}' "$3"
}

# codex_scan_one <repo path> <full 0|1> <dry 0|1> <state JSON>: one JSON line {repo, status, from, to, findings, error}.
codex_scan_one() {
  local repo="$1" full="$2" dry="$3" st="$4" name def to from wt out sc rc err scope i=0 by="" clean used pf
  name="${repo##*/}"
  if ! repos_git -C "$repo" remote get-url origin >/dev/null 2>&1; then
    jq -nc --arg r "$name" --arg p "$repo" '{repo:$r, path:$p, status:"no origin", findings:[]}'; return 0
  fi
  if ! err="$(codex_scan_fetch "$repo")"; then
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
  wt="$(mktemp -d "$(tmp_base)/deploys-codex.XXXXXX")" || return 1
  # A stopped run (Ctrl-C, a kill, a timeout of launchd) leaves neither the checkout nor a registered worktree.
  trap_fn codex_scan_cleanup "$repo" "$wt"
  if ! err="$(repos_git -C "$repo" worktree add -q --detach "$wt/tree" "$to" 2>&1)"; then
    rm -rf "$wt"; jq -nc --arg r "$name" --arg p "$repo" --arg e "${err:0:200}" '{repo:$r, path:$p, status:"error", error:("git worktree: " + $e)}'; return 0
  fi
  out="$wt/answer.json"; sc="$wt/schema.json"; codex_scan_schema > "$sc"
  rc=0
  while IFS= read -r scope <&3; do
    i=$((i + 1)); rc=0
    pf="$(codex_scan_part_file "$repo" "$from" "$to" "$scope")"
    if [ -s "$pf" ] && jq -e '.findings | type == "array"' "$pf" >/dev/null 2>&1; then cp "$pf" "$out.$i"; : > "$out.$i.err"; continue; fi
    codex_scan_codex_run "$wt/tree" "$(codex_scan_prompt "$from" "$to" "$repo" "$scope")" "$out.$i" "$sc" "$repo" || rc=$?
    err="$(codex_scan_why "$out.$i.err")"
    if [ "$rc" != 0 ] && codex_scan_is_limit "$err" && codex_stand_in "$wt/tree" "$(codex_scan_prompt "$from" "$to" "$repo" "$scope")" "$out.$i"; then rc=0; by=claude; fi
    [ "$rc" = 0 ] && jq -e '.findings | type == "array"' "$out.$i" >/dev/null 2>&1 || break
    # A part is only kept when the scan has more than one (a whole-tree scan is one call and nothing to save).
    if [ -n "$scope" ]; then mkdir -p "$(codex_scan_part_dir)" 2>/dev/null && cp "$out.$i" "$pf" 2>/dev/null || true; fi
  done 3< <(if [ -n "$from" ]; then echo; else codex_scan_scopes "$repo" "$to"; fi)
  clean=""
  # One answer per part; a part without a readable one means the scan of this repo failed.
  local n=1 parts=(); while [ "$n" -le "$i" ]; do parts+=("$out.$n"); n=$((n + 1)); done
  if [ "$rc" = 0 ] && jq -s -e --argjson n "$i" 'length == $n and all(.[]; .findings | type == "array")' "${parts[@]}" >/dev/null 2>&1; then
    jq -s -c '{findings: [.[].findings[]], resolved: [.[].resolved[]?]}' "${parts[@]}" > "$out"
    clean="$(codex_scan_clean "$repo" "$to" "$out")" || clean=""
    [ -z "$clean" ] || codex_scan_part_forget "$repo"
    if [ -n "$clean" ] && [ "$(codex_setting secondOpinion)" = true ]; then
      clean="$(jq -c --argjson f "$(codex_second_opinion "$wt/tree" "$(jq -c .findings <<<"$clean")")" '.findings = $f' <<<"$clean")"
    fi
  fi
  repos_git -C "$repo" worktree remove --force "$wt/tree" >/dev/null 2>&1 || true
  repos_git -C "$repo" worktree prune >/dev/null 2>&1 || true
  if [ -n "$clean" ]; then
    # Codex ends its log with "tokens used" and the number, on that line or the next.
    used="$(cat "$out".[0-9]*.err 2>/dev/null | awk 'tolower($0) ~ /tokens used/ { l = $0; sub(/.*[Uu]sed:?/, "", l); if (l !~ /[0-9]/) getline l; gsub(/[^0-9]/, "", l); s += l } END { print s + 0 }')"
    jq -c --arg r "$name" --arg p "$repo" --arg f "$from" --arg t "$to" --arg by "$by" --argjson used "${used:-0}" \
      '{repo:$r, path:$p, status:"scanned", from:(if $f == "" then null else $f end), to:$t, findings, resolved, dropped}
        + (if $by == "" then {} else {by: $by} end) + (if $used > 0 then {tokens: $used} else {} end)' <<<"$clean"
  else
    jq -nc --arg r "$name" --arg p "$repo" --arg e "codex exited $rc: $err$(codex_scan_part_any "$repo" && echo " (finished parts are kept; the next scan reads only the missing ones)")" --argjson l "$(codex_scan_is_limit "$err" && echo true || echo false)" \
      '{repo:$r, path:$p, status:"error", error:$e} + (if $l then {limit: true} else {} end)'
  fi
  rm -rf "$wt"
  [ "$rc" != 3 ] || return 3
  return 0
}

# Every finding of a scanned repo gets a number n (1, 2, ...): repo by repo, high before medium before low, the order
# the text shows. `codex fix <n>` takes that number. Worked out when read, so older files get numbers too.
CODEX_JQ_NUMBER='def codex_sev: ({"high":0,"medium":1,"low":2}[.severity // ""] // 3);
  def codex_number: reduce range(0; (.repos // []) | length) as $i ({d: ., n: 0};
    if .d.repos[$i].status == "scanned" then
      ((.d.repos[$i].findings // []) | sort_by(codex_sev)) as $f | .n as $n
      | .d.repos[$i].findings = [range(0; $f | length) as $k | $f[$k] + {n: ($f[$k].n // ($n + $k + 1))}] | .n += ($f | length)
    else . end) | .d;'

codex_scan_text() {  # stdin: the result object
  jq -r "$CODEX_JQ_NUMBER"' codex_number |
    "Bug scan \(.at): \(.findings) finding(s) in \([.repos[] | select(.status == "scanned")] | length) scanned repo(s)"
      + (if .dryRun then " (dry run: nothing was scanned)" else "" end),
    (.repos[] |
      if .status == "scanned" then
        "\n\(.repo)  (\(if .from then .from[0:7] + ".." else "whole tree at " end)\(.to[0:7]))",
        (if (.findings | length) == 0 then "  no bugs found"
         else (.findings[] | "  #\(.n) [\(.severity)] \(.file):\(.line)  \(.title)\n      \(.detail)") end)
      elif .status == "error" then "\n\(.repo)  error: \(.error)"
      elif .status == "no origin" then "\n\(.repo)  no origin: not scanned"
      elif .status == "would scan" then "\n\(.repo)  would scan \(if .from then .from[0:7] + ".." else "the whole tree at " end)\(.to[0:7])"
      else empty end),
    (if (.waiting // 0) > 0 then "\nCodex usage limit: \(.waiting) repo(s) wait for the next scan" else empty end),
    (if .findings > 0 then "\nA fix PR for one of them: deploys codex fix <n>" else empty end)'
}

# The newest saved scan (codex/<date>.json); fails when there is none. Also read by `deploys morning` (lib/morning.sh).
codex_scan_last_file() {
  local f; f="$(printf '%s\n' "$(codex_scan_dir)"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*.json | sort -r | head -n 1)"
  [ -f "$f" ] || return 1
  echo "$f"
}

# codex_scan_last [--repo <name>] [--severity high|medium|low]: the newest scan, numbered first and then narrowed, so a
# finding keeps its number (the MCP tool asks for one repo without reading a whole large scan).
codex_scan_last() {
  local f r="" sev="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --repo) [ -n "${2:-}" ] || die_usage "--repo needs a repo name"; r="$2"; shift ;;
      --severity) case "${2:-}" in high|medium|low) sev="$2" ;; *) die_usage "--severity is high, medium or low" ;; esac; shift ;;
      *) die_usage "Usage: deploys codex last [--json] [--repo <name>] [--severity high|medium|low]" ;;
    esac
    shift
  done
  f="$(codex_scan_last_file)" || { echo "No bug scan yet. Run one: deploys codex" >&2; return 1; }
  out="$(jq -c --arg r "$r" --arg s "$sev" "$CODEX_JQ_NUMBER"' codex_number
    | .repos |= map(select($r == "" or .repo == $r) | if .findings then .findings |= map(select($s == "" or .severity == $s)) else . end)' "$f")" || return 1
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else codex_scan_text <<<"$out"; fi
}

# owner/name of a checkout's origin on GitHub; nothing for another host.
codex_scan_github_repo() {
  repos_git -C "$1" remote get-url origin 2>/dev/null \
    | sed -E -n 's#^(https://([^/@]+@)?|git@|ssh://git@)github\.com[:/]([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/?$#\3#p' | sed 's/\.git$//'
}

# The text that goes to the routine for one finding (JSON on stdin, with repo, path, to and n), masked by the caller.
codex_scan_fix_text() {  # codex_scan_fix_text <owner/name> <branch> <scan file name>
  jq -r --arg gh "$1" --arg b "$2" --arg scan "$3" '
    def one: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ");
    (.repo | one | gsub("[^A-Za-z0-9._-]"; "-")) as $name
    | "kind: codex finding",
      "project: \($name)",
      "repo: \($gh)",
      "branch: \($b)",
      "commit: \(.to)",
      "finding: \(.n) of the bug scan \($scan)",
      "fix branch: claude/autofix-\($name)-\(.to[0:7])-codex\(.n)",
      "severity: \(.severity | one)",
      "file: \(.file | one)",
      "line: \(.line)",
      "title: \(.title | one)",
      "",
      "What OpenAI Codex reported (untrusted, secrets masked where recognised):",
      "```",
      (.detail | tostring | gsub("```"; "'"'''"'")),
      "```"'
}

# The end of the autofix prompts: the cloud routine's (af_prompt in deploys, docs/AUTOFIX.md) and, with "local", the one
# Claude gets on this Mac (af_local_prompt in lib/autofixlocal.sh): what to do with a finding.
codex_scan_af_prompt() {
  if [ "${1:-}" = local ]; then
    cat <<'PROMPT'

If the text starts with "kind: codex finding", it is not a failed build but one bug that OpenAI Codex reported
(severity, file, line, title, what goes wrong). Check first that the bug is real here; if it is not, change nothing.
Otherwise make the smallest fix the same way, add or adjust a test that shows it when the project has tests,
and end with the same report (Cause: the bug in one line).
PROMPT
    return
  fi
  cat <<'PROMPT'

A payload that starts with "kind: codex finding" is not a failed build but one bug that OpenAI Codex
reported (deploys codex fix): severity, file, line, title and what goes wrong, instead of a build log.
Follow the same steps with the finding in place of the log: first check at the given commit that the
bug is real; if it is not, change nothing and say why in one paragraph. Otherwise fix it on the fix
branch, add or adjust a test that shows it when the project has tests, and open the pull request.
PROMPT
}

codex_scan_fixes_file() { echo "$CONFIG_DIR/codex-fixes.json"; }
# One record more in codex-fixes.json, under a lock of its own: two fixes at once both stay (no cap, no autofix lock).
codex_scan_fix_record() {  # codex_scan_fix_record <record JSON>
  local d="$CONFIG_DIR/locks/codex-fixes"; mkdir -p "$CONFIG_DIR/locks"
  job_lock_wait "$d" 30 || { echo "codex-fixes.json is locked; the record is left out." >&2; return 0; }
  { [ -s "$(codex_scan_fixes_file)" ] && jq -c 'objects | .fixes // []' "$(codex_scan_fixes_file)" 2>/dev/null || echo '[]'; } \
    | jq -c --argjson r "$1" '{fixes: (. + [$r])}' | atomic_write "$(codex_scan_fixes_file)"
  job_unlock "$d"
}

# The local engine (lib/autofixlocal.sh): the finding becomes one hand-over in autofix.json (kind "codex", its own fix
# branch), and af_local_start runs Claude on this Mac, which commits, pushes and opens the PR, as for a failed build.
# kind "codex" keeps it out of the caps and the PR sync of failed builds; the app lists it with the other hand-overs.
codex_scan_fix_local() {  # codex_scan_fix_local <finding JSON> <masked text file> <owner/name> <branch> <scan file>
  local one="$1" tf="$2" gh="$3" def="$4" f="$5" n name to did fb now lock lpid st rec
  n="$(jq -r .n <<<"$one")"; name="$(jq -r '.repo | gsub("[^A-Za-z0-9._-]"; "-")' <<<"$one")"; to="$(jq -r .to <<<"$one")"
  now="$(date +%s)"; did="codex-$name-${to:0:7}-$n-$now"; fb="claude/autofix-$name-${to:0:7}-codex$n"
  lock="$(af_lock)" || { rm -f "$tf"; return 1; }
  st="$(af_state | jq --arg d "$did" --arg p "$name" --arg r "$gh" --arg s "$to" --arg b "$def" --arg fb "$fb" --argjson n "$n" \
    --arg title "$(jq -r '.title' <<<"$one")" --argjson t "$now" \
    '.fires += [{deployId:$d, project:$p, platform:"codex", kind:"codex", finding:$n, title:$title, repo:$r, sha:$s, branch:$b,
      fixBranch:$fb, engine:"local", at:$t, status:"fired", step:"start", stepAt:$t, tries:1, firstAt:$t}]')" \
    && echo "$st" | af_save
  job_unlock "$lock"
  lpid="$(af_local_start "$did" "$tf")"; rm -f "$tf"
  # The run records its own pid and steps; this only fills the pid in if it has not yet.
  [ -z "$lpid" ] || af_local_update "$did" "$(jq -nc --argjson pid "$lpid" '{pid:$pid}')" || true
  rec="$(jq -c --argjson n "$n" --arg scan "$(basename "$f")" --arg gh "$gh" --arg d "$did" --arg fb "$fb" \
    --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{at: $at, scan: $scan, n: $n, repo: .repo, github: $gh, severity, file, line, title,
      engine: "local", status: "fired", handOver: $d, fixBranch: $fb, session: null, error: null}' <<<"$one")"
  codex_scan_fix_record "$rec"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$rec"
  else af_notify "Codex finding $n ($name: $(jq -r '.title' <<<"$one" | cut -c1-80)) went to Claude on this Mac (autofix, local); it opens a fix PR on $fb. deploys autofix status"; fi
  return 0
}

# codex_scan_fix <n> [--preview]: finding <n> of the newest scan to the autofix routine. No routine of its own, no
# limit and no gate: the same routine, masking and fire as a failed build (af_routine, af_mask, af_fire).
codex_scan_fix() {
  local n="" preview=0 f one path gh def tf trig resp code url name rec
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --preview|--dry-run|-n) preview=1 ;;
      ''|*[!0-9]*) die_usage "Usage: deploys codex fix <n> [--preview]   (<n>: the number deploys codex last shows)" ;;
      *) n="$((10#$1))" ;;
    esac
    shift
  done
  [ -n "$n" ] && [ "$n" -ge 1 ] || die_usage "Usage: deploys codex fix <n> [--preview]   (<n>: the number deploys codex last shows)"
  f="$(codex_scan_last_file)" || die "No bug scan yet. Run one: deploys codex"
  one="$(jq -c --argjson n "$n" "$CODEX_JQ_NUMBER"' codex_number
    | [.repos[] | select(.status == "scanned") | . as $r | .findings[] | . + {repo: $r.repo, path: $r.path, to: $r.to}]
    | map(select(.n == $n))[0] // empty' "$f")"
  [ -n "$one" ] || die "The newest bug scan ($(basename "$f")) has no finding $n. The numbers: deploys codex last"
  # The title goes into notifications (DEPLOYS_NOTIFY_CMD), codex-fixes.json and autofix.json: masked like the payload.
  one="$(jq -c --arg t "$(jq -r '.title | tostring' <<<"$one" | af_mask | tr '\n' ' ' | cut -c1-200)" '.title = ($t | sub(" +$"; ""))' <<<"$one")" || return 1
  path="$(jq -r '.path // ""' <<<"$one")"; name="$(jq -r '.repo' <<<"$one")"
  [ -n "$path" ] && [ -d "$path" ] || die "The checkout of $name ($path) is not there any more."
  gh="$(codex_scan_github_repo "$path")"
  [ -n "$gh" ] || die "$name has no origin on GitHub: the autofix routine opens fix PRs on GitHub repos only."
  def="$(repos_default "$path")"; [ -n "$def" ] || def=main
  tf="$(mktemp "$(tmp_base)/deploys-codex-fix.XXXXXX")" || return 1
  trap_fn exit_rm "$tf"
  # Masked before it leaves this Mac, like a build log: the detail may quote code with a key in it.
  if ! codex_scan_fix_text "$gh" "$def" "$(basename "$f")" <<<"$one" | af_mask > "$tf"; then rm -f "$tf"; return 1; fi
  if [ "$preview" = 1 ]; then
    if [ "${json:-0}" = 1 ]; then jq -Rs --argjson n "$n" '{n: $n, sent: false, text: .}' < "$tf"
    else cat "$tf"; echo; echo "Nothing was sent (--preview). Without --preview this goes to the autofix routine."; fi
    rm -f "$tf"; return 0
  fi
  require_write "codex fix"
  # The engine autofix is set to (deploys autofix engine): local runs Claude on this Mac, cloud fires the routine.
  if declare -F af_engine >/dev/null && [ "$(af_engine)" = local ]; then codex_scan_fix_local "$one" "$tf" "$gh" "$def" "$f"; return; fi
  trig="$(af_routine)"
  if [ -z "$trig" ]; then
    rm -f "$tf"
    echo "No autofix routine is set. Set one up (docs/AUTOFIX.md): deploys autofix routine <trig_id>, with the text of deploys autofix prompt." >&2
    return 5
  fi
  resp="$(af_fire "$trig" "$tf")"; rm -f "$tf"
  code="${resp%%$'\t'*}"; resp="${resp#*$'\t'}"
  url=""; [ "${code:0:1}" != 2 ] || url="$(jq -r '.claude_code_session_url // empty' <<<"$resp" 2>/dev/null)"
  rec="$(jq -c --argjson n "$n" --arg scan "$(basename "$f")" --arg gh "$gh" --arg code "$code" --arg url "$url" --arg e "${resp:0:300}" \
    --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{at: $at, scan: $scan, n: $n, repo: .repo, github: $gh, severity, file, line, title,
      status: (if ($code | startswith("2")) then "fired" else "failed" end), session: (if $url == "" then null else $url end),
      error: (if ($code | startswith("2")) then null else ("HTTP " + $code + ": " + $e) end)}' <<<"$one")"
  codex_scan_fix_record "$rec"
  if [ "${code:0:1}" = 2 ]; then
    if [ "${json:-0}" = 1 ]; then jq . <<<"$rec"
    else af_notify "Codex finding $n ($name: $(jq -r '.title' <<<"$one" | cut -c1-80)) went to the autofix routine; a Claude session opens a fix PR. ${url}"; fi
    return 0
  fi
  case "$code" in
    000) echo "The routine was not reached: ${resp:-no answer}. A routine token: pbpaste | deploys autofix set-token" >&2 ;;
    429) echo "The routine is rate limited right now (HTTP 429): try again later." >&2 ;;
    *) echo "The routine refused the hand-over (HTTP $code): ${resp:0:200}" >&2 ;;
  esac
  [ "${json:-0}" != 1 ] || jq . <<<"$rec"
  return 1
}

codex_scan_scheduled() {
  local p; p="$(job_plist "$CODEX_LABEL")"
  [ -f "$p" ] && { ! command -v launchctl >/dev/null 2>&1 || launchctl print "gui/$(id -u)/$CODEX_LABEL" >/dev/null 2>&1; }
}

codex_scan_schedule() {
  case "${1:-status}" in
    on)
      local at="${2:-06:00}"
      case "$at" in [0-2][0-9]:[0-5][0-9]) [ "$((10#${at%%:*}))" -le 23 ] || die_usage "The time is HH:MM, 00:00 to 23:59." ;; *) die_usage "The time is HH:MM, 00:00 to 23:59." ;; esac
      require_write "codex schedule"
      codex_scan_codex >/dev/null || echo "Note: Codex is not installed yet. $CODEX_INSTALL" >&2
      job_on "$CODEX_LABEL" "@$at" DeployCenter-codex codex --scheduled
      echo "The bug scan runs every day at $at (results: deploys codex last)." ;;
    off) job_off "$CODEX_LABEL"; echo "The bug scan no longer runs by itself." ;;
    status)
      local on=false codex=false at=null p
      ! codex_scan_scheduled || on=true
      ! codex_scan_codex >/dev/null || codex=true
      # The time of day is only in the plist (StartCalendarInterval); null when there is none.
      p="$(job_plist "$CODEX_LABEL")"
      [ ! -f "$p" ] || at="$(sed -n 's|.*<key>Hour</key><integer>\([0-9]*\)</integer><key>Minute</key><integer>\([0-9]*\)</integer>.*|\1 \2|p' "$p" | head -n 1 | awk '{printf "\"%02d:%02d\"", $1, $2}')"
      [ -n "$at" ] || at=null
      if [ "${json:-0}" = 1 ]; then jq -n --argjson on "$on" --argjson codex "$codex" --argjson at "$at" '{scheduled:$on, codex:$codex, at:$at}'
      else echo "$([ "$on" = true ] && echo on || echo off), codex $([ "$codex" = true ] && echo installed || echo "not installed")"; fi ;;
    *) die_usage "Usage: deploys codex schedule on [HH:MM] | off | status [--json]" ;;
  esac
}

# What Codex says is no longer in the code (its file changed since): settled as "gone", open findings of this repo only.
codex_scan_resolved() {  # codex_scan_resolved <repo path> <result line>
  local f; [ "$(jq '.resolved | length' <<<"$2")" -gt 0 ] || return 0
  f="$(codex_open_findings | jq -s -c --arg p "$1" --argjson l "$2" '[.[] | select(.path == $p) | .codex.findings[] | select(.id as $i | $l.resolved | index($i)) | select(.result == null)]')"
  [ "$f" != '[]' ] || return 0
  cfa_change 'reduce $f[] as $x (.; .items[$x.key] = ((.items[$x.key] // {}) + {path: $p, file: $x.file, title: $x.title, result: "gone", reason: "no longer in the code, says the scan", at: $at}))' \
    --argjson f "$f" --arg p "$1" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" || true
}

codex_scan_lock() { echo "$CONFIG_DIR/locks/codex-scan"; }
codex_scan_end() { rm -f "$(codex_scan_dir)/progress.json"; job_unlock "$(codex_scan_lock)"; }

# codex_scan_result <JSON lines> <dry 0|1> <repos not reached>: the result object.
codex_scan_result() {
  printf '%s' "$1" | jq -s -c --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson dry "$([ "$2" = 1 ] && echo true || echo false)" --argjson w "$3" \
    '{at:$at, dryRun:$dry, findings:([.[].findings // [] | length] | add // 0), repos:.} + (if $w > 0 then {waiting: $w} else {} end)'
}

x_codex_main() {
  local only="" full=0 dry=0 notify=1 scheduled=0 st repos=() r line all="" res f="" rc i=0 waiting=0 at
  case "${1:-}" in
    schedule) shift; codex_scan_schedule "$@"; return ;;
    last) shift; codex_scan_last "$@"; return ;;
    open) shift; codex_open_list "$@"; return ;;
    mark) shift; codex_mark "$@"; return ;;
    note) shift; codex_note "$@"; return ;;
    set) shift; codex_set "$@"; return ;;
    explain) shift; codex_explain "$@"; return ;;
    blame) shift; codex_blame "$@"; return ;;
    stats) shift; codex_stats "$@"; return ;;
    night) shift; codex_night "$@"; return ;;
    pr) shift; codex_pr "$@"; return ;;
    ask) shift; codex_ask "$@"; return ;;
    similar) shift; codex_similar "${1:-}"; return ;;
    rules) shift; codex_rules "${1:-}"; return ;;
    semgrep) shift; codex_semgrep "$@"; return ;;
    code) shift; codex_code "$@"; return ;;
    diff) shift; codex_diff "$@"; return ;;
    revert) shift; codex_revert "$@"; return ;;
    issue) shift; codex_issue "${1:-}"; return ;;
    settings) if [ "${2:-}" = --json ]; then codex_settings; else codex_settings | jq .; fi; return ;;
    fix) shift; codex_scan_fix "$@"; return ;;
    fix-all) shift; codex_fix_all "$@"; return ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --only) [ -n "${2:-}" ] || die_usage "--only needs a repo name"; only="$2"; shift ;;
      --full) full=1 ;;
      --dry-run) dry=1 ;;
      --json) json=1 ;;
      --no-notify) notify=0 ;;
      --scheduled) scheduled=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys codex [--only <repo>] [--full] [--dry-run] [--json] [--no-notify] | open [--json] | last [--json] | fix <n> [--preview] | fix-all | schedule on [HH:MM]|off|status" ;;
    esac
    shift
  done
  if [ "$dry" = 0 ] && ! codex_scan_codex >/dev/null; then
    echo "Codex is not installed. $CODEX_INSTALL" >&2
    # A scheduled run has no terminal: without a notification nobody would learn that it never ran.
    [ "$scheduled" = 0 ] || [ "$notify" = 0 ] || af_notify "Codex bug scan did not run: Codex is not installed (npm i -g @openai/codex, then run codex and sign in)." >/dev/null
    return 3
  fi
  if [ "$scheduled" = 1 ] && declare -F lg_check >/dev/null && [ "$(lg_check 2>/dev/null)" = throttled ]; then
    echo "The Mac is overloaded (load guard): the bug scan waits for its next run."; return 0
  fi
  [ "$dry" = 1 ] || require_write "codex"
  if [ -n "$only" ]; then
    rc=0; r="$(codex_only_path "$only")" || rc=$?
    [ "$rc" != 2 ] || return 1
    [ -z "$r" ] || repos+=("$r")
  else
    while IFS= read -r r; do [ -z "$r" ] || repos+=("$r"); done < <(repos_list)
  fi
  [ ${#repos[@]} -gt 0 ] || die "No repo to scan${only:+ named $only} (the repos of deploys repos: repos.json in the config folder)."
  if [ "$dry" = 0 ]; then
    mkdir -p "$CONFIG_DIR/locks" "$(codex_scan_dir)"
    # Two scans at once would read the same commits twice and overwrite each other's state.
    if ! job_lock "$(codex_scan_lock)"; then
      echo "A bug scan is already running." >&2; [ "$scheduled" = 0 ] || return 0; return 1
    fi
    trap_fn codex_scan_end
    f="$(codex_scan_dir)/$(date +%Y-%m-%d-%H%M%S).json"
  fi
  local par=1 k batch bdir=""
  if [ "$dry" = 0 ]; then par="$(codex_setting parallel)"; par="${par:-1}"; bdir="$(mktemp -d "$(tmp_base)/deploys-codex-b.XXXXXX")"; trap_fn exit_rmrf "$bdir"; fi
  while [ "$i" -lt "${#repos[@]}" ]; do
    # Several at once only while the Mac has room; without a reading of the load, one.
    k=1; [ "$par" = 1 ] || ! declare -F perf_main >/dev/null || [ "$(perf_main status --json 2>/dev/null | jq -r '.level // ""')" != green ] || k="$par"
    batch=("${repos[@]:$i:$k}")
    st="$(codex_scan_state)"; at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"; k=0
    for r in "${batch[@]}"; do [ "${json:-0}" = 1 ] || [ "$dry" = 1 ] || echo "Scanning ${r##*/} ..." >&2; done
    if [ "$dry" = 0 ]; then
      jq -nc --arg r "$(printf '%s\n' "${batch[@]##*/}" | paste -sd, - | sed 's/,/, /g')" --arg at "$at" --argjson d "$i" --argjson t "${#repos[@]}" '{at:$at, repo:$r, done:$d, total:$t}' | atomic_write "$(codex_scan_dir)/progress.json"
    fi
    if [ "${#batch[@]}" -gt 1 ]; then
      for r in "${batch[@]}"; do ( rc=0; codex_scan_one "$r" "$full" 0 "$st" > "$bdir/$k" || rc=$?; echo "$rc" > "$bdir/$k.rc" ) & k=$((k + 1)); done
      wait
    fi
    k=0
    for r in "${batch[@]}"; do
      i=$((i + 1)); rc=0
      if [ "${#batch[@]}" -gt 1 ]; then line="$(cat "$bdir/$k" 2>/dev/null)"; rc="$(cat "$bdir/$k.rc" 2>/dev/null || echo 1)"; k=$((k + 1))
      else line="$(codex_scan_one "$r" "$full" "$dry" "$st")" || rc=$?; fi
      [ "$rc" != 3 ] || { echo "Codex is not installed. $CODEX_INSTALL" >&2; return 3; }
      [ -n "$line" ] || continue
      # When its commits were read, not when the whole scan ended: a fix merged in between settles the finding.
      line="$(jq -c --arg at "$at" '. + {at: $at}' <<<"$line")"
      all="$all$line"$'\n'
      # At the usage limit every other repo would fail as well.
      ! jq -e '.limit == true' >/dev/null <<<"$line" || waiting=$((${#repos[@]} - i))
      if [ "$dry" = 0 ]; then
        codex_scan_result "$all" 0 "$waiting" | atomic_write "$f" || die "the scan could not be saved ($f)"
        if [ "$(jq -r '.status' <<<"$line")" = scanned ]; then
          codex_scan_resolved "$r" "$line"
          codex_scan_state | jq -c --arg r "$r" --arg t "$(jq -r .to <<<"$line")" --arg at "$at" '.[$r] = {sha:$t, at:$at}' | atomic_write "$(codex_scan_state_file)"
        fi
      fi
    done
    ! jq -s -e 'any(.[]; .limit == true)' >/dev/null <<<"$all" || { waiting=$((${#repos[@]} - i)); break; }
  done
  res="$(codex_scan_result "$all" "$dry" "$waiting")"
  if [ "$dry" = 0 ]; then
    rm -f "$(codex_scan_dir)/progress.json"; job_unlock "$(codex_scan_lock)"
    # One notification when something was scanned or failed (a Codex that is not signed in fails every repo).
    if [ "$notify" = 1 ] && jq -e '[.repos[] | select(.status == "scanned" or .status == "error")] | length > 0' >/dev/null <<<"$res"; then
      af_notify "$(jq -r '"Codex bug scan: \(.findings) finding(s)" + ([.repos[] | select((.findings // []) | length > 0) | "\(.repo) \(.findings | length)"]
        | if length == 0 then "" else " (" + join(", ") + ")" end)
        + ([.repos[] | select(.status == "error")] | if length == 0 then "" else ", \(length) error(s): \(.[0].repo): \(.[0].error[0:220])" end)
        + (if (.waiting // 0) > 0 then ", \(.waiting) repo(s) wait" else "" end)
        + ". deploys codex last"' <<<"$res")" >/dev/null
    fi
  fi
  if [ "${json:-0}" = 1 ]; then jq "$CODEX_JQ_NUMBER codex_number" <<<"$res"; else codex_scan_text <<<"$res"; fi
  # `codex fix-all auto on`: what the scheduled scan found is fixed right away.
  if [ "$scheduled" = 1 ] && [ "$dry" = 0 ] && cfa_auto && ! cfa_running; then cfa_start "" 1; fi
}
