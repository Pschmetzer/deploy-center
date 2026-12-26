# shellcheck shell=bash
# lib/prsfix.sh — the pass of `deploys prs run --yes` (lib/prs.sh reads the pull requests, this file acts on them).
#
# For each of your open pull requests, in this order:
#   conflict  the head branch is checked out in a temporary worktree of a cached clone and the base is merged into it
#             (git merge, never a rebase). When git cannot do it alone, a headless `claude -p` resolves the conflicts
#             there (the CLI's own login, not an API key; see sc_claude in deploys) and runs the repo's checks. A normal
#             commit is pushed only when no conflict is left and Claude reports the checks passed. Never a force push.
#   behind    GitHub merges the base into the branch itself (update-branch with the expected head SHA).
#   ready     gh pr merge --merge (squash when the repo allows only that) with --match-head-commit. Never --admin,
#             never with red checks, never in the same pass that pushed to it, at most one per repo and base per pass
#             (the base moved, so what GitHub said about the others is old).
# One attempt per repo#pr:headOid: a new push to the branch is a new attempt. Caps per pass and per 24 hours.
# A pull request whose branch a busy Claude Code session on this Mac has checked out is skipped (it would race its
# pushes): ~/.claude/sessions/*.json and `claude agents --json`, cwd and branch. The pass waits for nothing: when the
# load brake (deploys perf) says memory or swap is tight, it is skipped and the next one tries again.
# Every push and merge goes into the journal. Nothing here deploys: auto-deploy stays as it is.

# shellcheck source=lib/x-joblock.sh
declare -F job_lock >/dev/null || . "${BASH_SOURCE[0]%/*}/x-joblock.sh"
PRS_CACHE="${CONFIG_DIR:-$HOME/.config/deploys}/prs-cache"
# Without lib/prscloud.sh (sourced after this file) nothing goes to the cloud.
declare -F prs_cloud_handover >/dev/null || prs_cloud_handover() { return 1; }
declare -F prs_cloud_where >/dev/null || prs_cloud_where() { echo "with the Claude routine"; }
# Without lib/prstypecheck.sh nothing is held for a preview build.
declare -F prs_tc_gate >/dev/null || { prs_tc_gate() { return 0; }; prs_tc_mark() { :; }; prs_tc_await() { :; }; }
PRS_TIMEOUT="${DEPLOYS_PRS_TIMEOUT:-1800}"

# Seams: the address of a repo (only tests point it elsewhere), git with the gh login, the load brake.
prs_remote_url() {
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_PRS_REMOTE:-}" ]; then echo "$DEPLOYS_PRS_REMOTE/$1.git"
  else echo "https://${GITHUB_WEB_HOST:-github.com}/$1.git"; fi
}
declare -F git_net >/dev/null || . "${BASH_SOURCE[0]%/*}/netbound.sh"   # git with a time limit for fetch, push, clone
prs_git() { git_net -c credential.helper= -c 'credential.helper=!gh auth git-credential' -c core.hooksPath=/dev/null "$@"; }
prs_brake() {  # the reason when memory or swap is tight, else nothing
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_PRS_BRAKE+x}" ]; then printf '%s' "$DEPLOYS_PRS_BRAKE"; return 0; fi
  declare -F perf_snapshot >/dev/null || return 0
  local s; s="$(perf_snapshot 2>/dev/null)" || return 0
  # Only memory and swap count: a busy CPU or other heavy checks slow a pass down but do not freeze the Mac.
  jq -r '[.hold[]? | select(test("swap|pressure|memory|RAM"; "i"))] | if length > 0 then join("; ") else empty end' <<<"$s" 2>/dev/null || true
}
# The paths of a list that the branch itself brings in or changes: one that is the same as on the base came in with
# the base (a big file already on main) and is not checked again.
prs_own_files() {  # <worktree> <base ref> <paths, one per line>
  local f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    git -C "$1" diff --quiet "$2" HEAD -- "$f" 2>/dev/null || printf '%s\n' "$f"
  done <<<"$3"
}
prs_repo_of_url() { printf '%s' "$1" | sed -E 's#\.git/?$##; s#/+$##' | awk -F'[/:]' 'NF >= 2 { print $(NF-1) "/" $NF }'; }

