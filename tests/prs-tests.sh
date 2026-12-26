#!/bin/bash
# Tests for `deploys prs` (lib/prs.sh, lib/prsfix.sh): your open pull requests kept free of conflicts and merged.
# No network: a stand-in `gh` answers the GraphQL search with made-up pull requests of acme/web and logs merges, a
# stand-in `claude` resolves conflict markers (or fails on purpose), and `git` is a shim that logs every call and then
# runs the real git against bare repos in a temp folder, so a merge, a conflict and a push really happen.
# Run: tests/prs-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
realgit="$(command -v git)"
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_NOTIFY=0
export DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_PRS_REMOTE="$tmp/remotes" DEPLOYS_PRS_BRAKE=""
export PRS_CLAUDE_PROBE='echo {"result":"OK"}'
export DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions" DEPLOYS_LAUNCH_DIR="$tmp/launch"
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/sessions" "$tmp/remotes/acme"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"

# --- the remote: acme/web with a main and one branch per case ---
G() { "$realgit" "$@"; }
G init -q --bare -b main "$tmp/remotes/acme/web.git"
seed="$tmp/seed"; G init -q -b main "$seed"
printf 'one\n' > "$seed/a.txt"; printf 'base\n' > "$seed/b.txt"
G -C "$seed" add -A; G -C "$seed" commit -qm base; G -C "$seed" remote add origin "$tmp/remotes/acme/web.git"; G -C "$seed" push -q origin main
br() {  # br <branch> <file> <text>: a branch off the first commit with one change
  G -C "$seed" checkout -q -b "$1" main; printf '%s\n' "$3" > "$seed/$2"; G -C "$seed" add -A; G -C "$seed" commit -qm "$1"
  G -C "$seed" push -q origin "$1"; G -C "$seed" checkout -q main
}
br feat/conflict a.txt "one from the branch"
br feat/clean c.txt "new file"
br feat/fail a.txt "one from fail"
br feat/ready d.txt ready
br feat/ready2 e.txt ready2
br feat/busy a.txt "one from busy"
br feat/agent a.txt "one from agent"
br feat/behind f.txt behind
printf 'one from main\n' > "$seed/a.txt"; G -C "$seed" commit -qam "main moves"; G -C "$seed" push -q origin main
oid() { G -C "$tmp/remotes/acme/web.git" rev-parse "refs/heads/$1"; }

# A busy session on this Mac on feat/busy (a session file) and one on feat/agent (claude agents --json).
G clone -q "$tmp/remotes/acme/web.git" "$tmp/work1"; G -C "$tmp/work1" checkout -q feat/busy
G clone -q "$tmp/remotes/acme/web.git" "$tmp/work2"; G -C "$tmp/work2" checkout -q feat/agent
printf '{"pid":%s,"sessionId":"s1","cwd":"%s","status":"busy"}' "$$" "$tmp/work1" > "$tmp/sessions/1.json"
printf '{"pid":%s,"sessionId":"s0","cwd":"%s","status":"idle"}' "$$" "$tmp/work2" > "$tmp/sessions/0.json"
printf '[{"pid":1,"cwd":"%s","status":"busy"}]' "$tmp/work2" > "$tmp/agents.json"

# --- the GitHub answer ---
node() {  # node <n> <branch> <mergeable> <mergeState> <ci or null> [draft] [cross] [review]
  local ci="null"; [ "$5" = null ] || ci="{\"state\":\"$5\"}"
  jq -nc --argjson n "$1" --arg b "$2" --arg m "$3" --arg s "$4" --argjson ci "$ci" --argjson d "${6:-false}" --argjson x "${7:-false}" \
    --arg r "${8:-}" --arg oid "$(oid "$2" 2>/dev/null || echo 0000000)" \
    '{number: $n, title: "PR \($n)", url: "https://github.com/acme/web/pull/\($n)", isDraft: $d, mergeable: $m, mergeStateStatus: $s,
      reviewDecision: (if $r == "" then null else $r end), baseRefName: "main", headRefName: $b, headRefOid: $oid, isCrossRepository: $x,
      updatedAt: "2026-01-01T00:00:00Z",
      repository: {nameWithOwner: "acme/web", mergeCommitAllowed: true, squashMergeAllowed: true, rebaseMergeAllowed: false},
      commits: {nodes: [{commit: {statusCheckRollup: $ci}}]}}'
}
answer() {
  { node 8 feat/clean CONFLICTING DIRTY SUCCESS
    node 1 feat/conflict CONFLICTING DIRTY SUCCESS
    node 6 feat/busy CONFLICTING DIRTY SUCCESS
    node 12 feat/agent CONFLICTING DIRTY SUCCESS
    node 7 feat/behind MERGEABLE BEHIND SUCCESS
    node 2 feat/ready MERGEABLE CLEAN SUCCESS
    node 9 feat/ready2 MERGEABLE CLEAN SUCCESS
    node 3 feat/unknown UNKNOWN UNKNOWN null
    node 4 feat/red MERGEABLE UNSTABLE FAILURE
    node 5 feat/draft CONFLICTING DIRTY SUCCESS true
    node 10 feat/fork CONFLICTING DIRTY SUCCESS false true
    node 13 feat/review MERGEABLE BLOCKED SUCCESS false false CHANGES_REQUESTED
    node 14 feat/nochecks MERGEABLE CLEAN null
  } | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
}
answer

cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in
  *"api graphql"*) [ -f "$tmp/gh-broken" ] && { echo "HTTP 502" >&2; exit 1; }
    [ -f "$tmp/gh-heavy" ] && case "\$*" in *"first=25"*) ;; *) echo "HTTP 502" >&2; exit 1 ;; esac; cat "$tmp/answer.json" ;;
  *"pr merge"*) [ -f "$tmp/merge-hang" ] && sleep 60; exit 0 ;;
  *"update-branch"*) [ -f "$tmp/update-broken" ] && exit 1; exit 0 ;;
  "auth git-credential"*) exit 0 ;;
  *) exit 1 ;;
esac
SH
cat > "$tmp/bin/claude" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/claude.log"
case "\$1" in
  agents) cat "$tmp/agents.json"; exit 0 ;;
  -p) if [ "\$(cat "$tmp/claude-mode" 2>/dev/null)" = fail ]; then echo '{"result":"Tried.\nRESULT: FAIL tests break"}'; exit 0; fi
      grep -rhE -A1 '^[|]{7}' . --exclude-dir=.git >> "$tmp/base-seen"   # the common base between the markers
      for f in \$(grep -rlE '^<<<<<<<' . --exclude-dir=.git); do perl -i -ne '\$b = 1 if /^[|]{7}/; \$b = 0 if /^=======/; print unless \$b || /^(<<<<<<<|=======|>>>>>>>)/' "\$f"; done
      echo '{"result":"Resolved both sides.\nRESULT: PASS"}' ;;
esac
SH
cat > "$tmp/bin/git" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/git.log"
exec "$realgit" "\$@"
SH
printf '#!/bin/sh\necho "$*" >> "%s/launchctl.log"\ncase "$1" in print) exit 1;; esac\nexit 0\n' "$tmp" > "$tmp/bin/launchctl"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
cli() { bash ./deploys "$@"; }

