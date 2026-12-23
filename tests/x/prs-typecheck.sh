#!/bin/bash
# A pull request whose conflict was resolved is merged only after a preview build of it (lib/prstypecheck.sh).
# No network: stand-ins for gh, claude, curl and the preview; a real git merge and push against a bare repo.
. "$(dirname "$0")/lib.sh"
set +e
exec </dev/null
export HOME="$tmp/home" DEPLOYS_NOTIFY=0 DEPLOYS_PRS_REMOTE="$tmp/remotes" DEPLOYS_PRS_BRAKE="" DEPLOYS_PRS_TRAIN_WAIT=0
export PRS_CLAUDE_PROBE='echo {"result":"OK"}' PRS_CLAUDE_EMAIL=a@example.com DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions"
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com GIT_CONFIG_NOSYSTEM=1
export DEPLOYS_PRS_PREVIEW="$tmp/preview" DEPLOYS_NOW=1000000
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/sessions" "$tmp/remotes/acme"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
repos() { printf '{"web-app":{"org":"Acme","repo":"Web","ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"; }
repos
R="$tmp/remotes/acme/web.git"; seed="$tmp/seed"
git init -q --bare -b main "$R"; git init -q -b main "$seed"; printf 'one\n' > "$seed/a.txt"
git -C "$seed" add -A; git -C "$seed" commit -qm base; git -C "$seed" remote add origin "$R"; git -C "$seed" push -q origin main
git -C "$seed" checkout -q -b feat/c; printf 'branch\n' > "$seed/a.txt"; git -C "$seed" commit -qam c; git -C "$seed" push -q origin feat/c
git -C "$seed" checkout -q main; printf 'main\n' > "$seed/a.txt"; git -C "$seed" commit -qam m; git -C "$seed" push -q origin main
head_() { git -C "$R" rev-parse refs/heads/feat/c; }

answer() {  # answer <mergeable> <mergeState>: the one pull request at its head now
  jq -n --arg m "$1" --arg s "$2" --arg o "$(head_)" '{data: {viewer: {login: "octo"}, search: {issueCount: 1, nodes: [
    {number: 1, title: "PR 1", url: "https://github.com/acme/web/pull/1", isDraft: false, mergeable: $m, mergeStateStatus: $s,
     reviewDecision: null, baseRefName: "main", headRefName: "feat/c", headRefOid: $o, isCrossRepository: false,
     updatedAt: "2026-01-01T00:00:00Z", repository: {nameWithOwner: "acme/web", mergeCommitAllowed: true, squashMergeAllowed: true, rebaseMergeAllowed: false},
     commits: {nodes: [{commit: {statusCheckRollup: {state: "SUCCESS"}}}]}}]}}}' > "$tmp/answer.json"
}
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
case "\$*" in
  *"api graphql"*) cat "$tmp/answer.json" ;;
  *"pr merge"*) echo "\$*" >> "$tmp/merge.log" ;;
  "auth git-credential"*) exit 0 ;;
  *) exit 1 ;;
esac
SH
cat > "$tmp/bin/claude" <<SH
#!/bin/bash
case "\$1" in
  agents) echo '[]' ;;
  -p) if [ -n "\$(grep -rlE '^<<<<<<<' . --exclude-dir=.git)" ]; then
        for f in \$(grep -rlE '^<<<<<<<' . --exclude-dir=.git); do perl -i -ne '\$b = 1 if /^[|]{7}/; \$b = 0 if /^=======/; print unless \$b || /^(<<<<<<<|=======|>>>>>>>)/' "\$f"; done
      else echo fixed >> fix.txt; fi
      echo '{"result":"RESULT: PASS"}' ;;
esac
SH
cat > "$tmp/preview" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/preview.log"
case "\$1" in
  start) [ ! -f "$tmp/start-broken" ] || { echo "Error: nope" >&2; exit 1; }; echo '{"id":"dpl_1"}' ;;
  status) cat "$tmp/phase" ;;
  logs) echo "src/x.ts(3,1): error TS2304: Cannot find name 'y'" ;;