# The branches busy Claude Code sessions on this Mac are on: lines "owner/name<TAB>branch".
# A line "?" means `claude agents` gave no answer: which branches are in use is not known then.
prs_busy() {
  local d f b cwd br url agents="" unknown=""
  d="${DEPLOYS_LOCAL_SESSIONS_DIR:-$HOME/.claude/sessions}"
  b="$(sc_claude_bin)"
  if [ -n "$b" ]; then
    agents="$(perl -e 'alarm shift; exec @ARGV or die' 20 "$b" agents --json </dev/null 2>/dev/null)" \
      && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$agents" || { agents=""; unknown=1; }
  fi
  {
    for f in "$d"/*.json; do
      [ -f "$f" ] || continue
      jq -r 'select((.status // "") as $s | $s != "" and $s != "idle" and $s != "done" and $s != "completed" and $s != "stopped" and $s != "exited")
             | "\(.pid // 0)\t\(.cwd // "")"' "$f" 2>/dev/null \
        | while IFS="$(printf '\t')" read -r pid cwd; do kill -0 "$pid" 2>/dev/null && echo "$cwd"; done
    done
    if [ -n "$agents" ]; then
      printf '%s' "$agents" \
        | jq -r '.[]? | select((.status // "") as $s | $s != "" and $s != "idle" and $s != "done" and $s != "completed" and $s != "stopped" and $s != "exited") | .cwd // empty' 2>/dev/null || true
    fi
  } | sort -u | while IFS= read -r cwd; do
    [ -n "$cwd" ] && [ -d "$cwd" ] || continue
    br="$(git -C "$cwd" symbolic-ref --short -q HEAD 2>/dev/null)" || continue
    url="$(git -C "$cwd" remote get-url origin 2>/dev/null)" || continue
    # owner/name in lower case: a clone's remote may say "acme/webapp" for GitHub's "Acme/WebApp" (branches keep their case)
    printf '%s\t%s\n' "$(prs_repo_of_url "$url" | tr '[:upper:]' '[:lower:]')" "$br"
  done
  [ -z "$unknown" ] || echo '?'
}

# Conflicted files git cannot merge line by line: they hold no markers, so "no markers left" says nothing about them.
prs_binary_conflicts() {  # <work tree> <files, one per line>
  local f stage out=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    for stage in 2 3; do
      git -C "$1" cat-file -e ":$stage:$f" 2>/dev/null || continue
      [ "$(git -C "$1" cat-file -s ":$stage:$f")" != 0 ] || continue
      grep -Iq '' < <(git -C "$1" cat-file blob ":$stage:$f") || { out="$out${out:+ }$f"; break; }
    done
  done <<<"$2"
  printf '%s' "$out"
}

PRS_RUN_STATE=""   # the state while a pass runs: kept in memory, saved after each step
prs_put() { PRS_RUN_STATE="$(jq -c "$@" <<<"$PRS_RUN_STATE")"; printf '%s' "$PRS_RUN_STATE" | prs_state_save; }
# prs_event <kind> <row json> <result> <detail>: remembered (one attempt per key), told in the journal and on stdout.
# Changelogs merge as a union: every branch adds its lines under "Unreleased", and keeping both is the resolution.
# In the clone's own info/attributes, so no repo file changes; GitHub's merge of the result is then clean.
prs_union_attrs() {  # <git dir>
  mkdir -p "$1/info" 2>/dev/null && printf '%s\n' 'CHANGELOG* merge=union' 'CHANGES* merge=union' 'HISTORY* merge=union' > "$1/info/attributes" 2>/dev/null || true
}
prs_nfiles() {  # prs_nfiles <lines>: "1 file", "3 files"
  local n; n="$(printf '%s\n' "$1" | grep -c . || true)"
  if [ "$n" = 1 ]; then echo "1 file"; else echo "$n files"; fi
}

prs_event() {
  local now; now="$(prs_now)"
  prs_put --arg k "$1" --argjson r "$2" --arg res "$3" --arg d "$4" --argjson now "$now" "$PRS_KEEP"'
    .attempts = ((.attempts // {}) + {("\($k):\($r.key)"): {at: $now, result: $res}})
    | .events = (((.events // []) + [{at: $now, kind: $k, repo: $r.repo, pr: $r.pr, key: $r.key, title: $r.title, url: $r.url, result: $res, detail: $d}]) | keep($now))
    | .run.actions += [{kind: $k, repo: $r.repo, pr: $r.pr, key: $r.key, result: $res, detail: $d}]
    | if $k == "merge" and $res == "merged" then .run.merged += ["\($r.repo):\($r.head)"] else . end
    | if $k == "ready" then .readied["\($r.repo)#\($r.pr)"] = $now else . end'
  local res="$3"; [ "$3" != merged ] && [ "$3" != pushed ] || { res="${1}d"; [ "$1" != fix ] || res=fixed; }   # resolved, updated, merged, fixed
  journal_add github "$(jq -r '"\(.repo)#\(.pr)"' <<<"$2")" "$res" "$4" 2>/dev/null || true
  [ "$1" != merge ] || prs_dead_note "$2" "$3" "$4"
  if [ -n "${DEPLOYS_PRS_SPEED:-}" ] && declare -F speed_jlog >/dev/null; then
    speed_jlog "$1" "$(jq -r '.title // "" | .[0:80]' <<<"$2")${4:+ – $4}" "$(jq -r .repo <<<"$2")" "$(jq -r .pr <<<"$2")" "$(jq -r '.url // ""' <<<"$2")" "$3"
  fi
  echo "  $1 $(jq -r '"\(.repo)#\(.pr)"' <<<"$2"): $3${4:+ – $4}"
}
# prs_required_checks <repo> <branch>: the required checks of branch protection and rulesets, one per line.
prs_required_checks() {
  { gh api "repos/$1/branches/$2/protection/required_status_checks" --jq '((.checks // []) | map(.context)) + (.contexts // []) | .[]'
    gh api "repos/$1/rules/branches/$2" --jq '.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context'; } 2>/dev/null </dev/null | LC_ALL=C sort -u
}
# A required check that never runs (GitHub Actions is off, so it never reports) makes the base's policy refuse every
# merge. Only found and shown (deadChecks in the report); taking it out is the user's click (`deploys prs drop-check`),
# never automatic and never --admin.
prs_dead_checks() {  # <repo> <base> <head sha>: the required checks with no run and no status on the head, one per line
  local req have
  req="$(prs_required_checks "$1" "$2")"
  [ -n "$req" ] || return 0
  # Every page (as ci_of): a check on page two is not one that never runs.
  have="$( { gh api --paginate "repos/$1/commits/$3/check-runs?per_page=100" --jq '.check_runs[].name'
             gh api --paginate "repos/$1/commits/$3/status?per_page=100" --jq '.statuses[].context'; } 2>/dev/null </dev/null | LC_ALL=C sort -u)"
  LC_ALL=C comm -23 <(printf '%s\n' "$req") <(printf '%s\n' "$have") | grep -vx 'deploy-center/verify' || true
}
prs_dead_note() {  # <row json> <result> <detail>: remembered per repo and base; a merge into that base clears it
  local repo base names
  repo="$(jq -r .repo <<<"$1")"; base="$(jq -r .base <<<"$1")"
  if [ "$2" = merged ]; then prs_put --arg k "$repo $base" '.deadChecks = ((.deadChecks // {}) | del(.[$k]))'; return 0; fi
  grep -qi 'branch policy prohibits the merge' <<<"$3" || return 0
  names="$(prs_dead_checks "$repo" "$base" "$(jq -r .headOid <<<"$1")")"
  [ -n "$names" ] || return 0
  prs_put --arg r "$repo" --arg b "$base" --arg n "$names" \
    '.deadChecks = ((.deadChecks // {}) + {"\($r) \($b)": {repo: $r, base: $b, checks: ($n | split("\n") | map(select(. != "")))}})'
}
# The user's click: the check out of the branch protection and the repo's rulesets of that branch (an organization's
# ruleset is named, not changed). Prints what it did.
prs_drop_check() {  # <owner/name> <branch> <check>
  local repo="$1" br="$2" c="$3" id n=0
  if gh api "repos/$repo/branches/$br/protection/required_status_checks" 2>/dev/null </dev/null \
       | jq -e --arg c "$c" '[((.checks // []) | map(.context)) + (.contexts // []) | .[] | select(. == $c)] | length > 0' >/dev/null; then
    gh api "repos/$repo/branches/$br/protection/required_status_checks" </dev/null | jq -c --arg c "$c" '{checks: [(.checks // [])[] | select(.context != $c)]}' \
      | gh api -X PATCH "repos/$repo/branches/$br/protection/required_status_checks" --input - >/dev/null || die "$c could not be taken out of the protection of $repo $br"
    n=$((n + 1)); echo "$c is no longer required by the branch protection of $repo $br."
  fi
  for id in $(gh api "repos/$repo/rules/branches/$br" </dev/null 2>/dev/null | jq -r --arg c "$c" '.[] | select(.type == "required_status_checks"
      and any(.parameters.required_status_checks[]; .context == $c)) | if .ruleset_source_type == "Repository" then .ruleset_id else "org:\(.ruleset_source)" end' | sort -u); do
    case "$id" in org:*) echo "$c is required by a ruleset of the organization ${id#org:}: change it there."; continue ;; esac
    gh api "repos/$repo/rulesets/$id" </dev/null | jq -c --arg c "$c" '{rules: [.rules[] | if .type == "required_status_checks"
        then .parameters.required_status_checks |= map(select(.context != $c)) else . end
        | select(.type != "required_status_checks" or (.parameters.required_status_checks | length) > 0)]}' \
      | gh api -X PUT "repos/$repo/rulesets/$id" --input - >/dev/null || die "$c could not be taken out of ruleset $id of $repo"
    n=$((n + 1)); echo "$c is no longer required by ruleset $id of $repo."
  done
  [ "$n" -gt 0 ] || echo "$c is not required on $repo $br (any more)."
  journal_add github "$repo" check-removed "$c on $br" 2>/dev/null || true
  PRS_RUN_STATE="$(prs_state)"; prs_put --arg k "$repo $br" '.deadChecks = ((.deadChecks // {}) | del(.[$k]))'
}
prs_skip() { prs_put --argjson r "$1" --arg w "$2" '.run.skips += [{repo: $r.repo, pr: $r.pr, key: $r.key, why: $w}]'; }
prs_tried() {  # prs_tried <kind> <key> [retry after seconds]: an attempt that counts is there
  jq -e --arg a "$1:$2" --argjson now "$(prs_now)" --argjson after "${3:-0}" \
    '(.attempts // {})[$a] as $x | $x != null and ($after == 0 or $x.result != "failed" or ($now - $x.at) < $after)' <<<"$PRS_RUN_STATE" >/dev/null
}
# The Claude account the CLI is signed in to, and its usage limits. Conflicts and fixes run with whichever account
# that is: after `claude auth login` with another account the next pass goes on. The last probe is kept in
# claude-account.json (its own file, so a running pass does not write over it): email, plan, ok, why, at, and
# limit = the CLI's rate_limit_event (status, rateLimitType, resetsAt, unifiedWindows with utilization 0..1).
PRS_CLAUDE=""
prs_claude_file() { printf '%s' "$CONFIG_DIR/claude-account.json"; }
# prs_claude_auth: {"email", "plan"} of the account signed in now (local, no network), or {}.
prs_claude_auth() {
  if [ -n "${PRS_CLAUDE_EMAIL+x}" ]; then jq -cn --arg e "$PRS_CLAUDE_EMAIL" 'if $e == "" then {} else {email: $e, plan: "max"} end'; return; fi
  local a=""
  [ -z "$(sc_claude_bin 2>/dev/null)" ] || a="$(perl -e 'alarm shift; exec @ARGV or die' 10 "$(sc_claude_bin)" auth status </dev/null 2>/dev/null \
    | jq -c 'if .loggedIn == true then {email: (.email // ""), plan: (.planTier // .subscriptionType // "")} else {} end' 2>/dev/null | tail -1)" || a=""
  case "$a" in "{"*) printf '%s\n' "$a" ;; *) echo '{}' ;; esac
}
prs_claude_email() { prs_claude_auth | jq -r '.email // ""'; }
# prs_claude_probe: asks the CLI for one short answer, saves what it says about the account and its limits, sets
# PRS_CLAUDE to "ok" or the reason it is not available.
prs_claude_probe() {
  local out auth why rec f
  # The CLI ends with 1 when it is at its limit: not a failure here (set -e).
  if [ -n "${PRS_CLAUDE_PROBE:-}" ]; then out="$($PRS_CLAUDE_PROBE 2>&1)" || true
  else
    # A fresh folder of our own, never /tmp: `-p` asks no trust question, and anyone may put hooks into /tmp/.claude.
    local pd; pd="$(mktemp -d)" || pd=""
    out="$([ -n "$pd" ] && cd "$pd" && perl -e 'alarm shift; exec @ARGV or die' 90 "$(sc_claude_bin)" -p "Reply with OK" --model haiku \
      --strict-mcp-config --tools "" --no-session-persistence --output-format stream-json --verbose </dev/null 2>/dev/null)" || true
    [ -z "$pd" ] || rm -rf "$pd"
  fi
  auth="$(prs_claude_auth)"; f="$(prs_claude_file)"
  rec="$(printf '%s\n' "$out" | jq -sc --argjson a "$auth" --argjson now "$(prs_now)" --slurpfile old <(cat "$f" 2>/dev/null || echo '{}') '
    (map(select(type == "object" and has("result"))) | last) as $r
    | (map(select(type == "object" and .type == "rate_limit_event")) | last | .rate_limit_info) as $l
    | ($r != null and $r.is_error != true and ($r.result // "") != "") as $ok
    | {email: ($a.email // ""), plan: ($a.plan // ""), ok: $ok, at: $now,
       why: (if $ok then "" else (($r.result // "") | split("\n")[0] | .[0:160]) end),
       limit: ($l // null), notified: ($old[0].notified // 0)}' 2>/dev/null)"
  [ -n "$rec" ] || rec="$(jq -cn --argjson a "$auth" --argjson now "$(prs_now)" '{email: ($a.email // ""), plan: ($a.plan // ""), ok: false, at: $now, why: "", limit: null, notified: 0}')"
  printf '%s\n' "$rec" > "$f.$$" && mv -f "$f.$$" "$f"
  # Weekly use per account, for the list of saved accounts (lib/claudeprofiles.sh).
  local u="$CONFIG_DIR/claude-usage.json"
  { cat "$u" 2>/dev/null || echo '{}'; } | jq -c --argjson r "$rec" '
    (($r.limit.status // "") == "rejected" or ($r.ok == false and ($r.why | test("limit"; "i")))) as $full
    | if ($r.email // "") == "" or ($r.limit == null and ($full | not)) then . else
      .[$r.email] = ((.[$r.email] // {}) + {at: $r.at, blockedUntil: (if $full then ($r.limit.resetsAt // ($r.at + 3600)) else null end)}
        + (if $r.limit == null then {} else {week: ($r.limit.unifiedWindows.seven_day.utilization // $r.limit.utilization // null),
             resetsAt: ($r.limit.unifiedWindows.seven_day.resetsAt // $r.limit.resetsAt // null)} end)) end' 2>/dev/null \
    > "$u.$$" && mv -f "$u.$$" "$u" || rm -f "$u.$$"
  if [ "$(jq -r .ok <<<"$rec")" = true ]; then PRS_CLAUDE=ok
  else why="$(jq -r '.why' <<<"$rec")"; PRS_CLAUDE="Claude is not available: ${why:-no answer (signed out?)}"; fi
}
# prs_claude_down_text <PRS_CLAUDE>: the notification in one language (German when disk_de says so), with the real
# reason: at its limit, signed out, or no answer.
prs_claude_down_text() {
  local why="${1#Claude is not available: }" kind=none
  case "$why" in *"no answer"*) kind=none ;; *[Ll]imit*) kind=limit ;; *[Ss]igned\ out*|*[Ll]ogin*|*[Ll]ogged\ in*|*[Ll]og\ in*|*[Aa]uth*|*[Ss]ign\ in*) kind=out ;; esac
  if declare -F disk_de >/dev/null && disk_de; then
    case "$kind" in
      limit) echo "Claude im Limit: Konflikte warten. In Deploy Center unten auf das Konto klicken und mit einem anderen anmelden." ;;
      out) echo "Claude ist abgemeldet: Konflikte warten. In Deploy Center unten auf das Konto klicken und anmelden." ;;
      *) echo "Claude antwortet nicht: Konflikte warten. In Deploy Center unten auf das Konto klicken." ;;
    esac
  else
    case "$kind" in
      limit) echo "Claude is at its limit. Conflicts wait. Click your account in Deploy Center to sign in to another one." ;;
      out) echo "Claude is signed out. Conflicts wait. Click your account in Deploy Center to sign in." ;;
      *) echo "Claude gave no answer. Conflicts wait. Click your account in Deploy Center to check it." ;;
    esac
  fi
}
# prs_claude_down: true (and the reason in PRS_CLAUDE) when the CLI does not answer: signed out or at its limit.
# Asked once per pass and in this shell (not in $(...)), so a pass without Claude skips its resolves and fixes
# instead of counting them as failed. A notification says so, at most every 6 hours.
prs_claude_down() {
  if [ -z "$PRS_CLAUDE" ]; then
    prs_claude_probe
    # With `prs claude auto` on, an account at its limit is left for one with room, and asked again.
    if [ "$PRS_CLAUDE" != ok ] && declare -F cp_auto_on >/dev/null && cp_auto_on; then
      cp_switch; [ -z "$CP_SWITCHED" ] || prs_claude_probe
    fi
    local f now; f="$(prs_claude_file)"; now="$(prs_now)"
    if [ "$PRS_CLAUDE" != ok ] && ! jq -e --argjson now "$now" '(.notified // 0) > $now - 21600' "$f" >/dev/null 2>&1; then
      jq -c --argjson now "$now" '.notified = $now' "$f" > "$f.$$" && mv -f "$f.$$" "$f"
      af_notify "$(prs_claude_down_text "$PRS_CLAUDE")" >/dev/null
    fi
  fi
  [ "$PRS_CLAUDE" != ok ]
}
# prs_claude_info: the account now, with the last probe's limits when it was the same account.
# prs_claude_auth_kept: the same, asked at most once a minute: every `prs --json` of the app asked the CLI again (up to
# 10 s). Kept per account folder, so `prs claude use` shows at once.
prs_claude_auth_kept() {
  local f="$CONFIG_DIR/claude-auth-kept.json" now a k="${CLAUDE_CONFIG_DIR:-}"
  [ -z "${PRS_CLAUDE_EMAIL+x}" ] || { prs_claude_auth; return; }
  now="$(prs_now)"
  a="$(jq -ce --arg k "$k" --argjson now "$now" 'select(.dir == $k and .at > $now - 60 and .at <= $now) | .auth' "$f" 2>/dev/null)" && { printf '%s\n' "$a"; return 0; }
  a="$(prs_claude_auth)"
  [ "$a" = '{}' ] || jq -nc --arg k "$k" --argjson now "$now" --argjson a "$a" '{dir:$k, at:$now, auth:$a}' | atomic_write "$f" 2>/dev/null || true
  printf '%s\n' "$a"
}
prs_claude_info() {
  local auth; auth="$(prs_claude_auth_kept)"
  jq -c --argjson a "$auth" -n --slurpfile f <(cat "$(prs_claude_file)" 2>/dev/null || echo '{}') '
    ($f[0] // {}) as $p | ($a.email // "") as $e | ($e != "" and $p.email == $e) as $same
    | {email: $e, plan: ($a.plan // ""), signedIn: ($e != ""), down: ($same and $p.ok == false),
       why: (if $same then ($p.why // "") else "" end), checkedAt: (if $same then $p.at else null end),
       limit: (if $same then $p.limit else null end)}'
}
prs_day_count() { jq --argjson now "$(prs_now)" '[.events[]? | select(.at >= $now - 86400 and (.kind == "resolve" or .kind == "update"))] | length' <<<"$PRS_RUN_STATE"; }

prs_prompt() {  # prs_prompt <base> <head> <files>
  cat <<PROMPT
You are in a git worktree of the branch "$2". The branch "$1" was just merged into it and git stopped with merge
conflicts in these files:
$3

1. Resolve every conflict: remove all conflict markers (<<<<<<<, |||||||, =======, >>>>>>>) and keep the intent of both sides.
   Between ||||||| and ======= stands the common base, never part of the result: a line that is in the base and
   missing on one side was deleted there, and stays deleted, also in a list or a changelog.
   Where both sides changed the same thing, combine them; do not simply take one side. Never keep a line twice: an
   import, a declaration (function, const, class, type) or a JSX attribute that both sides added must appear once. Do not touch other files unless
   the merge needs it to build.
   Read as little as the conflict needs: find the markers with Grep (^<<<<<<<|^[|]{7}|^=======|^>>>>>>>, with line numbers) and
   read only the lines around them, not whole files. Never read a lockfile, a generated or minified file or
   node_modules as a whole, and do not read a file or a range twice.
2. Do not run git commands that change history or the index (no commit, add, merge, rebase, reset, checkout, push).
3. Do not install dependencies and do not run builds or tests: resolve the conflicts so the code reads and compiles
   correctly, and stop. Errors are fixed after the merge.
4. End your answer with exactly one line: "RESULT: PASS" when no conflict is left, or "RESULT: FAIL <short reason>"
   otherwise. Never paste tokens or environment values.
PROMPT
}

PRS_R="" PRS_D=""   # the result of prs_resolve: pushed|failed, or moved (no attempt: tried again in the next pass), and a detail
# prs_dups <worktree> <files>: what a resolve left twice in JS/TS files: the same import line, a name imported twice
# from anywhere, or a top-level function/const/class/type declared twice (overloads and interfaces are fine). One line per finding; nothing = clean.
prs_dups() {
  local wt="$1" f
  while IFS= read -r f; do
    case "$f" in *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs|*.mts|*.cts) ;; *) continue ;; esac
    [ -f "$wt/$f" ] || continue
    awk -v F="$f" '
      /^import[ \t].*[\047"]/ { if (seen[$0]++) print F ": import twice: " $0 }
      /^import[ \t]*(type[ \t]+)?\{/ {
        line = $0; sub(/^[^{]*\{/, "", line); sub(/\}.*$/, "", line); n = split(line, parts, ",")
        for (i = 1; i <= n; i++) { nm = parts[i]; gsub(/^[ \t]*(type[ \t]+)?/, "", nm); sub(/^.*[ \t]as[ \t]+/, "", nm); sub(/[ \t].*$/, "", nm)
          if (nm != "" && imp[nm]++ == 1) print F ": " nm " imported twice" } }
      /^export[ \t]+(default[ \t]+)?(async[ \t]+)?(function\*?|const|let|class|interface|type|enum)[ \t]/ || /^(async[ \t]+)?(function\*?|const|let|class|interface|type|enum)[ \t]/ {
        line = $0; sub(/^export[ \t]+(default[ \t]+)?/, "", line); sub(/^async[ \t]+/, "", line)
        sub(/^(function\*?|const|let|class|interface|type|enum)[ \t]+/, "", line); nm = line; sub(/[^A-Za-z0-9_$].*$/, "", nm)
        if ($0 ~ /^(export[ \t]+)?(default[ \t]+)?(async[ \t]+)?function/ && $0 ~ /;[ \t]*$/) next   # an overload signature
        if ($0 ~ /^(export[ \t]+)?interface[ \t]/) next                                          # interfaces merge
        if (nm != "" && decl[nm]++ == 1) print F ": " nm " declared twice" }
    ' "$wt/$f"
  done <<<"$2"
}
# prs_dups_new <worktree> <cache> <base> <head> <files>: what prs_dups finds in the merge that neither side had before.
prs_dups_new() {
  local wt="$1" cache="$2" base="$3" head="$4" files="$5" side d f before
  before="$(mktemp -d)"
  for side in "refs/remotes/origin/$base" "refs/remotes/origin/$head"; do
    d="$before/${side##*/}"; mkdir -p "$d"
    while IFS= read -r f; do [ -n "$f" ] || continue; mkdir -p "$d/$(dirname "$f")"
      git -C "$cache" show "$side:$f" > "$d/$f" 2>/dev/null || rm -f "$d/$f"; done <<<"$files"
    prs_dups "$d" "$files"
  done | sort -u > "$before/had"
  prs_dups "$wt" "$files" | sort -u | comm -23 - "$before/had"
  rm -rf "$before"
}
# prs_step <text>: what the running conflict does now, for the live status (deploys speed status, the app's live window).
prs_step() { prs_put --arg s "$1" --argjson now "$(prs_now)" 'if .running != null then .running.step = $s | .running.stepAt = $now else . end'; }
# prs_clone_bg <owner/name> <cache>: starts the bare clone detached (its own session, so launchd ending the job does not
# end it) into a temporary folder that is moved into place when done; a clone that is already running is left alone.
# Prints since when it runs (HH:MM).
# prs_cloning <cache>: a background clone for it is running.
# A mark older than the longest clone does not count: after a restart the number can be another program's.
prs_cloning() {
  local pid at max="${DEPLOYS_GIT_CLONE_SECS:-14400}"; [ "$max" -gt 0 ] 2>/dev/null || max=86400
  [ -f "$1.cloning" ] && read -r pid at < "$1.cloning" 2>/dev/null && [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ $(( $(date +%s) - ${at:-0} )) -le $((max + 60)) ]
}
prs_clone_bg() {
  local repo="$1" cache="$2" mark="$2.cloning" pid at
  if [ -f "$mark" ]; then
    read -r pid at < "$mark" 2>/dev/null || true
    if prs_cloning "$cache"; then date -r "${at:-0}" +%H:%M 2>/dev/null || date -d "@${at:-0}" +%H:%M; return; fi
    rm -f "$mark"
  fi
  rm -rf "$cache.tmp"
  # The clone runs in a shell of its own that knows prs_git and its time limit.
  perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/bash -c "$(declare -f limit_run with_timeout git_net prs_git)"'
    prs_git clone -q --bare "$1" "$2.tmp" \
      && mv "$2.tmp" "$2" || rm -rf "$2.tmp"
    rm -f "$2.cloning"' _ "$(prs_remote_url "$repo")" "$cache" </dev/null >/dev/null 2>&1 &
  echo "$! $(date +%s)" > "$mark"
  date +%H:%M
}
prs_cache_lock() { declare -F sc_repo_lock >/dev/null && sc_repo_lock "prscache-$1" || true; }
prs_cache_unlock() { declare -F sc_repo_unlock >/dev/null && sc_repo_unlock "prscache-$1" || true; }
prs_resolve() {  # prs_resolve <row json>
  local repo base head oid slug cache tmp wt files f bad report sha how dups
  repo="$(jq -r .repo <<<"$1")"; base="$(jq -r .base <<<"$1")"; head="$(jq -r .head <<<"$1")"; oid="$(jq -r .headOid <<<"$1")"
  slug="$(sc_slug "$repo")"; cache="$PRS_CACHE/$slug.git"; PRS_R=failed; PRS_D=""; PRS_SHA=""
  mkdir -p "$PRS_CACHE"
  # Shards of one repo share this clone: clone, fetch and worktree add/remove one at a time (git's own lock files).
  prs_cache_lock "$repo"
  # A full clone: a partial one (blob:none) fetches file contents later by id, and GitHub refuses that for objects no
  # longer on a branch ("not our ref"), so the merge failed. Old partial clones are replaced.
  if [ -d "$cache" ] && [ "$(git -C "$cache" config --get remote.origin.promisor 2>/dev/null)" = true ]; then rm -rf "$cache"; fi
  if [ ! -d "$cache" ]; then
    # The first clone runs on its own in the background: a big repo takes hours, and a worker waiting for it held up
    # the whole round (xargs waits for every job), so no other repo was merged meanwhile. The pull request waits for
    # the next pass; every other repo goes on.
    # A small repo is there within seconds and the pass goes on as before (DEPLOYS_PRS_CLONE_WAIT seconds, 120).
    local since i=0 wait="${DEPLOYS_PRS_CLONE_WAIT:-120}"; prs_step "cloning"; since="$(prs_clone_bg "$repo" "$cache")"
    while [ ! -d "$cache" ] && prs_cloning "$cache" && [ "$i" -lt "$wait" ]; do sleep 1; i=$((i + 1)); done
    if [ ! -d "$cache" ]; then
      prs_cache_unlock "$repo"; PRS_R=moved
      if prs_cloning "$cache"; then PRS_D="local copy of $repo is being prepared in the background (since $since); this pull request follows once it is there"
      else PRS_D="could not clone $repo"; fi
      return
    fi
  fi
  prs_step "fetching"
  prs_git -C "$cache" fetch -q --no-tags origin "+refs/heads/$base:refs/remotes/origin/$base" "+refs/heads/$head:refs/remotes/origin/$head" </dev/null >/dev/null 2>&1 \
    || { prs_cache_unlock "$repo"; PRS_R=moved; PRS_D="could not fetch $base and $head"; return; }
  if [ "$(git -C "$cache" rev-parse "refs/remotes/origin/$head" 2>/dev/null)" != "$oid" ]; then prs_cache_unlock "$repo"; PRS_R=moved; PRS_D="the branch moved since GitHub was read"; return; fi
  # A stopped run leaves its folder behind: those older than 6 hours go first (and their worktree entries).
  find "${TMPDIR:-/tmp}" -mindepth 1 -maxdepth 1 -type d -name 'deploys-prs.*' -mmin +360 -exec rm -rf {} + 2>/dev/null || true
  git -C "$cache" worktree prune 2>/dev/null || true
  tmp="$(mktemp -d "$(tmp_base)/deploys-prs.XXXXXX")"; wt="$tmp/wt"
  git -C "$cache" worktree add -q --detach "$wt" "refs/remotes/origin/$head" </dev/null >/dev/null 2>&1 || { rm -rf "$tmp"; prs_cache_unlock "$repo"; PRS_D="could not check out $head"; return; }
  prs_cache_unlock "$repo"
  prs_union_attrs "$cache"
  local ident=()
  [ -n "$(git -C "$wt" config user.email 2>/dev/null)" ] || ident=(-c user.name="Deploy Center" -c user.email="deploy-center@users.noreply.github.com")
  how="clean merge"
  # A repo with a local check: Claude may run it, and it is run again here before anything is pushed.
  local cfg="" run="" out why
  if declare -F prscheck_claude >/dev/null; then
    cfg="$(prs_conf | jq -c --arg r "$repo" '[(.localCheck // {}) | to_entries[] | select(.key | ascii_downcase == ($r | ascii_downcase)) | .value][0] // empty')"; [ -z "$cfg" ] || run="$(jq -r .run <<<"$cfg")"
  fi
  prs_step "merging"
  # diff3: the markers show the common base too, else a line one side deleted looks like one the other side added.
  if ! out="$(prs_git ${ident[@]+"${ident[@]}"} -c merge.conflictStyle=diff3 -C "$wt" merge -q --no-ff --no-edit -m "Merge $base into $head (deploys prs)" "refs/remotes/origin/$base" </dev/null 2>&1)"; then
    files="$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null)"
    if [ -z "$files" ] && grep -qE 'not our ref|promisor|unable to read|missing (blob|tree)' <<<"$out"; then
      PRS_R=moved; PRS_D="the local clone was incomplete; cloned again next pass"
      # The clone goes under its lock: another shard of this repo may be fetching or adding a worktree.
      prs_cache_lock "$repo"; git -C "$cache" worktree remove --force "$wt" >/dev/null 2>&1; rm -rf "$cache"; prs_cache_unlock "$repo"; rm -rf "$tmp"; return
    elif [ -z "$files" ]; then PRS_D="git merge failed without conflicts: $({ grep -m1 -E '^(error|fatal):' <<<"$out" || tail -1 <<<"$out"; } | cut -c1-120)"
    # Only a merge train gets here with autoResolve off: the conflict waits for the next pass (or the Claude routine).
    elif ! prs_conf | jq -e '.autoResolve' >/dev/null; then
      PRS_R=moved; PRS_D="conflicts with $base and resolving on the Mac is off (autoResolve)"
      prs_cache_lock "$repo"; git -C "$cache" worktree remove --force "$wt" >/dev/null 2>&1; prs_cache_unlock "$repo"; rm -rf "$tmp"; return
    elif bin="$(prs_binary_conflicts "$wt" "$files")" && [ -n "$bin" ]; then PRS_D="binary conflict in $bin: a person has to pick the version"
    elif [ -z "$(sc_claude_bin)" ]; then PRS_D="conflicts in $(prs_nfiles "$files") and the Claude Code CLI is not installed"
    # Asked only now, when Claude is needed: a conflict git merged by itself (CHANGELOG union) goes on without it.
    elif prs_claude_down; then
      PRS_R=claudedown; PRS_D="$PRS_CLAUDE"
      prs_cache_lock "$repo"; git -C "$cache" worktree remove --force "$wt" >/dev/null 2>&1; prs_cache_unlock "$repo"; rm -rf "$tmp"; return
    else
      prs_put --argjson n "$(wc -l <<<"$files" | tr -d ' ')" 'if .running != null then .running.files = $n else . end'
      prs_step "Claude resolves $(prs_nfiles "$files")"
      if [ -n "$cfg" ]; then
        prscheck_deps "$PRSCHECK_DIR/$slug" "$wt"
      fi
      local had; had="$(git -C "$wt" ls-files --others --exclude-standard 2>/dev/null)"
      if [ -n "$cfg" ]; then
        report="$(prscheck_claude "$wt" "$(prs_prompt "$base" "$head" "$files")
The check that has to pass before the merge: $run (run its parts one at a time, exactly as written)." "$run" </dev/null 2>/dev/null)" || report=""
      else local pm; pm="$(prs_conf | jq -r '.model // ""')"
        report="$(SCAN_MODEL="${pm:-$(claude_model conflicts "${DEPLOYS_SCAN_MODEL:-sonnet}")}" SCAN_TIMEOUT="$PRS_TIMEOUT" sc_claude "$wt" "$(prs_prompt "$base" "$head" "$files")" </dev/null 2>/dev/null)" || report=""; fi
      bad=""
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        if [ -f "$wt/$f" ] && grep -qE '^(<<<<<<<|[|]{7}|>>>>>>>)( |$)' "$wt/$f"; then bad="$bad $f"; else git -C "$wt" add -A -- "$f" 2>/dev/null || bad="$bad $f"; fi
      done <<<"$files"
      # Tracked files only: notes, logs or a .env Claude left behind stay out of the merge commit. New files are
      # removed, so the check runs on what is pushed (they sit in a throwaway worktree).
      git -C "$wt" add -u 2>/dev/null || true
      git -C "$wt" ls-files --others --exclude-standard 2>/dev/null | while IFS= read -r f; do
        grep -qxF -- "$f" <<<"$had" || rm -f -- "$wt/$f"
      done
      if [ -z "$report" ]; then
        # No answer: signed out or at the limit mid-pass. Not an attempt; the next conflict asks the CLI again first.
        PRS_R=moved; PRS_D="Claude gave no answer (signed out or at its limit?): waits"; PRS_CLAUDE=""
        prs_cache_lock "$repo"; git -C "$cache" worktree remove --force "$wt" >/dev/null 2>&1; prs_cache_unlock "$repo"; rm -rf "$tmp"; return
      elif [ -n "$bad" ]; then PRS_D="conflict markers left in$bad"
      elif [[ "$(grep -E '^RESULT:' <<<"$report" | tail -n 1)" == "RESULT: FAIL"* ]]; then PRS_D="Claude reported: $(grep -E '^RESULT:' <<<"$report" | tail -n 1 | cut -c1-160)"
      elif dups="$(prs_dups_new "$wt" "$cache" "$base" "$head" "$files")" && [ -n "$dups" ]; then PRS_D="left twice after the merge: $(printf '%s\n' "$dups" | head -3 | paste -sd ';' - | cut -c1-200)"
      elif [ -n "$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null)" ]; then PRS_D="files are still unmerged"
      elif ! prs_git ${ident[@]+"${ident[@]}"} -C "$wt" commit -q --no-edit </dev/null >/dev/null 2>&1; then PRS_D="the merge commit failed"
      elif [ -n "$cfg" ] && ! why="$(prscheck_verified "$wt" "$cfg" "$(prs_own_files "$wt" "refs/remotes/origin/$base" "$files")")"; then PRS_D="not pushed: $why"
      else how="conflicts in $(prs_nfiles "$files") resolved by Claude"; fi
    fi
    [ "$how" != "clean merge" ] || [ -z "$PRS_D" ] || { prs_cache_lock "$repo"; git -C "$cache" worktree remove --force "$wt" >/dev/null 2>&1; prs_cache_unlock "$repo"; rm -rf "$tmp"; return; }
  fi
  sha="$(git -C "$wt" rev-parse HEAD)"
  # The base was in the branch already (a merge train asks before every merge): nothing to push.
  if [ "$sha" = "$oid" ]; then
    PRS_R=current; PRS_SHA="$oid"; PRS_D="$base is in $head already"
    prs_cache_lock "$repo"; git -C "$cache" worktree remove --force "$wt" >/dev/null 2>&1; prs_cache_unlock "$repo" || true; rm -rf "$tmp"; return
  fi
  # A normal push: when someone pushed in the meantime it is refused, and the next pass tries the new head.
  # A second try after a moment: a resolve by Claude is not thrown away for one network error.
  if prs_git -C "$wt" push -q origin "HEAD:refs/heads/$head" </dev/null >/dev/null 2>&1 \
     || { sleep 10; prs_git -C "$wt" push -q origin "HEAD:refs/heads/$head" </dev/null >/dev/null 2>&1; }; then PRS_R=pushed; PRS_SHA="$sha"; PRS_D="merged $base into $head ($how), pushed ${sha:0:7}"
    # A resolved conflict is built as a preview before it is merged (a repo with a local check was just checked).
    [ "$how" = "clean merge" ] || [ -n "$cfg" ] || prs_tc_mark "$1" "$sha"
  else PRS_D="the push was refused (the branch moved?)"; fi
  prs_cache_lock "$repo"; git -C "$cache" worktree remove --force "$wt" >/dev/null 2>&1; prs_cache_unlock "$repo" || true; rm -rf "$tmp"
}