# --- the report ---
j="$(cli prs --json)"
st() { jq -r --argjson n "$1" '.prs[] | select(.pr == $n) | .state' <<<"$j"; }
expect "CONFLICTING is a conflict"         "$(st 1)" conflict
expect "MERGEABLE, CLEAN and green: ready" "$(st 2)" ready
expect "UNKNOWN is neither"                "$(st 3)" unknown
expect "red checks"                        "$(st 4)" red
expect "a draft stays a draft"             "$(st 5)" draft
expect "BEHIND"                            "$(st 7)" behind
expect "changes requested"                 "$(st 13)" changes
expect "no checks: blocked by default"     "$(st 14)" blocked
expect "the ready pull requests are listed by name" "$(jq -c '[.ready[].pr] | sort' <<<"$j")" "$(jq -c '[.prs[] | select(.state == "ready") | .pr] | sort' <<<"$j")"
expect "and the list is as long as the count" "$(jq '.ready | length' <<<"$j")" "$(jq '.summary.ready' <<<"$j")"
expect "conflicts array: no UNKNOWN, no draft" "$(jq -c '[.conflicts[].pr]' <<<"$j")" '[8,1,6,12,10]'
expect "key is repo#pr:headOid" "$(jq -r '.prs[] | select(.pr == 1) | .key' <<<"$j")" "acme/web#1:$(oid feat/conflict)"
expect "summary" "$(jq -c '.summary | {open, conflicts, unknown, ready, red, draft}' <<<"$j")" '{"open":13,"conflicts":5,"unknown":1,"ready":2,"red":1,"draft":1}'
expect "one search for every repo" "$(grep -c 'author:@me' "$tmp/gh.log")" 1
expect "automatic parts are off by default" "$(jq -c '.settings | [.autoResolve, .autoMerge]' <<<"$j")" '[false,false]'
# ignoreChecks: a branch behind its base is brought up to date whatever its checks say (red, or never run)
{ node 31 feat/b-red MERGEABLE BEHIND FAILURE; node 32 feat/b-pend MERGEABLE BEHIND PENDING; node 33 feat/b-none MERGEABLE BEHIND null; } \
  | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
jb() { jq -r --argjson n "$1" '.prs[] | select(.pr == $n) | .state' <<<"$jb_out"; }
jb_out="$(cli prs --json)"
expect "BEHIND with red or pending checks stay red/pending without ignoreChecks" "$(jb 31),$(jb 32)" "red,pending"
cli prs set ignoreChecks on >/dev/null
jb_out="$(cli prs --json)"
expect "ignoreChecks: behind whatever the checks say" "$(jb 31),$(jb 32),$(jb 33)" "behind,behind,behind"
cli prs set ignoreChecks off >/dev/null; answer
txt="$(cli prs)"
expect "text: a row" "$(grep -c 'conflict  acme/web#1  ' <<<"$txt")" 1
cli prs deny acme/web >/dev/null
expect "deny leaves the repo out" "$(cli prs --json | jq '.summary.open')" 0
cli prs unlist acme/web >/dev/null
cli prs allow acme/other >/dev/null
expect "allow limits to the listed repos" "$(cli prs --json | jq '.summary.open')" 0
cli prs unlist acme/other >/dev/null
touch "$tmp/gh-heavy"; : > "$tmp/gh.log"
expect "a page too heavy for GitHub is asked again with fewer pull requests" "$(cli prs --json | jq '[(.errors | length), (.prs | length > 0)] | join(" ")') $(grep -c 'first=25' "$tmp/gh.log")" '"0 true" 1'
rm -f "$tmp/gh-heavy"
touch "$tmp/gh-broken"; expect "GitHub not read: an error entry" "$(cli prs --json | jq '.errors | length')" 1; rm -f "$tmp/gh-broken"

# --- run: --yes, opt-in ---
cli prs run >/dev/null 2>&1; expect "run without --yes: exit 2" "$?" 2
out="$(cli prs run --yes)"
expect "off by default: says how to turn it on" "$(grep -c 'set autoResolve on' <<<"$out")" 1
expect "off: nothing merged" "$(grep -c 'pr merge' "$tmp/gh.log")" 0
cli prs set autoResolve maybe >/dev/null 2>&1; expect "set refuses a bad value" "$?" 2
cli prs set autoResolve on >/dev/null; cli prs set autoMerge on >/dev/null; cli prs set perRun 2 >/dev/null
expect "the merge train is on by default" "$(cli prs --json | jq -r .settings.train)" true
cli prs set train off >/dev/null   # the passes below are one merge per base; the train has its own section at the end
expect "settings file is private (600)" "$(stat -c %a "$DEPLOYS_CONFIG/prs.json" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/prs.json")" 600

# --- the load brake ---
n0="$(grep -c 'author:@me' "$tmp/gh.log")"
out="$(DEPLOYS_PRS_BRAKE="swap almost full" cli prs run --yes)"
expect "brake: the pass is skipped" "$(grep -c 'skipped, the Mac is busy' <<<"$out")" 1
expect "brake: GitHub is not even read" "$(grep -c 'author:@me' "$tmp/gh.log")" "$n0"

# --- the first real pass ---
: > "$tmp/git.log"
out="$(cli prs run --yes)"
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
act() { jq -r --arg k "$1" --argjson n "$2" '[.lastRun.actions[] | select(.kind == $k and .pr == $n) | .result] | join(",")' <<<"$state"; }
skip() { jq -r --argjson n "$1" '[.lastRun.skips[] | select(.pr == $n) | .why] | join(",")' <<<"$state"; }
expect "clean merge pushed" "$(act resolve 8)" pushed
expect "the base is in the branch now" "$(G -C "$tmp/remotes/acme/web.git" merge-base --is-ancestor main feat/clean && echo yes)" yes
expect "conflict resolved by Claude and pushed" "$(act resolve 1)" pushed
expect "both sides kept, no markers" "$(G -C "$tmp/remotes/acme/web.git" show feat/conflict:a.txt | tr '\n' '|')" "one from the branch|one from main|"
expect "Claude sees the common base of the conflict, so a deleted line is known as deleted" "$(sed -n 2p "$tmp/base-seen")" one
expect "a merge commit, not a rewrite" "$(G -C "$tmp/remotes/acme/web.git" rev-list --parents -n1 feat/conflict | wc -w | tr -d ' ')" 3
expect "Claude ran with the CLI login, headless" "$(grep -c -- '--permission-mode acceptEdits' "$tmp/claude.log")" 1
expect "busy session file: skipped" "$(skip 6)" "a Claude Code session on this Mac is working on this branch"
expect "busy in claude agents: skipped" "$(skip 12)" "a Claude Code session on this Mac is working on this branch"
expect "busy branch untouched" "$(G -C "$tmp/remotes/acme/web.git" rev-parse feat/busy)" "$(jq -r '.prs[] | select(.pr == 6) | .headOid' <<<"$j")"
expect "fork: skipped" "$(skip 10)" "the branch is in a fork"
expect "cap per pass: behind waits" "$(skip 7)" "cap of 2 per pass reached"
expect "ready one merged" "$(act merge 2)" merged
expect "merged with --merge and the head SHA" "$(grep -c "pr merge 2 --repo acme/web --merge --match-head-commit $(oid feat/ready)" "$tmp/gh.log")" 1
expect "one merge per base per pass" "$(skip 9)" "another pull request was merged into main in this pass"
expect "red never merged" "$(grep -c 'pr merge 4 ' "$tmp/gh.log")" 0
expect "draft never touched" "$(grep -c 'pr merge 5 ' "$tmp/gh.log"; act resolve 5)" 0
expect "UNKNOWN left alone" "$(act resolve 3)$(act merge 3)" ""
expect "no --admin ever" "$(grep -c -- '--admin' "$tmp/gh.log")" 0
expect "never a rebase" "$(grep -c 'rebase' "$tmp/git.log")" 0
expect "never a force push" "$(grep -E 'push' "$tmp/git.log" | grep -cE -- '--force|-f |\+refs|\+HEAD')" 0
expect "journal: resolved and merged" "$(jq -r 'select(.platform == "github") | .result' "$DEPLOYS_JOURNAL" | sort | tr '\n' ' ')" "merged resolved resolved "