esac
SH
cat > "$tmp/bin/curl" <<SH
#!/bin/bash
cat >/dev/null
for a in "\$@"; do case "\$a" in @*) jq -r .text "\${a#@}" >> "$tmp/curl.log" ;; esac; done
printf '%s\n200' '{"claude_code_session_url":"https://claude.ai/code/session_t"}'
SH
chmod +x "$tmp/bin/"* "$tmp/preview"; export PATH="$tmp/bin:$PATH"
cli() { bash ./deploys "$@"; }
rec="$DEPLOYS_CONFIG/prs-typecheck/acme_web__1.json"
merges() { cat "$tmp/merge.log" 2>/dev/null | grep -c . || true; }
starts() { cat "$tmp/preview.log" 2>/dev/null | grep -c "^start " || true; }
pass() { out="$(cli prs run --yes 2>&1)"; }
reset() { rm -rf "$tmp/merge.log" "$tmp/preview.log" "$tmp/curl.log" "$DEPLOYS_CONFIG/prs-state.json" "$DEPLOYS_CONFIG/prs-typecheck"; answer MERGEABLE CLEAN; }
marked() { reset; mkdir -p "${rec%/*}"; jq -n --arg s "$(head_)" '{sha:$s, state:"new"}' > "$rec"; }

expect "on by default" "$(cli prs set perRun 0 >/dev/null; jq -r .cloudTypecheck "$DEPLOYS_CONFIG/prs.json")" true
cli prs set autoResolve on >/dev/null; cli prs set autoMerge on >/dev/null; cli prs set ignoreChecks on >/dev/null

# a conflict resolved in the merge train is not merged at once
answer CONFLICTING DIRTY; pass
expect "resolved and pushed" "$(git -C "$R" show feat/c:a.txt | tr '\n' '|')" "branch|main|"
expect "not merged in the same pass" "$(merges)" 0
expect "the preview is of the pushed head, on its branch" "$(grep '^start ' "$tmp/preview.log")" "start web-app $(head_) feat/c"
answer MERGEABLE CLEAN; echo building > "$tmp/phase"; pass
expect "building: held" "$(merges):$(starts)" 0:1
expect "building: says why" "$(grep -c 'waits for its preview build' <<<"$out")" 1
echo ready > "$tmp/phase"; pass
expect "green: merged" "$(merges)" 1
expect "green: nothing left to check" "$([ -f "$rec" ] || echo gone)" gone

# red, no routine: Claude here fixes the branch, the new head is built again
marked; pass; echo failed > "$tmp/phase"; old="$(head_)"; pass
expect "red: not merged" "$(merges)" 0
expect "red: fixed on the branch" "$(git -C "$R" show feat/c:fix.txt 2>/dev/null)" fixed
answer MERGEABLE CLEAN; pass
expect "the fixed head is built again" "$(grep -c "^start web-app $(head_) " "$tmp/preview.log"):$([ "$old" != "$(head_)" ] && echo moved)" 1:moved

# red with the routine set up: handed over with the build error
export DEPLOYS_PRS_ROUTINE_TOKEN=sk-ant-oat01-SECRET
cli prs set cloudResolve on >/dev/null; cli prs cloud routine trig_t1 >/dev/null
marked; echo failed > "$tmp/phase"; pass; pass; pass
expect "routine: not merged" "$(merges)" 0
expect "routine: gets the build error, once" "$(grep -c 'error TS2304' "$tmp/curl.log")" 1
cli prs set cloudResolve off >/dev/null

# nothing to wait for: merged as before
rm -f "$DEPLOYS_CONFIG/vercel-repos.json"; marked; pass; expect "no Vercel project: merged" "$(merges):$(starts)" 1:0; repos
: > "$tmp/start-broken"; marked; pass; expect "start failed: merged" "$(merges)" 1; rm -f "$tmp/start-broken"
marked; echo building > "$tmp/phase"; pass; DEPLOYS_NOW=1007199 pass; expect "not yet 2 hours: held" "$(merges)" 0
DEPLOYS_NOW=1007200 pass; expect "no result after 2 hours: merged" "$(merges)" 1
marked; cli prs set train off >/dev/null; pass; expect "without the train: held too" "$(merges):$(starts)" 0:1
marked; cli prs set cloudTypecheck off >/dev/null; pass; expect "switched off: merged" "$(merges):$(starts)" 1:0
cli prs set cloudTypecheck on >/dev/null; cli prs set train on >/dev/null

# a clean merge is not checked
git -C "$seed" checkout -q main; git -C "$seed" pull -q origin main; printf 'x\n' > "$seed/other.txt"; git -C "$seed" add -A; git -C "$seed" commit -qm o; git -C "$seed" push -q origin main
reset; pass; expect "clean merge: merged, no preview" "$(merges):$(starts)" 1:0
[ "$fails" = 0 ]