# A stacked pull request whose base was merged earlier in this pass is skipped (0): merged now, its code would never reach
# the default branch. Stacks merged into a base that is still open are wanted.
prs_base_gone() {  # <row json>
  jq -e --argjson r "$1" '$r.stack == true and any(.run.merged[]?; . == "\($r.repo):\($r.base)")' >/dev/null <<<"$PRS_RUN_STATE" || return 1
  prs_skip "$1" "$(jq -r '"its base \(.base) was merged in this pass: change the base to \(.defaultBranch)"' <<<"$1")"
}

prs_merge_method() { jq -r 'if (.methods | index("merge")) then "merge" elif (.methods | index("squash")) then "squash" else "" end' <<<"$1"; }

# Merges the checked head of a pull request: prints the method used, or what gh said (1). A base that wants a linear
# history refuses the merge commit; a squash is taken then, when the repo allows it.
prs_gh_merge() {  # <row json> <repo>
  local m out pr oid; m="$(prs_merge_method "$1")"; pr="$(jq -r .pr <<<"$1")"; oid="$(jq -r .headOid <<<"$1")"
  local rc=0; out="$(gh pr merge "$pr" --repo "$2" "--$m" --match-head-commit "$oid" </dev/null 2>&1)" || rc=$?
  [ "$rc" != 0 ] || { echo "$m"; return 0; }
  # No answer in time or a dropped connection: the merge may have gone through, so GitHub is asked before it counts as
  # refused. If it did not, the answer starts with "network: ": no attempt, the next pass tries again.
  local net=0
  if [ "$rc" = 124 ]; then net=1; else case "$out" in *"connection reset"*|*"read tcp"*|*"i/o timeout"*|*"timed out"*|*"context deadline exceeded"*|*"unexpected EOF"*|*"HTTP 502"*|*"HTTP 503"*|*"HTTP 504"*|*"Bad Gateway"*|*"Service Unavailable"*|*"could not resolve"*|*"connection refused"*) net=1 ;; esac; fi
  if [ "$net" = 1 ]; then
    if [ "$(gh api "repos/$2/pulls/$pr" --jq .merged </dev/null 2>/dev/null)" = true ]; then echo "$m"; return 0; fi
    printf 'network: %s' "$out"; return 1
  fi
  case "$out" in
    *[Ll]"inear history"*|*"erge commits are not allowed"*|*"must not contain merge commits"*)
      if [ "$m" = merge ] && jq -e '.methods | index("squash")' >/dev/null <<<"$1"; then
        if out="$(gh pr merge "$pr" --repo "$2" --squash --match-head-commit "$oid" </dev/null 2>&1)"; then echo squash; return 0; fi
      fi ;;
  esac
  # Part of a native GitHub stack: only GitHub's own merge takes it. Said so, with no new tries (see prs_stack_refused).
  case "$out" in *"part of a stack"*|*"in a stack"*|*"stacked pull request"*) printf 'stack: part of a stack, merge it in GitHub: %s' "$out"; return 1 ;; esac
  printf '%s' "$out"; return 1
}