# --- the next pass: one attempt per SHA (the answer still names the old heads) ---
: > "$tmp/claude.log"
cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "no second attempt at the same SHA" "$(skip 2)" "tried once at this commit"
expect "behind one now: GitHub updates the branch" "$(act update 7)" pushed
expect "update-branch with the expected head" "$(grep -c "update-branch -f expected_head_sha=$(oid feat/behind)" "$tmp/gh.log")" 1
expect "the other ready one merged now" "$(act merge 9)" merged
expect "Claude not asked again" "$(grep -c -- '--permission-mode' "$tmp/claude.log" 2>/dev/null || true)" 0
expect "report: merged today" "$(cli prs --json | jq '.summary.mergedToday')" 2
# A merge of a minute before midnight is yesterday's, though less than 24 hours old; today's events are never cut to 300.
midnight=$(( $(date +%s) - 10#$(date +%H) * 3600 - 10#$(date +%M) * 60 - 10#$(date +%S) ))
jq --argjson at $((midnight - 60)) '.events = [{at: $at, kind: "merge", result: "merged", key: "old"}] + .events' <<<"$state" > "$tmp/day.json"
expect "report: not yesterday's" "$(DEPLOYS_PRS_STATE_FILE="$tmp/day.json" cli prs --json | jq '.summary.mergedToday')" 2
expect "ring: all of today's stay, older ones go" "$(bash -c '. lib/prs.sh; jq -n --argjson now "$(prs_now)" "$PRS_KEEP"'\''[{at: 0}] + [range(400) | {at: $now}] | keep($now) | length'\')" 400
expect "ring: the last 24 hours stay for the cap per day" "$(bash -c '. lib/prs.sh; jq -n "$PRS_KEEP"'\''1800000000 as $now | [{at: ($now - 80000)}] + [range(400) | {at: $now}] | keep($now) | length'\')" 401

# --- Claude fails: nothing is pushed; the day cap ---
rm -f "$DEPLOYS_CONFIG/prs-state.json"; echo fail > "$tmp/claude-mode"
before="$(oid feat/fail)"
{ node 11 feat/fail CONFLICTING DIRTY SUCCESS; node 15 feat/ready2 CONFLICTING DIRTY SUCCESS; } \
  | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
cli prs set perDay 1 >/dev/null
cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "Claude FAIL: failed" "$(act resolve 11)" failed
expect "Claude FAIL: the branch is unchanged" "$(oid feat/fail)" "$before"
expect "Claude FAIL: in the journal" "$(jq -r 'select(.name == "acme/web#11") | .result' "$DEPLOYS_JOURNAL")" failed
expect "cap per day" "$(skip 15)" "cap of 1 per day reached"
cli prs set perDay 8 >/dev/null

# --- Claude not available (usage limit): a conflict git merges alone goes on; one that needs Claude is skipped,
# not counted as failed (R46: Claude is asked only when it is needed) ---
rm -f "$DEPLOYS_CONFIG/prs-state.json"
{ node 8 feat/clean CONFLICTING DIRTY SUCCESS; node 11 feat/fail CONFLICTING DIRTY SUCCESS; } \
  | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
cat > "$tmp/probe-limit" <<'SH'
#!/bin/sh
echo '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":2000000000,"rateLimitType":"seven_day","unifiedWindows":{"seven_day":{"utilization":1,"resetsAt":2000000000,"status":"rejected"}}}}'
echo '{"type":"result","is_error":true,"result":"You have hit your weekly limit"}'
SH
chmod +x "$tmp/probe-limit"
PRS_CLAUDE_EMAIL=dev@example.com PRS_CLAUDE_PROBE="$tmp/probe-limit" cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "Claude down: skipped with the reason" "$(skip 11)" "Claude is not available: You have hit your weekly limit"
expect "Claude down: a conflict git merges alone is pushed (R46)" "$(act resolve 8)" pushed
expect "Claude down: notified once" "$(jq '.notified > 0' "$DEPLOYS_CONFIG/claude-account.json")" true
expect "Claude down: the account in the report" "$(PRS_CLAUDE_EMAIL=dev@example.com cli prs --json | jq -c '.claude | [.email, .down, .why, .limit.unifiedWindows.seven_day.utilization, .limit.resetsAt]')" '["dev@example.com",true,"You have hit your weekly limit",1,2000000000]'
expect "prs claude: the limit, asked now" "$(PRS_CLAUDE_EMAIL=dev@example.com PRS_CLAUDE_PROBE="$tmp/probe-limit" cli prs claude | grep -c 'seven_day: 100 % used')" 1
expect "prs claude --cached: the account now, no Claude call" "$(PRS_CLAUDE_EMAIL=new@example.com PRS_CLAUDE_PROBE=false cli prs claude --cached --json | jq -c '[.email, .down]')" '["new@example.com",false]'
expect "another account: not down" "$(PRS_CLAUDE_EMAIL=other@example.com cli prs --json | jq -c '.claude.down')" false
expect "Claude down: no attempt counted" "$(jq '[.attempts // {} | keys[] | select(startswith("resolve:acme/web#11:"))] | length' <<<"$state")" 0
# The real probe (a fake claude on PATH): in a folder of its own that only this user writes, gone afterwards.
mkdir "$tmp/probe-bin"
printf '#!/bin/sh\n{ pwd; ls -ld . | cut -c1-10; } > "%s"\n' "$tmp/probe-cwd" > "$tmp/probe-bin/claude"; chmod +x "$tmp/probe-bin/claude"
( unset PRS_CLAUDE_PROBE; PATH="$tmp/probe-bin:$PATH" PRS_CLAUDE_EMAIL=other@example.com cli prs claude >/dev/null )
dir="$(sed -n 1p "$tmp/probe-cwd")"
expect "claude probe: a private folder, not /tmp" "$(sed -n 2p "$tmp/probe-cwd") $([ "$dir" != /tmp ] && [ "$dir" != /private/tmp ] && echo own)" "drwx------ own"
expect "claude probe: the folder is removed" "$([ -n "$dir" ] && [ ! -e "$dir" ] && echo gone)" gone

# --- failures of the network are no attempt; a failed update is tried again after 6 hours ---
rm -f "$DEPLOYS_CONFIG/prs-state.json"; rm -rf "$DEPLOYS_CONFIG/prs-cache"
node 1 feat/conflict CONFLICTING DIRTY SUCCESS | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: 1, nodes: .}}}' > "$tmp/answer.json"
DEPLOYS_PRS_REMOTE="$tmp/nowhere" cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "clone failed: said" "$(skip 1)" "could not clone acme/web"
expect "clone failed: no attempt counted" "$(jq '.attempts // {} | length' <<<"$state")" 0
rm -f "$DEPLOYS_CONFIG/prs-state.json"; : > "$tmp/update-broken"; : > "$tmp/gh.log"
node 7 feat/behind MERGEABLE BEHIND SUCCESS | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: 1, nodes: .}}}' > "$tmp/answer.json"
DEPLOYS_NOW=1800000000 cli prs run --yes >/dev/null; DEPLOYS_NOW=1800000300 cli prs run --yes >/dev/null
expect "update failed: not at once again" "$(grep -c update-branch "$tmp/gh.log")" 1
DEPLOYS_NOW=1800021700 cli prs run --yes >/dev/null
expect "update failed: again after 6 hours" "$(grep -c update-branch "$tmp/gh.log")" 2
rm -f "$tmp/update-broken"; answer

# --- conflicts the Mac cannot resolve go to the Claude routine (lib/prscloud.sh); off by default ---
rm -f "$DEPLOYS_CONFIG/prs-state.json"; echo fail > "$tmp/claude-mode"; : > "$tmp/curl.log"
cat > "$tmp/bin/curl" <<SH
#!/bin/bash
echo "argv \$*" >> "$tmp/curl.log"; sed 's/^/stdin /' >> "$tmp/curl.log"
for a in "\$@"; do case "\$a" in @*) jq -r .text "\${a#@}" >> "$tmp/curl.log" ;; esac; done
printf '%s\n200' '{"claude_code_session_url":"https://claude.ai/code/session_c"}'
SH
chmod +x "$tmp/bin/curl"
node 11 feat/fail CONFLICTING DIRTY SUCCESS | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
cfired() { grep -c '^argv ' "$tmp/curl.log" 2>/dev/null || true; }
ckey="acme/web#11:$(oid feat/fail)"
cli prs run --yes >/dev/null
expect "cloud: off by default, nothing handed over" "$(cfired):$(cli prs cloud status --json | jq -c '[.on, .routine, .handedOver]')" '0:[false,null,0]'
cli prs set cloudResolve on >/dev/null; cli prs cloud routine trig_conflicts1 >/dev/null
out="$(cli prs run --yes)"
expect "cloud: no token, nothing goes out (and it says so)" "$(cfired):$(grep -c 'no routine or token' <<<"$out")" "0:1"
export DEPLOYS_PRS_ROUTINE_TOKEN=sk-ant-oat01-SECRET
out="$(cli prs run --yes)"
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "cloud: the conflict that failed here goes to the routine" "$(cfired):$(jq -r --arg k "$ckey" '.cloud[$k] | "\(.status) \(.session) \(.tries)"' <<<"$state")" "1:fired https://claude.ai/code/session_c 1"
expect "cloud: the skip says where it is" "$(skip 11)" "with the Claude routine"
expect "cloud: the token is never in argv, it goes on stdin" "$(grep '^argv ' "$tmp/curl.log" | grep -c SECRET):$(grep -c '^stdin header = "Authorization: Bearer sk-ant-oat01-SECRET"' "$tmp/curl.log")" "0:1"
expect "cloud: the routine id in the address" "$(grep -c 'routines/trig_conflicts1/fire' "$tmp/curl.log")" 1
expect "cloud: the payload names the PR, its head and why it failed here" \
  "$(grep -c "^pull request: 11$" "$tmp/curl.log"):$(grep -c "^head commit: $(oid feat/fail)$" "$tmp/curl.log"):$(grep -c '^why it failed on the Mac: conflict markers left in a.txt$' "$tmp/curl.log")" "1:1:1"