# A merge train (prs set train on, the default): several pull requests of one base merged one after the other in a pass.
# Before each merge the base is merged into the branch (a merge commit, never a rebase or a force push; conflicts as
# in any resolve), then the pull request is merged at exactly that commit. GitHub may take a moment to see the push:
# the merge is asked again a few times (DEPLOYS_PRS_TRAIN_WAIT seconds apart, default 5).
prs_train_merge() {  # <row json> <repo> <sha>: merges the row at <sha>; 0 when merged
  local row out i=0 tries="${DEPLOYS_PRS_TRAIN_TRIES:-4}" wait="${DEPLOYS_PRS_TRAIN_WAIT:-5}"
  row="$(jq -c --arg s "$3" '.headOid = $s' <<<"$1")"
  while :; do
    if out="$(prs_gh_merge "$row" "$2")"; then
      prs_event merge "$1" merged "merged into $(jq -r .base <<<"$1") at ${3:0:7} ($out, merge train)"; return 0
    fi
    i=$((i + 1)); [ "$i" -lt "$tries" ] || break
    sleep "$wait"
  done
  if [ "${out#network: }" != "$out" ]; then prs_skip "$1" "GitHub did not answer the merge (network); the next pass tries again"; return 1; fi
  prs_event merge "$1" failed "gh pr merge: $(printf '%s' "$out" | head -1 | cut -c1-160) (merge train)"; return 1
}
# prs_train_prepare <row json> <repo>: the base merged into the branch (pushed when it changed); the head to merge is
# PRS_SHA, or it fails with PRS_R/PRS_D saying why. Not in $( ): it writes the run state (PRS_RUN_STATE).
prs_train_prepare() {
  PRS_USAGE_REPO="$2" prs_resolve "$1"
  case "$PRS_R" in
    current) return 0 ;;
    pushed) prs_event resolve "$1" pushed "$PRS_D (merge train)"; return 0 ;;
    *) return 1 ;;
  esac
}