expect "cloud: in the journal" "$(jq -r 'select(.name == "acme/web#11") | .result' "$DEPLOYS_JOURNAL" | tail -1)" handed
cli prs run --yes >/dev/null
# A start that failed: nobody works on it, and the skip says so (not "with the Claude routine").
jq '.cloud[$k] |= (.status = "failed" | .error = "HTTP 500: boom")' --arg k "$ckey" "$DEPLOYS_CONFIG/prs-state.json" > "$tmp/s.json" && mv "$tmp/s.json" "$DEPLOYS_CONFIG/prs-state.json"
cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "cloud: a failed start is named in the skip" "$(skip 11 | sed 's/ at [0-9:]*$/ at HH:MM/')" "the Claude routine did not start (HTTP 500), next try at HH:MM"
jq '.cloud[$k] |= (.status = "fired" | del(.error))' --arg k "$ckey" "$DEPLOYS_CONFIG/prs-state.json" > "$tmp/s.json" && mv "$tmp/s.json" "$DEPLOYS_CONFIG/prs-state.json"
expect "cloud: not again while the session works (under 90 minutes)" "$(cfired)" 1
DEPLOYS_NOW=$(( $(date +%s) + 5500 )) cli prs run --yes >/dev/null
expect "cloud: the head did not move in 90 minutes: handed over again" "$(cfired):$(jq -r --arg k "$ckey" '.cloud[$k].tries' "$DEPLOYS_CONFIG/prs-state.json")" "2:2"
expect "cloud status --json" "$(cli prs cloud status --json | jq -c '[.on, .routine, .token, .handedOver, .recent[0].pr]')" '[true,"trig_conflicts1",true,1,11]'
expect "cloud prompt: merge, never force or rebase, never touch the PR" "$(cli prs cloud prompt | grep -c 'never a rebase\|Never force-push\|Never open, close, merge')" 3
# A fresh failure goes out in the same pass; with autoResolve off, conflicts go straight to the routine.
rm -f "$DEPLOYS_CONFIG/prs-state.json"; : > "$tmp/curl.log"
cli prs run --yes >/dev/null
expect "cloud: a fresh failure is handed over in the same pass" "$(cfired):$(act resolve 11)" "1:"
expect "cloud: ...after the local attempt failed" "$(jq -r '[.events[] | select(.kind == "resolve") | .result] | join(",")' "$DEPLOYS_CONFIG/prs-state.json")" failed
rm -f "$DEPLOYS_CONFIG/prs-state.json"; : > "$tmp/curl.log"; : > "$tmp/claude.log"; cli prs set autoResolve off >/dev/null
cli prs run --yes >/dev/null
expect "cloud only (autoResolve off): straight to the routine, no Claude here" "$(cfired):$(grep -c -- '-p' "$tmp/claude.log" 2>/dev/null || true)" "1:0"
cli prs set autoResolve on >/dev/null; cli prs set cloudResolve off >/dev/null; unset DEPLOYS_PRS_ROUTINE_TOKEN; rm -f "$tmp/bin/curl" "$tmp/claude-mode"
rm -f "$DEPLOYS_CONFIG/prs-state.json"; answer

# --- the schedule: launchd every 5 minutes, the first pass only reports ---
rm -f "$DEPLOYS_CONFIG/prs-state.json"; rm -f "$tmp/claude-mode"; answer; : > "$tmp/gh.log"
out="$(cli prs schedule on)"
expect "schedule: the job file" "$(grep -c '<string>prs</string><string>run</string><string>--yes</string>' "$tmp/launch/app.deploycenter.prs.plist")" 1
expect "schedule: every 300 s" "$(grep -c '<integer>300</integer>' "$tmp/launch/app.deploycenter.prs.plist")" 1
out="$(cli prs run --yes)"
expect "first pass is a dry run" "$(grep -c 'dry run, the first pass' <<<"$out")" 1
expect "first pass: nothing merged" "$(grep -c 'pr merge' "$tmp/gh.log")" 0
expect "first pass: would merge" "$(grep -c 'would merge acme/web#2' <<<"$out")" 1
expect "then the flag is gone" "$(jq '.firstRunPending' "$DEPLOYS_CONFIG/prs-state.json")" false
cli prs schedule off >/dev/null
expect "schedule off removes the job" "$([ -f "$tmp/launch/app.deploycenter.prs.plist" ] && echo there || echo gone)" gone

# The risk light of each pull request: the rules of lib/risk.sh on its own files.
answer
jq -c '.data.search.nodes[0].files = {nodes: [{path: "db/migrations/001_add.sql", additions: 3, deletions: 0}]}
  | .data.search.nodes[1].files = {nodes: [{path: "README.md", additions: 1, deletions: 0}]}' "$tmp/answer.json" > "$tmp/a2" && mv "$tmp/a2" "$tmp/answer.json"
j="$(cli prs --json)"
expect "risk: a migration is red" "$(jq -r '[.prs[] | select(.risk.level == "red")] | length' <<<"$j")" 1
expect "risk: a text file is green" "$(jq -r '[.prs[] | select(.risk.level == "green")] | length' <<<"$j")" 1
expect "risk: in the list" "$(cli prs | grep -c '\[red: database migrations: db/migrations/001_add.sql\]')" 1

# --- speed mode (lib/x-speed.sh): off by default, parallel workers per repo, no caps, several merges per base ---
answer; rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/speed.json" "$DEPLOYS_CONFIG/speed-state.json"; : > "$tmp/gh.log"
export DEPLOYS_SPEED_CPUS=4 DEPLOYS_SPEED_LOAD=0.5 DEPLOYS_SPEED_IDLE=0
expect "speed: off by default" "$(cli speed status --json | jq -c '[.on, .auto.enabled, .active, .deploy, .autofix, .workers]')" '[false,false,false,false,true,4]'
expect "speed tick while off: nothing" "$(cli speed tick --once)" "speed: off"
cli prs set autoMerge on >/dev/null; cli prs set perRun 1 >/dev/null; cli prs set mergesPerRun 1 >/dev/null
cli speed set deploy off >/dev/null
has_speed="$(cli speed on)"
expect "speed on: the job" "$(grep -c '<string>speed</string><string>tick</string>' "$tmp/launch/app.deploycenter.speed.plist")" 1
expect "speed on: starts at once" "$(grep -c '<key>RunAtLoad</key><true/>' "$tmp/launch/app.deploycenter.speed.plist")" 1
expect "speed on: says so" "$(grep -c 'Speed mode is on' <<<"$has_speed")" 1
out="$(cli speed tick --once)"
expect "speed: both ready PRs merged in one round (no cap, several per base)" "$(grep -c 'pr merge' "$tmp/gh.log")" 2
expect "speed: the worker is named in the output" "$(grep -c '^\[acme/web\]' <<<"$out" | awk '$1 > 0 {print "yes"}')" yes
expect "speed: the events are in prs-state.json" "$(jq '[.events[] | select(.kind == "merge" and .result == "merged")] | length' "$DEPLOYS_CONFIG/prs-state.json")" 2
expect "speed: one GraphQL read for the round" "$(grep -c 'author:@me' "$tmp/gh.log")" 1
expect "speed: the per-repo lock is gone" "$(find "$DEPLOYS_CONFIG/locks" -mindepth 1 -maxdepth 1 ! -name 'agent-*' 2>/dev/null | wc -l | tr -d ' ')" 0
s="$(cli speed status --json)"
expect "speed status: active, by hand, 2 merged" "$(jq -c '[.active, .reason, .lastRound.merged, .mergedLastHour]' <<<"$s")" '[true,"on by hand",2,2]'
expect "speed status: merges per minute" "$(jq .mergesPerMinute <<<"$s")" 0.2
expect "speed status: load" "$(jq -c .load <<<"$s")" '{"avg":0.5,"cpus":4,"percent":12}'
out="$(DEPLOYS_SPEED_LOAD=3.8 cli speed tick --once)"
expect "speed: high CPU load does not stop merging" "$(grep -c 'waiting, the Mac is busy' <<<"$out")" 0
out="$(DEPLOYS_PRS_BRAKE="swap almost full" cli speed tick --once)"
expect "speed: waits when swap is tight" "$(grep -c 'swap almost full' <<<"$out")" 1
mkdir -p "$DEPLOYS_CONFIG/locks/prs"; echo "$$" > "$DEPLOYS_CONFIG/locks/prs/pid"
expect "speed: a normal pass running: the tick waits" "$(cli speed tick --once | grep -c 'a pass of deploys prs is running')" 1
rm -rf "$DEPLOYS_CONFIG/locks/prs"
rm -f "$DEPLOYS_CONFIG/prs-state.json"; cli speed set deploy on >/dev/null
out="$(cli speed tick --once)"
expect "speed: after a round that merged, deploy-changed --yes runs" "$(grep -c '^\[deploy\]' <<<"$out" | awk '$1 > 0 {print "yes"}')" yes
expect "speed: no autofix without a routine" "$(grep -c '^\[autofix\]' <<<"$out")" 0
cli speed off >/dev/null
expect "speed off: the job is gone" "$([ -f "$tmp/launch/app.deploycenter.speed.plist" ] && echo there || echo gone)" gone
expect "speed off: not active" "$(cli speed status --json | jq -c '[.on, .active]')" '[false,false]'
cli speed auto on --threshold 2 >/dev/null
expect "auto on: the job is there" "$([ -f "$tmp/launch/app.deploycenter.speed.plist" ] && echo there || echo gone)" there
rm -f "$DEPLOYS_CONFIG/prs-state.json"; : > "$tmp/gh.log"
cli speed tick --once >/dev/null
expect "auto: on by itself at the threshold, with the reason" "$(cli speed status --json | jq -r '.reason')" "auto: 8 pull requests to work on (threshold 2)"
cli speed auto on --threshold 12 >/dev/null; cli speed tick --once >/dev/null
expect "auto: stays on down to half the threshold" "$(cli speed status --json | jq -c '[.active, .reason]')" '[true,"auto: 8 pull requests left (off below 6)"]'
cli speed auto on --threshold 100 >/dev/null
expect "auto: below half the threshold it ends" "$(cli speed tick --once)" "speed: auto: 8 pull requests to work on, below the threshold 100"
cli speed auto off >/dev/null
cli speed auto on 100 >/dev/null 2>&1; expect "auto: a stray word is refused" "$?" 2
cli speed auto on --threshold >/dev/null 2>&1; expect "auto: --threshold without a number is refused" "$?" 2
cli speed auto on --threshold 08 >/dev/null 2>&1; expect "auto: a leading zero is a number" "$?" 0
cli speed auto off >/dev/null
expect "auto off: the job is gone" "$([ -f "$tmp/launch/app.deploycenter.speed.plist" ] && echo there || echo gone)" gone
cli speed auto on --threshold 0 >/dev/null 2>&1; expect "auto: threshold 0 is refused" "$?" 2
cli speed set workers 3 >/dev/null; expect "set workers" "$(cli speed status --json | jq .workers)" 3
# --- kick: start now; a normal pass holding the lock is named in the status ---
cli speed on >/dev/null; expect "kick while on: starts the job" "$(cli speed kick | grep -c 'would start the speed job now')" 1
expect "status: not blocked" "$(cli speed status --json | jq -c .blocked)" null
# --- shards: up to n workers per repo for its conflicts (speed set shards), off (1) by default ---
expect "shards: 1 by default" "$(cli speed status --json | jq -c '.shards // 1')" 1
cli speed set shards 0 >/dev/null 2>&1; expect "shards: 0 is refused" "$?" 2
answer; rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/speed-state.json"; : > "$tmp/gh.log"; : > "$tmp/claude.log"
cli speed on >/dev/null; cli speed set shards 3 >/dev/null
out="$(cli speed tick --once)"
expect "shards: a repo with several conflicts is split into jobs" "$(grep -oE '[0-9]+ jobs' <<<"$out" | grep -cvE '^1 jobs')" 1
expect "shards: the workers say their shard" "$(grep -cE '^\[acme/web [0-9]+/[0-9]+\]' <<<"$out" | awk '$1 > 0 {print "yes"}')" yes
st="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "shards: each conflict is tried once, not once per shard" \
  "$(jq '[.events[] | select(.kind == "resolve") | .key] | (length == (unique | length))' <<<"$st")" true
expect "shards: no clone errors" "$(grep -cE 'could not (fetch|check out|clone)' <<<"$out")" 0
cli speed set shards 1 >/dev/null; cli speed off >/dev/null
# --- priority: these repos first, in this order; workers left over go to their conflicts (speed set priority) ---
rep='{"prs":[{"repo":"acme/old","state":"ready","createdAt":"2026-01-01"},{"repo":"acme/web","state":"conflict","createdAt":"2026-02-01"},{"repo":"acme/web","state":"conflict","createdAt":"2026-02-02"},{"repo":"acme/web","state":"conflict","createdAt":"2026-02-03"},{"repo":"acme/api","state":"behind","createdAt":"2026-03-01"}]}'
expect "priority: none by default" "$(cli speed status --json | jq -c .priority)" '[]'
expect "priority: without it, oldest first" "$(cli speed jobs 3 1 <<<"$rep" | paste -sd, -)" "acme/old,acme/web,acme/api"
cli speed set priority foo >/dev/null 2>&1; expect "priority: not owner/name is refused" "$?" 2
cli speed set priority acme/api,ACME/Web >/dev/null
expect "priority: kept in order" "$(cli speed status --json | jq -c .priority)" '["acme/api","ACME/Web"]'
expect "priority: those repos first, case ignored" "$(cli speed jobs 3 1 <<<"$rep" | paste -sd, -)" "acme/api,acme/web,acme/old"
expect "priority: free workers go to its conflicts" "$(cli speed jobs 6 1 <<<"$rep" | paste -sd, -)" "acme/api,acme/web@0/3,acme/web@1/3,acme/web@2/3,acme/old"
expect "priority: no extra shards while stepped back" "$(cli speed jobs 6 0 <<<"$rep" | paste -sd, -)" "acme/api,acme/web,acme/old"
cli speed set priority none >/dev/null; expect "priority: none clears it" "$(cli speed status --json | jq -c .priority)" '[]'
# --- the load guard (lib/loadguard.sh): off by default; RED: a quarter of the workers, conflicts and checks leave this Mac ---
answer; rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/speed-state.json" "$DEPLOYS_CONFIG/loadguard-state.json"
: > "$tmp/gh.log"; : > "$tmp/claude.log"
red='{"level":"red","memoryTight":false,"reasons":["load 138 is over 4 per core"],"load":{"perCore":9.86,"cores":14}}'
green='{"level":"green","memoryTight":false,"reasons":[],"load":{"perCore":0.4,"cores":14}}'
yellowmem='{"level":"yellow","memoryTight":true,"reasons":["swapping out 30 MB/min"],"load":{"perCore":0.8,"cores":14}}'
cli speed set workers 8 >/dev/null; cli speed on >/dev/null
expect "load guard: off by default" "$(cli speed status --json | jq -c '.loadGuard | [.on, .throttled]')" '[false,false]'
out="$(DEPLOYS_SPEED_LOAD=3.8 DEPLOYS_LOADGUARD_SNAPSHOT="$red" cli speed tick --once)"
expect "load guard off: a RED Mac does not stop merging" "$(grep -c 'waiting, the Mac is busy' <<<"$out")" 0
rm -f "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/speed-state.json" "$DEPLOYS_CONFIG/loadguard-state.json"; : > "$tmp/gh.log"; : > "$tmp/claude.log"
cli speed set loadguard on >/dev/null
expect "jobs: loadguard counts as on" "$(cli jobs --json | jq -r '.[] | select(.name == "loadguard") | .enabled')" true
now0="$(date +%s)"
out="$(DEPLOYS_NOW="$now0" DEPLOYS_SPEED_LOAD=3.8 DEPLOYS_LOADGUARD_SNAPSHOT="$red" cli speed tick --once)"
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "load guard RED: the round runs with a quarter of the workers" "$(grep -c '2 workers (on by hand; load guard: 2 of 8 workers' <<<"$out")" 1
expect "load guard RED: merges go on" "$(grep -c 'pr merge' "$tmp/gh.log")" 2
expect "load guard RED: no Claude on this Mac" "$(grep -c -- '-p' "$tmp/claude.log" 2>/dev/null || true)" 0
expect "load guard RED: no routine set up, conflicts are still resolved here (never stall)" \
  "$(jq -r '[.events[] | select(.kind == "resolve")] | length > 0' <<<"$state"):$(grep -c 'waits: the Mac is overloaded' <<<"$out")" "true:0"