# prs_scope <report> <only> <shard>: the rows this pass takes of GitHub's answer.
prs_scope() {
  local full="$1" only="$2" shard="$3" report
  # "last" (prs set last <regex>): those pull requests wait while anything else across all repos is still to do.
  full="$(jq -c --arg re "$(prs_conf | jq -r '.last // ""')" '
    if $re == "" or (.prs | type) != "array" then . else
      def lastone: ((.title // "") | test($re; "i")) or ((.head // "") | test($re; "i"));
      ([.prs[] | select((.state == "ready" or .state == "behind" or .state == "conflict" or .state == "queued") and (lastone | not))] | length) as $other
      | if $other > 0 then .prs |= map(select(lastone | not)) else . end end' <<<"$full" 2>/dev/null || printf '%s' "$full")"
  report="$full"
  [ -z "$only" ] || report="$(jq -c --arg r "$only" '.prs |= map(select(.repo == $r)) | .conflicts |= map(select(.repo == $r))' <<<"$report")"
  # Shard k/n of a repo: its k-th share of the conflicts; the other rows (merges, updates) only in shard 0.
  if [ -n "$shard" ]; then
    report="$(jq -c --argjson k "${shard%/*}" --argjson n "${shard#*/}" '
      ([.prs[] | select(.state == "conflict") | .key]) as $c
      | .prs |= map(select(if .state == "conflict" then (.key as $x | ($c | index($x)) % $n == $k) else $k == 0 end))' <<<"$report")"
  fi
  printf '%s\n' "$report"
}

# A pull request that waits for something which may end during this pass: noted once, and looked at again. Part of prs_run.
prs_hold() {  # <row json> <why>
  case " $held " in *" $key "*) ;; *) prs_skip "$1" "$2"; held="$held $key" ;; esac
  seen="${seen% "$key"}"
}