s="$(cli speed status --json)"
expect "load guard: status says stepped back, with the reason" "$(jq -c '.loadGuard | [.on, .throttled, .level, .reasons[0]]' <<<"$s")" '[true,true,"red","load 138 is over 4 per core"]'
expect "load guard: the text status says so" "$(cli speed status | grep -c 'load guard: STEPPED BACK')" 1
DEPLOYS_NOW=$((now0 + 60)) DEPLOYS_LOADGUARD_SNAPSHOT="$green" cli speed tick --once >/dev/null
expect "load guard: not back within 5 minutes" "$(jq -r .throttled "$DEPLOYS_CONFIG/loadguard-state.json")" true
DEPLOYS_NOW=$((now0 + 400)) DEPLOYS_LOADGUARD_SNAPSHOT="$yellowmem" cli speed tick --once >/dev/null
expect "load guard: memory getting tight keeps it back" "$(jq -r .throttled "$DEPLOYS_CONFIG/loadguard-state.json")" true
out="$(DEPLOYS_NOW=$((now0 + 500)) DEPLOYS_LOADGUARD_SNAPSHOT="$green" cli speed tick --once)"
expect "load guard: GREEN with room: full power again" "$(jq -r .throttled "$DEPLOYS_CONFIG/loadguard-state.json"):$(grep -c 'load guard' <<<"$out")" "false:0"
DEPLOYS_NOW=$((now0 + 600)) DEPLOYS_LOADGUARD_SNAPSHOT="$yellowmem" cli speed tick --once >/dev/null
expect "load guard: memory getting tight steps back before it runs out" "$(jq -r .throttled "$DEPLOYS_CONFIG/loadguard-state.json")" true
cli speed off >/dev/null
# The normal pass: a throttled Mac sends conflicts to the routine and leaves local checks.
rm -f "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/loadguard-state.json"; : > "$tmp/claude.log"; rm -rf "$DEPLOYS_CONFIG/locks"
out="$(DEPLOYS_LOADGUARD_SNAPSHOT="$red" cli prs run --yes)"
expect "load guard, normal pass: conflicts do not stall, checks wait" \
  "$(grep -c 'waits: the Mac is overloaded' <<<"$out"):$(grep -c 'local checks wait' <<<"$out"):$(grep -c -- '-p' "$tmp/claude.log" 2>/dev/null || true)" "0:1:0"
cli speed set loadguard off >/dev/null
expect "load guard off: the state lets go" "$(jq -r .throttled "$DEPLOYS_CONFIG/loadguard-state.json")" false
out="$(DEPLOYS_LOADGUARD_SNAPSHOT="$red" cli prs run --yes --dry-run)"
expect "load guard off: conflicts are not held back" "$(grep -c 'overloaded' <<<"$out")" 0

# --- hang guards: a job over its limit is killed, a round over its limit is aborted, GitHub errors back off ---
answer; rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/speed-state.json"; rm -rf "$DEPLOYS_CONFIG/speed-journal"; : > "$tmp/gh.log"
cli speed set loadguard off >/dev/null; cli speed set workers 2 >/dev/null; cli speed on >/dev/null
touch "$tmp/merge-hang"; t1=$SECONDS
out="$(DEPLOYS_SPEED_JOB_SECONDS=3 DEPLOYS_SPEED_POLL=0.2 cli speed tick --once)"
expect "hang: a job over its limit is killed and the round ends" "$(grep -c 'killed: job over its limit' <<<"$out" | awk '$1 > 0 {print "yes"}'):$([ $((SECONDS - t1)) -lt 40 ] && echo fast)" "yes:fast"
expect "hang: the journal has kind error with the repo" "$(cat "$DEPLOYS_CONFIG"/speed-journal/*.jsonl | jq -s '[.[] | select(.kind == "error" and (.text | test("over its limit")) and .repo == "acme/web")] | length > 0')" true
rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/speed-state.json"; : > "$tmp/gh.log"
out="$(DEPLOYS_SPEED_JOB_SECONDS=100 DEPLOYS_SPEED_ROUND_SECONDS=3 DEPLOYS_SPEED_POLL=0.2 cli speed tick --once)"
expect "hang: a round over its limit is aborted" "$(grep -c 'round hung, aborted' <<<"$out" | awk '$1 > 0 {print "yes"}')" yes
s="$(cli speed status --json)"
expect "hang: the status says hung" "$(jq -r .outcome <<<"$s")" hung
expect "hang: the journal says Runde hing, abgebrochen" "$(cat "$DEPLOYS_CONFIG"/speed-journal/*.jsonl | grep -c 'Runde hing, abgebrochen' | awk '$1 > 0 {print "yes"}')" yes
rm -f "$tmp/merge-hang"
rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/speed-state.json"
touch "$tmp/gh-broken"
out="$(DEPLOYS_NOW=5000 cli speed tick --once)"
expect "backoff: GitHub error is counted with the next try" "$(grep -c 'GitHub was not read.*try 1, next in 30 s' <<<"$out")" 1
rm -rf "$DEPLOYS_CONFIG/locks"; out="$(DEPLOYS_NOW=5010 cli speed tick --once)"
expect "backoff: no new try inside the wait" "$(grep -c 'GitHub was not read' <<<"$out")" 0
rm -rf "$DEPLOYS_CONFIG/locks"; out="$(DEPLOYS_NOW=5100 cli speed tick --once)"
expect "backoff: the second failure waits longer" "$(grep -c 'try 2, next in 60 s' <<<"$out")" 1
expect "backoff: status carries a warning" "$(cli speed status --json | jq -r .warning.kind)" github
rm -f "$tmp/gh-broken"; rm -rf "$DEPLOYS_CONFIG/locks"; DEPLOYS_NOW=9000 cli speed tick --once >/dev/null
expect "backoff: reading again clears the warning" "$(cli speed status --json | jq -r '.warning')" null
cli speed off >/dev/null

cli prs set autoMerge off >/dev/null; cli prs set perRun 2 >/dev/null; cli prs set mergesPerRun 10 >/dev/null

# --- last (prs set last <regex>): matching pull requests wait while anything else is still to do ---
answer; rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json"; : > "$tmp/gh.log"
cli prs set autoResolve on >/dev/null; cli prs set autoMerge on >/dev/null; cli prs set perRun 0 >/dev/null
cli prs set last '(' >/dev/null 2>&1; expect "last: a broken pattern is refused" "$?" 2
cli prs set last '^feat/conflict$' >/dev/null
expect "last: kept in prs.json" "$(jq -r .last "$DEPLOYS_CONFIG/prs.json")" '^feat/conflict$'
out="$(DEPLOYS_PRS_FORCE=1 cli prs run --yes)"
expect "last: the matching PR waits while others are to do" "$(grep -cE 'acme/web#1[: ]' <<<"$out")" 0
expect "last: the others go on" "$(grep -cE 'acme/web#(8|2)[: ]' <<<"$out" | awk '$1 > 0 {print "yes"}')" yes
cli prs set last '' >/dev/null; expect "last: cleared" "$(jq -r .last "$DEPLOYS_CONFIG/prs.json")" ""
cli prs set autoMerge off >/dev/null; cli prs set perRun 2 >/dev/null

# --- the merge train (prs set train on): several merges per base, the base merged into each branch first ---
export DEPLOYS_PRS_TRAIN_WAIT=0
br feat/t1 t1.txt one; br feat/t2 t2.txt two; br feat/t3 a.txt "one from t3"; br feat/t4 t4.txt four
printf 'main again\n' > "$seed/m.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm "main moves again"; G -C "$seed" push -q origin main
t1="$(oid feat/t1)"
{ node 21 feat/t1 MERGEABLE CLEAN SUCCESS; node 22 feat/t2 MERGEABLE CLEAN null; node 23 feat/t3 CONFLICTING DIRTY null; node 24 feat/t4 MERGEABLE BEHIND null; } \
  | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json"; : > "$tmp/gh.log"; : > "$tmp/git.log"; : > "$tmp/claude.log"
cli prs set train on >/dev/null; cli prs set ignoreChecks on >/dev/null; cli prs set autoResolve on >/dev/null; cli prs set autoMerge on >/dev/null
cli prs set perRun 0 >/dev/null; cli prs set perDay 0 >/dev/null; cli prs set mergesPerRun 0 >/dev/null
out="$(DEPLOYS_PRS_FORCE=1 cli prs run --yes)"
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "train: both ready ones merged in one pass" "$(act merge 21),$(act merge 22)" "merged,merged"
expect "train: no 'one merge per base' skip" "$(grep -c 'another pull request was merged' <<<"$out")" 0
expect "train: main merged into each branch before its merge" \
  "$(G -C "$tmp/remotes/acme/web.git" merge-base --is-ancestor main feat/t1 && G -C "$tmp/remotes/acme/web.git" merge-base --is-ancestor main feat/t2 && echo yes)" yes
expect "train: merged at the commit just pushed, not the old head" \
  "$(grep -c "pr merge 21 --repo acme/web --merge --match-head-commit $(oid feat/t1)" "$tmp/gh.log"):$(grep -c "match-head-commit $t1" "$tmp/gh.log")" "1:0"
expect "train: a conflict resolved and merged in the same pass (checks ignored)" "$(act resolve 23),$(act merge 23)" "pushed,merged"
expect "train: a branch behind is brought up to date here and merged" "$(act resolve 24),$(act merge 24)" "pushed,merged"
expect "train: GitHub's update-branch is not needed" "$(grep -c 'update-branch' "$tmp/gh.log")" 0
expect "train: merge commits, never a rebase" "$(G -C "$tmp/remotes/acme/web.git" rev-list --parents -n1 feat/t2 | wc -w | tr -d ' '):$(grep -c 'rebase' "$tmp/git.log")" "3:0"
expect "train: never a force push" "$(grep -E 'push' "$tmp/git.log" | grep -cE -- '--force|-f |\+refs|\+HEAD')" 0
# GitHub has not seen the push yet: the merge is asked again
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in
  *"api graphql"*) cat "$tmp/answer.json" ;;
  *"pr merge"*) n="\$(cat "$tmp/merge-n" 2>/dev/null || echo 0)"; echo \$((n + 1)) > "$tmp/merge-n"; [ "\$n" -ge 1 ] && exit 0; echo "Head branch was modified" >&2; exit 1 ;;
  "auth git-credential"*) exit 0 ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
{ node 25 feat/t2 MERGEABLE CLEAN null; } | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json"
DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "train: a merge GitHub refused for a moment is asked again" "$(act merge 25):$(cat "$tmp/merge-n")" "merged:2"
expect "train: nothing to push when main is in the branch already" "$(act resolve 25)" ""

train_pass() {  # <node...> on stdin: one pass with fresh state and logs
  jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
  rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json"; : > "$tmp/gh.log"; : > "$tmp/git.log"; : > "$tmp/claude.log"
  DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null
  state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
}
pushes() { grep -c ' push ' "$tmp/git.log"; }
br feat/t5 t5.txt five; br feat/t6 a.txt "one from t6"; br feat/t7 t7.txt seven; br feat/t8 t8.txt eight
printf 'main once more\n' > "$seed/a.txt"; G -C "$seed" commit -qam "main moves a third time"; G -C "$seed" push -q origin main
# claude agents gives no answer: no push to a branch a session may be on
echo oops > "$tmp/agents.json"
train_pass < <(node 26 feat/t5 MERGEABLE CLEAN SUCCESS)
expect "train, agents unknown: no push" "$(pushes):$(act merge 26)" "0:merged"
echo '[]' > "$tmp/agents.json"
# autoResolve off (the default): the train still brings branches up to date, but no conflict is resolved here
cli prs set autoResolve off >/dev/null
train_pass < <(node 26 feat/t5 MERGEABLE CLEAN SUCCESS; node 27 feat/t6 MERGEABLE CLEAN SUCCESS)
expect "train, autoResolve off: no Claude, only the clean one pushed" "$(grep -c '^-p' "$tmp/claude.log"):$(pushes)" "0:1"
expect "train, autoResolve off: the clean one is merged" "$(act resolve 26):$(act merge 26)" "pushed:merged"
expect "train, autoResolve off: the conflict waits, not an attempt" "$(act resolve 27):$(skip 27)" ":conflicts with main and resolving on the Mac is off (autoResolve)"
cli prs set autoResolve on >/dev/null
# checks count: a pushed commit waits for them, and so does the next branch of that base
printf 'four\n' > "$seed/m4.txt"; G -C "$seed" add m4.txt; G -C "$seed" commit -qm "main moves a fourth time"; G -C "$seed" push -q origin main
cli prs set ignoreChecks off >/dev/null
train_pass < <(node 26 feat/t5 MERGEABLE CLEAN SUCCESS; node 28 feat/t7 MERGEABLE CLEAN SUCCESS)
expect "train, checks on: pushed, not merged before they ran" "$(act resolve 26):$(grep -c 'pr merge' "$tmp/gh.log")" "pushed:0"
expect "train, checks on: the next one of the base is left alone" "$(skip 28):$(pushes)" "another branch into main waits for its checks:1"
cli prs set mergeWithoutChecks on >/dev/null
train_pass < <(node 29 feat/t8 MERGEABLE CLEAN null)
expect "train, a repo without CI: pushed and merged" "$(act resolve 29):$(act merge 29)" "pushed:merged"
cli prs set mergeWithoutChecks off >/dev/null
cli prs set train off >/dev/null; cli prs set ignoreChecks off >/dev/null; cli prs set autoMerge off >/dev/null
cli prs set perRun 2 >/dev/null; cli prs set perDay 8 >/dev/null; cli prs set mergesPerRun 10 >/dev/null

# --- stacked pull requests: never merged into a base that was merged already ---
stacked() {  # <n> <branch> <base> <state of the base's own pull request> <its number>
  node "$1" "$2" MERGEABLE CLEAN SUCCESS | jq -c --arg b "$3" --arg s "$4" --argjson p "$5" '.baseRefName = $b | .createdAt = "2026-01-01T00:00:00Z"
    | .baseRef = {associatedPullRequests: {nodes: [{number: $p, state: $s, mergedAt: (if $s == "MERGED" then "2026-01-02T00:00:00Z" else null end)}]}}'
}
{ node 30 feat/parent MERGEABLE CLEAN SUCCESS
  stacked 31 feat/child feat/parent OPEN 30
  stacked 32 feat/orphan feat/old MERGED 29
  stacked 33 feat/dev-fix develop MERGED 28
  stacked 34 feat/top feat/open OPEN 27
} | jq -sc '.[].repository.defaultBranchRef = {name: "main"} | {data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json"; echo 1 > "$tmp/merge-n"
cli prs set autoMerge on >/dev/null
DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "stack: parent merged, its child waits in the same pass" "$(act merge 30):$(act merge 31):$(skip 31)" \
  "merged::its base feat/parent was merged in this pass: change the base to main"
expect "stack: a base merged earlier is reported, not merged" "$(cli prs --json | jq -r '.prs[] | select(.pr == 32) | "\(.state): \(.why)"')" \
  "blocked: its base feat/old is merged already (#29): change the base to main"