# Merges every ready pull request of $report this pass has not looked at yet. Part of prs_run: it reads and writes that
# function's variables (bash scopes them dynamically).
prs_merge_ready() {
  local row key repo pr why m
  while IFS= read -r row <&3; do
    key="$(jq -r .key <<<"$row")"; repo="$(jq -r .repo <<<"$row")"; pr="$(jq -r .pr <<<"$row")"
    case " $seen " in *" $key "*) continue ;; esac
    # Pushed by this pass, and GitHub has not registered the new commit's checks yet: a later look takes it.
    case " $unchecked " in *" $repo#$pr "*) [ "$(jq -r .ci <<<"$row")" != null ] || continue ;; esac
    seen="$seen $key"
    if [ -z "$dry" ] && ! jq -e '.autoMerge' <<<"$conf" >/dev/null; then prs_skip "$row" "autoMerge is off"; continue; fi
    case " $pushed " in *" $key "*) continue ;; esac
    [ -n "$speed" ] || [ "$train" = 1 ] || case " $bases " in *" $repo:$(jq -r .base <<<"$row") "*) prs_skip "$row" "another pull request was merged into $(jq -r .base <<<"$row") in this pass"; continue ;; esac
    if printf '%s\n' "$busy" | grep -qxF "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')$(printf '\t')$(jq -r .head <<<"$row")"; then prs_skip "$row" "a Claude Code session on this Mac is working on this branch"; continue; fi
    if prs_base_gone "$row"; then continue; fi
    if prs_tried merge "$key" "$([ -n "$speed" ] && echo 120 || echo 21600)"; then prs_skip "$row" "tried once at this commit"; continue; fi
    if [ "$perMerge" -gt 0 ] && [ "$merges" -ge "$perMerge" ]; then prs_skip "$row" "cap of $perMerge merges per pass reached"; continue; fi
    m="$(prs_merge_method "$row")"
    if [ -z "$m" ]; then prs_skip "$row" "the repo allows neither merge commits nor squash"; continue; fi
    [ "$train" = 0 ] || case " $waiting " in *" $repo:$(jq -r .base <<<"$row") "*) prs_hold "$row" "another branch into $(jq -r .base <<<"$row") waits for its checks"; continue ;; esac
    if ! prs_tc_gate "$row" "$dry"; then prs_hold "$row" "$PRS_TC_WHY"; continue; fi
    case " $held " in *" $key "*) prs_put --arg k "$key" '.run.skips |= map(select(.key != $k))' ;; esac
    merges=$((merges + 1)); bases="$bases $repo:$(jq -r .base <<<"$row")"
    if [ -n "$dry" ]; then prs_put --argjson r "$row" '.run.actions += [{kind: "merge", repo: $r.repo, pr: $r.pr, key: $r.key, result: "would", detail: ""}]'
      echo "  would merge $repo#$pr"; continue; fi
    if [ "$train" = 1 ]; then
      # the base into the branch first; a branch that moved or a conflict that could not be resolved waits
      prs_put --argjson r "$row" --argjson now "$(prs_now)" '.running = {key: $r.key, repo: $r.repo, pr: $r.pr, at: $now}'
      if prs_train_prepare "$row" "$repo"; then prs_put '.running = null'
        # A pushed commit CI has not seen waits for its checks (not with ignoreChecks, not in a repo without CI).
        if [ "$PRS_R" = pushed ] && jq -e --argjson r "$row" '(.ignoreChecks | not) and $r.ci != null' <<<"$conf" >/dev/null; then
          prs_skip "$row" "$(jq -r .base <<<"$row") merged into the branch and pushed; its checks run first"
          waiting="$waiting $repo:$(jq -r .base <<<"$row")"; merges=$((merges - 1))
          waitfor="$waitfor $repo#$pr|$repo:$(jq -r .base <<<"$row")"; unchecked="$unchecked $repo#$pr"
        # The base may have conflicted only now: built first, then merged by a later pass.
        elif prs_tc_gate "$(jq -c --arg s "$PRS_SHA" '.headOid = $s' <<<"$row")"; then prs_train_merge "$row" "$repo" "$PRS_SHA" || true
        else prs_skip "$row" "$PRS_TC_WHY"; merges=$((merges - 1)); fi
      else prs_put '.running = null'
        if [ "$PRS_R" = moved ] || [ "$PRS_R" = claudedown ]; then prs_skip "$row" "$PRS_D"; merges=$((merges - 1))
        else prs_event resolve "$row" failed "$PRS_D (merge train)"; fi
      fi
      continue
    fi
    if why="$(prs_gh_merge "$row" "$repo")"; then m="$why"
      prs_event merge "$row" merged "merged into $(jq -r .base <<<"$row") ($m)"
    elif [ "${why#network: }" != "$why" ]; then prs_skip "$row" "GitHub did not answer the merge (network); the next pass tries again"
    else prs_event merge "$row" failed "gh pr merge: $(printf '%s' "$why" | head -1 | cut -c1-160)"; fi
  done 3< <(jq -c '.prs[] | select(.state == "ready")' <<<"$report")
}

# Between two conflicts: the list is read again and what became ready meanwhile is merged, so it does not wait for the
# conflicts left (minutes each). At most one search per DEPLOYS_PRS_REFRESH seconds (60); a worker asks for its repo only.
prs_refresh() {
  local every="${DEPLOYS_PRS_REFRESH:-60}" full w keep="" st
  [[ "$every" =~ ^[0-9]+$ ]] || every=60
  [ -n "$worked" ] && [ -z "$dry" ] && [ $((SECONDS - readat)) -ge "$every" ] || return 0
  [ -z "$shard" ] || [ "${shard%/*}" = 0 ] || return 0   # merges belong to shard 0
  jq -e '.autoMerge' <<<"$conf" >/dev/null || return 0
  readat=$SECONDS; worked=""
  full="$(PRS_SCOPE="${only:+repo:$only}" prs_report)"
  jq -e '(.errors | length == 0) or (.prs | length > 0)' >/dev/null 2>&1 <<<"$full" || return 0   # not read: the next look
  report="$(prs_scope "$full" "$only" "$shard")"
  busy="$(prs_busy)"
  # A base that waited for a branch's checks is free again once that branch is not waiting any more.
  waiting=""
  for w in $waitfor; do
    st="$(jq -r --arg k "${w%%|*}" 'first(.prs[] | select("\(.repo)#\(.pr)" == $k)) | if .ci == null then "none" else .state end' <<<"$report")"
    case "$st" in none|pending|unknown|queued|behind) keep="$keep $w"; waiting="$waiting ${w#*|}" ;; esac
  done
  waitfor="$keep"
  prs_merge_ready
}

# A pass stopped before its end (its time limit, a signal, an error): what it did so far becomes the last run.
prs_abort() {
  [ -n "${PRS_OPEN_RUN:-}" ] || return 0
  PRS_OPEN_RUN=""
  prs_put '.running = null | if .run then .lastRun = (.run + {aborted: true}) | del(.run) else . end'
}