expect "stack: a long-lived base and an open one merge as before" "$(act merge 33),$(act merge 34),$(act merge 32)" "merged,merged,"
cli prs set autoMerge off >/dev/null

# --- readyDrafts: a draft is marked ready once; set back to draft, it stays one ---
printf '#!/bin/bash\necho "$*" >> "%s/gh.log"\ncase "$*" in *"api graphql"*) cat "%s/answer.json" ;; esac\n' "$tmp" "$tmp" > "$tmp/bin/gh"
node 40 feat/wip MERGEABLE DRAFT SUCCESS true | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json"; : > "$tmp/gh.log"
cli prs set autoMerge on >/dev/null; cli prs set readyDrafts on >/dev/null
DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null; DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null
expect "drafts: marked ready once, not again when it is a draft again" "$(grep -c '^pr ready 40' "$tmp/gh.log")" 1
cli prs set autoMerge off >/dev/null; cli prs set readyDrafts off >/dev/null

# --- the Claude notification text and merge errors (direct calls of the functions) ---
cat > "$tmp/fn-test.sh" <<'SH'
for f in prs_claude_down_text prs_merge_method prs_gh_merge; do eval "$(sed -n "/^$f()/,/^}/p" "$1")"; done
disk_de() { [ "$DE" = 1 ]; }
row='{"pr":7,"headOid":"abc","methods":["merge"]}'
DE=1; prs_claude_down_text "Claude is not available: You have hit your weekly limit"
DE=1; prs_claude_down_text "Claude is not available: not logged in"
DE=0; prs_claude_down_text "Claude is not available: you are signed out"
DE=0; prs_claude_down_text "Claude is not available: timed out"
gh() { case "$*" in "pr merge"*) echo "read tcp 1.2.3.4: connection reset by peer" >&2; return 1 ;; *) echo "$MERGED" ;; esac; }
MERGED=true; prs_gh_merge "$row" a/b; echo " rc=$?"
MERGED=false; prs_gh_merge "$row" a/b; echo " rc=$?"
gh() { case "$*" in "pr merge"*) echo "Pull request is part of a stack" >&2; return 1 ;; esac; }
prs_gh_merge "$row" a/b; echo " rc=$?"
DE=0; prs_claude_down_text "Claude is not available: no answer (signed out?)"
gh() { case "$*" in "pr merge"*) echo "policy refused for acme/timeouts and acme/fullstack" >&2; return 1 ;; *) echo false ;; esac; }
prs_gh_merge "$row" a/b; echo " rc=$?"
SH
res="$(bash "$tmp/fn-test.sh" lib/prsfix.sh 2>&1)"
expect "notify: German limit" "$(sed -n 1p <<<"$res" | cut -c1-15)" "Claude im Limit"
expect "notify: German signed out names it" "$(sed -n 2p <<<"$res" | cut -c1-21)" "Claude ist abgemeldet"
expect "notify: English, one language" "$(sed -n 3p <<<"$res")" "Claude is signed out. Conflicts wait. Click your account in Deploy Center to sign in."
expect "notify: no answer" "$(sed -n 4p <<<"$res" | cut -c1-31)" "Claude gave no answer. Conflict"
expect "merge: network error but merged = success" "$(sed -n 5p <<<"$res")" "merge"
expect "merge: network error, not merged: no attempt" "$(grep -c '^network: read tcp 1.2.3.4: connection reset by peer rc=1' <<<"$res")" 1
expect "notify: a probe with no answer is not called signed out" "$(grep -c '^Claude gave no answer' <<<"$res")" 2
expect "merge: repo names do not look like network or stack errors" "$(grep -c '^policy refused for acme/timeouts and acme/fullstack rc=1' <<<"$res")" 1
expect "merge: stack refusal is named" "$(grep -c 'stack: part of a stack, merge it in GitHub' <<<"$res")" 1

# --- ready during the conflict phase: merged before the next conflict; a pass cut off keeps what it did ---
br feat/r1 a.txt "one from r1"; br feat/r2 a.txt "one from r2"; br feat/done g.txt done
printf 'main for r\n' > "$seed/a.txt"; G -C "$seed" commit -qam "main moves for r"; G -C "$seed" push -q origin main
rm -f "$tmp/claude-mode"; echo '[]' > "$tmp/agents.json"
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in
  *"api graphql"*) n="\$(cat "$tmp/read-n" 2>/dev/null || echo 0)"; echo \$((n + 1)) > "$tmp/read-n"
    if [ "\$n" = 0 ]; then cat "$tmp/answer.json"; else cat "$tmp/answer2.json"; fi ;;
  *"pr merge"*|"auth git-credential"*) exit 0 ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
list() { jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}'; }
{ node 51 feat/r1 CONFLICTING DIRTY SUCCESS; node 52 feat/r2 CONFLICTING DIRTY SUCCESS; node 53 feat/done MERGEABLE BLOCKED PENDING; } | list > "$tmp/answer.json"
{ node 51 feat/r1 CONFLICTING DIRTY SUCCESS; node 52 feat/r2 CONFLICTING DIRTY SUCCESS; node 53 feat/done MERGEABLE CLEAN SUCCESS; } | list > "$tmp/answer2.json"
cli prs set autoResolve on >/dev/null; cli prs set autoMerge on >/dev/null; cli prs set perRun 0 >/dev/null; cli prs set perDay 0 >/dev/null
fresh() { rm -rf "$DEPLOYS_CONFIG/locks"; rm -f "$DEPLOYS_CONFIG/prs-state.json" "$tmp/read-n"; : > "$tmp/gh.log"; }
fresh; DEPLOYS_PRS_REFRESH=0 DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "ready meanwhile: merged before the next conflict" \
  "$(jq -r '[.lastRun.actions[] | "\(.kind) \(.pr)"] | join(", ")' <<<"$state")" "resolve 51, merge 53, resolve 52"
fresh; DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null
expect "ready meanwhile: the list is not read again within the pause" "$(cat "$tmp/read-n")" 1

# the budget of a pass: no further conflict once it is used up
br feat/r3 a.txt "one from r3"; br feat/r4 a.txt "one from r4"
printf 'main for slow\n' > "$seed/a.txt"; G -C "$seed" commit -qam "main moves again for r"; G -C "$seed" push -q origin main
cp "$tmp/bin/claude" "$tmp/claude.orig"
sed 's/^  -p) /  -p) sleep 2; /' "$tmp/claude.orig" > "$tmp/bin/claude"
{ node 54 feat/r3 CONFLICTING DIRTY SUCCESS; node 55 feat/r4 CONFLICTING DIRTY SUCCESS; } | list > "$tmp/answer.json"; cp "$tmp/answer.json" "$tmp/answer2.json"
fresh; DEPLOYS_PRS_BUDGET=1 DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "budget used up: one conflict, the next waits for the next pass" "$(act resolve 54):$(act resolve 55):$(skip 55)" \
  "pushed::this pass has run for 0 minutes; the next one goes on"

# cut off by its time limit: what it did is the last run, nothing stays "running"
br feat/r5 a.txt "one from r5"
printf 'main for cut\n' > "$seed/a.txt"; G -C "$seed" commit -qam "main moves once more for r"; G -C "$seed" push -q origin main
sed 's/^  -p) /  -p) sleep 60; /' "$tmp/claude.orig" > "$tmp/bin/claude"
{ node 53 feat/done MERGEABLE CLEAN SUCCESS; node 56 feat/r5 CONFLICTING DIRTY SUCCESS; } | list > "$tmp/answer.json"; cp "$tmp/answer.json" "$tmp/answer2.json"
fresh; DEPLOYS_SINGLE_LIMIT=8 DEPLOYS_PRS_FORCE=1 cli prs run --yes >/dev/null 2>&1
state="$(cat "$DEPLOYS_CONFIG/prs-state.json")"
expect "cut off: the last run is saved, marked aborted" "$(jq -c '[.lastRun.aborted, .running, has("run"), [.lastRun.actions[] | .pr]]' <<<"$state")" '[true,null,false,[53]]'
cp "$tmp/claude.orig" "$tmp/bin/claude"

[ "$fails" = 0 ] && echo "prs-tests: all ok" || echo "prs-tests: $fails failed"
[ "$fails" = 0 ]