prs_run() {  # prs_run <dry: 1 or "">
  local dry="$1" lock conf report brake busy row key repo pr why n=0 merges=0 day perRun perDay perMerge pushed="" bases="" first=""
  local seen="" held="" unchecked="" waitfor="" worked="" readat=0 started=$SECONDS budget="${DEPLOYS_PRS_BUDGET:-7200}"
  [[ "$budget" =~ ^[0-9]+$ ]] || budget=7200
  [ -n "$dry" ] || require_write "prs run"
  # A worker of `deploys speed` (DEPLOYS_PRS_REPO=owner/name) takes one repo and that repo's lock; the speed round holds
  # the global one, so a normal pass waits meanwhile. DEPLOYS_PRS_SPEED=1: no caps, several merges per base, a failed
  # merge is tried again after two minutes (the next round) instead of six hours.
  local only="${DEPLOYS_PRS_REPO:-}" speed="${DEPLOYS_PRS_SPEED:-}" shard="${DEPLOYS_PRS_SHARD:-}"
  [ -z "$only" ] || [[ "$only" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "DEPLOYS_PRS_REPO is owner/name"
  [ -z "$shard" ] || { [ -n "$only" ] && [[ "$shard" =~ ^[0-9]+/[0-9]+$ ]]; } || die "DEPLOYS_PRS_SHARD is k/n, with DEPLOYS_PRS_REPO"
  # Speed mode on by hand: its parallel rounds do this pass; a slow sequential pass would only hold the lock they need.
  if [ -z "$dry" ] && [ -z "$speed" ] && [ -z "$only" ] && [ -z "${DEPLOYS_PRS_FORCE:-}" ] \
     && jq -e '.on == true' "$CONFIG_DIR/speed.json" >/dev/null 2>&1; then
    echo "deploys prs: speed mode is on, its rounds do this (DEPLOYS_PRS_FORCE=1 to run anyway)."; return 0
  fi
  mkdir -p "$CONFIG_DIR/locks"; lock="$CONFIG_DIR/locks/prs${only:+.${only//\//__}}${shard:+.s${shard%/*}}"
  job_lock "$lock" || { echo "deploys prs: a pass is running already."; return 0; }
  trap_fn job_unlock "$lock"
  conf="$(prs_conf)"; PRS_RUN_STATE="$(prs_state)"
  if [ -z "$dry" ] && { [ -e "$CONFIG_DIR/prs-first-run" ] || jq -e '.firstRunPending == true' <<<"$PRS_RUN_STATE" >/dev/null; }; then dry=1; first=1; fi
  # Attempts of closed and month-old pull requests go: every step writes the whole state.
  prs_put --argjson old "$(( $(prs_now) - 2592000 ))" '
    def recent: with_entries(.value |= map(select((.at // 0) > $old)) | select(.value | length > 0));
    (if .attempts then .attempts |= with_entries(select((.value.at // 0) > $old)) else . end)
    | (if .prfix then .prfix |= recent else . end) | (if .basefix then .basefix |= recent else . end)'
  PRS_OPEN_RUN=1; trap_fn prs_abort
  prs_put --argjson now "$(prs_now)" --argjson dry "$([ -n "$dry" ] && echo true || echo false)" \
    '.run = {at: $now, dry: $dry, brake: null, actions: [], skips: []} | .running = null'
  if [ -z "$dry" ] && ! jq -e '.autoResolve or .autoMerge or .cloudResolve' <<<"$conf" >/dev/null; then
    prs_put '.lastRun = (.run + {off: true}) | del(.run)'
    echo "deploys prs: resolving and merging are off (deploys prs set autoResolve on, deploys prs set autoMerge on)."; return 0
  fi
  brake=""; [ -n "$dry" ] && [ -z "$first" ] || brake="$(prs_brake)"
  if [ -n "$brake" ]; then
    prs_put --arg b "$brake" '.run.brake = $b | .lastRun = .run | del(.run)'
    echo "deploys prs: skipped, the Mac is busy ($brake). The next pass tries again."; return 0
  fi
  # Load guard (lib/loadguard.sh): while the Mac is overloaded, conflicts go to the Claude routine or wait and local checks
  # wait; merges and GitHub's updates go on. A speed worker is told by its round (DEPLOYS_PRS_OFFLOAD=1).
  local offload="${DEPLOYS_PRS_OFFLOAD:-}"
  if [ -z "$only" ] && [ -z "$dry" ] && declare -F lg_check >/dev/null && [ "$(lg_check)" = throttled ]; then offload=1; fi
  # The speed round read GitHub once for all its workers (DEPLOYS_PRS_REPORT); each worker takes its repo's rows.
  local full
  if [ -n "$only" ] && [ -s "${DEPLOYS_PRS_REPORT:-}" ]; then full="$(cat "$DEPLOYS_PRS_REPORT")"; else full="$(prs_report)"; fi
  readat=$SECONDS
  report="$(prs_scope "$full" "$only" "$shard")"
  if jq -e '(.errors | length > 0) and (.prs | length > 0)' <<<"$report" >/dev/null; then
    echo "deploys prs: $(jq -r '.errors[0].error' <<<"$report" | head -1); going on with what was read."
    prs_put --arg e "$(jq -r '.errors[0].error' <<<"$report")" '.run.error = $e'
  elif jq -e '.errors | length > 0' <<<"$report" >/dev/null; then
    prs_put --arg e "$(jq -r '.errors[0].error' <<<"$report")" '.run.error = $e | .lastRun = .run | del(.run)'
    echo "deploys prs: GitHub was not read: $(jq -r '.errors[0].error' <<<"$report" | head -1)"; return 1
  fi
  busy="$(prs_busy)"
  perRun="$(jq -r .perRun <<<"$conf")"; perDay="$(jq -r .perDay <<<"$conf")"; perMerge="$(jq -r .mergesPerRun <<<"$conf")"
  [ -z "$speed" ] || { perRun=0; perDay=0; perMerge=0; }
  # The merge train: several merges per base in one pass, the base merged into each branch first. Merged right after
  # its resolve, too, when checks are ignored (ignoreChecks): nothing to wait for. It pushes: not while claude agents
  # gives no answer ("?"). With autoResolve off it resolves no conflict (prs_resolve).
  local train=0 trainall=0 waiting=""
  if [ -z "$speed" ] && jq -e '.train' <<<"$conf" >/dev/null && ! grep -qxF '?' <<<"$busy"; then train=1; jq -e '.autoMerge and .ignoreChecks' <<<"$conf" >/dev/null && trainall=1; fi
  echo "deploys prs$([ -n "$dry" ] && echo " (dry run$([ -n "$first" ] && echo ", the first pass after turning it on"))"): $(jq -r '"\(.summary.open) open, \(.summary.conflicts) with conflicts, \(.summary.behind) behind, \(.summary.ready) ready"' <<<"$report")"

  # Drafts, when readyDrafts is on: marked ready (not one a session on this Mac works on); the next pass takes them.
  # Each one only once (.readied, never pruned): set back to draft by you or its session, it stays a draft.
  if [ -z "$dry" ] && jq -e '.readyDrafts' <<<"$conf" >/dev/null; then
    while IFS= read -r row <&3; do
      printf '%s\n' "$busy" | grep -qxF "$(jq -r '"\(.repo | ascii_downcase)\t\(.head)"' <<<"$row")" && continue
      gh pr ready "$(jq -r .pr <<<"$row")" --repo "$(jq -r .repo <<<"$row")" </dev/null >/dev/null 2>&1 \
        && prs_event ready "$row" "done" "marked ready for review"
    done 3< <(jq -c --slurpfile st <(printf '%s' "$PRS_RUN_STATE") '.prs[] | select(.state == "draft" and (.head // "" | startswith("rescue/") | not)
      and ($st[0].readied["\(.repo)#\(.pr)"] == null))' <<<"$report")
  fi

  # Ready ones first: merged before any conflict is resolved (minutes each), so they never wait a whole pass; the
  # conflicts are then resolved against the newer base. One per repo and base outside speed mode.
  prs_merge_ready

  # Conflicts and branches behind their base: brought up to date, within the caps.
  while IFS= read -r row <&3; do
    touch "$lock" 2>/dev/null || true   # a long pass keeps its lock
    prs_refresh
    key="$(jq -r .key <<<"$row")"; repo="$(jq -r .repo <<<"$row")"; pr="$(jq -r .pr <<<"$row")"
    local kind=resolve; [ "$(jq -r .state <<<"$row")" = behind ] && kind=update
    jq -e --arg k "$key" 'any(.run.actions[]?; .kind == "merge" and .result == "merged" and .key == $k)' <<<"$PRS_RUN_STATE" >/dev/null && continue
    if [ "$(jq -r .cross <<<"$row")" = true ]; then prs_skip "$row" "the branch is in a fork"; continue; fi
    if printf '%s\n' "$busy" | grep -qxF '?'; then prs_skip "$row" "claude agents gave no answer, so nothing is pushed to a branch a session may be on"; continue; fi
    if printf '%s\n' "$busy" | grep -qxF "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')$(printf '\t')$(jq -r .head <<<"$row")"; then prs_skip "$row" "a Claude Code session on this Mac is working on this branch"; continue; fi
    # cloudResolve without autoResolve: conflicts go straight to the Claude routine (lib/prscloud.sh), nothing runs here.
    if [ -z "$dry" ] && ! jq -e '.autoResolve' <<<"$conf" >/dev/null; then
      if [ "$kind" = resolve ] && prs_cloud_handover "$row" "resolving on the Mac is off (autoResolve)"; then prs_skip "$row" "$(prs_cloud_where "$row")"; continue; fi
      prs_skip "$row" "autoResolve is off"; continue
    fi
    # An update costs nothing and fails for passing reasons: tried again after 6 hours.
    # A failed resolve is tried again after 30 minutes (the base moves, Claude may get it the next time); never given up.
    local after=1800; [ "$kind" = update ] && after=21600
    if prs_tried "$kind" "$key" "$after"; then
      # A conflict that failed here goes to the Claude routine when cloudResolve is on (and again after 90 minutes while
      # the head has not moved); the ~hundred that failed before it was on are handed over the same way.
      if [ "$kind" = resolve ] && [ "$(jq -r --arg a "resolve:$key" '(.attempts // {})[$a].result // ""' <<<"$PRS_RUN_STATE")" = failed ] \
         && prs_cloud_handover "$row" "$(jq -r --arg k "$key" '[.events[]? | select(.kind == "resolve" and .key == $k)][-1].detail // "resolving on the Mac failed"' <<<"$PRS_RUN_STATE")" "$dry"; then
        prs_skip "$row" "$(prs_cloud_where "$row")"; continue
      fi
      prs_skip "$row" "tried once at this commit"; continue
    fi
    if [ "$kind" = update ] && ! prs_tc_gate "$row" "$dry"; then prs_skip "$row" "$PRS_TC_WHY"; continue; fi
    day="$(prs_day_count)"
    if [ "$perRun" -gt 0 ] && [ "$n" -ge "$perRun" ]; then prs_skip "$row" "cap of $perRun per pass reached"; continue; fi
    if [ "$perDay" -gt 0 ] && [ "$day" -ge "$perDay" ]; then prs_skip "$row" "cap of $perDay per day reached"; continue; fi
    n=$((n + 1))
    if [ -n "$dry" ]; then prs_put --argjson r "$row" --arg k "$kind" '.run.actions += [{kind: $k, repo: $r.repo, pr: $r.pr, key: $r.key, result: "would", detail: ""}]'
      echo "  would $kind $repo#$pr"; continue; fi
    brake="$(prs_brake)"
    if [ -n "$brake" ]; then prs_skip "$row" "the Mac is busy ($brake)"; break; fi
    # A long pass stops before its time limit (lib/x-single.sh) would cut it off, so the local checks below still run.
    if [ $((SECONDS - started)) -ge "$budget" ]; then
      prs_skip "$row" "this pass has run for $((budget / 60)) minutes; the next one goes on"; break
    fi
    worked=1
    # Overloaded: a conflict goes to the Claude routine when one is set up; without one it is resolved here anyway (the
    # round already runs with fewer workers, and tight memory stops it above), so the backlog never stalls.
    if [ -n "$offload" ] && [ "$kind" = resolve ] && prs_cloud_handover "$row" "the Mac is overloaded (load guard)"; then
      prs_skip "$row" "$(prs_cloud_where "$row") (the Mac is overloaded)"; n=$((n - 1)); continue
    fi
    if [ "$kind" = update ] && [ "$trainall" != 1 ]; then
      if gh api -X PUT "repos/$repo/pulls/$pr/update-branch" -f expected_head_sha="$(jq -r .headOid <<<"$row")" </dev/null >/dev/null 2>&1; then
        prs_event update "$row" pushed "GitHub merged $(jq -r .base <<<"$row") into the branch"
        jq -e --argjson r "$row" '(.ignoreChecks | not) and $r.ci != null' <<<"$conf" >/dev/null && unchecked="$unchecked $repo#$pr"
      else prs_event update "$row" failed "GitHub did not update the branch"; fi
    else
      prs_put --argjson r "$row" --argjson now "$(prs_now)" '.running = {key: $r.key, repo: $r.repo, pr: $r.pr, at: $now}'
      PRS_USAGE_REPO="$repo" prs_resolve "$row"
      prs_put '.running = null'
      # Claude was needed and does not answer (signed out, at its limit): the routine in the cloud, else it waits.
      if [ "$PRS_R" = claudedown ]; then
        if prs_cloud_handover "$row" "$PRS_D"; then prs_skip "$row" "$(prs_cloud_where "$row")"; else prs_skip "$row" "$PRS_D"; fi
        n=$((n - 1)); continue
      fi
      # A branch that moved is not an attempt: the next pass reads the new head.
      if [ "$PRS_R" = moved ]; then prs_skip "$row" "$PRS_D"; n=$((n - 1)); continue; fi
      if [ "$PRS_R" = current ]; then PRS_R=pushed; PRS_D="$PRS_D (nothing to push)"; fi
      prs_event resolve "$row" "$PRS_R" "$PRS_D"
      [ "$PRS_R" != pushed ] || ! jq -e --argjson r "$row" '(.ignoreChecks | not) and $r.ci != null' <<<"$conf" >/dev/null || unchecked="$unchecked $repo#$pr"
      [ "$PRS_R" != failed ] || prs_cloud_handover "$row" "$PRS_D" || true
      # In the train with checks ignored: merged at the commit just pushed, in this pass.
      if [ "$trainall" = 1 ] && [ "$PRS_R" = pushed ] && [ -n "$PRS_SHA" ] && [ "$(jq -r .cross <<<"$row")" != true ] && ! prs_base_gone "$row" \
         && { [ "$perMerge" = 0 ] || [ "$merges" -lt "$perMerge" ]; } && [ -n "$(prs_merge_method "$row")" ] \
         && prs_tc_gate "$(jq -c --arg s "$PRS_SHA" '.headOid = $s' <<<"$row")"; then
        merges=$((merges + 1)); prs_train_merge "$row" "$repo" "$PRS_SHA" || true
      fi
    fi
    pushed="$pushed $key"
  done 3< <(jq -c '.prs[] | select(.state == "conflict" or .state == "behind")' <<<"$report")
  # Once more for what became ready during the last one.
  prs_refresh

  # Repos without CI: checked on this Mac, then merged (lib/prscheck.sh).
  if [ -n "$offload" ]; then echo "  local checks wait: the Mac is overloaded (load guard)"
  elif declare -F prscheck_run >/dev/null; then PRS_BUSY="$busy" prscheck_run "$dry" "$report"; fi

  [ -z "$first" ] || rm -f "$CONFIG_DIR/prs-first-run"
  prs_put "$( [ -n "$first" ] && echo '.firstRunPending = false |' ) .lastRun = .run | del(.run)"
  PRS_OPEN_RUN=""
  jq -r '.lastRun | "  done: \([.actions[] | select(.result != "would")] | length) actions, \([.actions[] | select(.result == "would")] | length) would be done, \(.skips | length) skipped",
    (.skips[] | "  skipped \(.repo)#\(.pr): \(.why)")' <<<"$PRS_RUN_STATE"
}
