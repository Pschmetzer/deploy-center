#!/bin/bash
# Tests for what the local check does when GitHub says no: a refused merge is remembered, not built again every pass,
# and a status that cannot be set is said.
# Run: tests/prscheck-merge-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_NOTIFY=0
export DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_PRS_REMOTE="$tmp/remotes" DEPLOYS_PRS_BRAKE=""
export PRS_CLAUDE_PROBE='echo {"result":"OK"}'
export DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions" DEPLOYS_LAUNCH_DIR="$tmp/launch" DEPLOYS_PRSCHECK_STATUS_LOG="$tmp/status.log"
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/sessions" "$tmp/remotes/acme"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"

G() { git "$@"; }
G init -q --bare -b main "$tmp/remotes/acme/app.git"
seed="$tmp/seed"; G init -q -b main "$seed"
printf 'base\n' > "$seed/a.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm base
G -C "$seed" remote add origin "$tmp/remotes/acme/app.git"; G -C "$seed" push -q origin main
br() { G -C "$seed" checkout -q -b "$1" main; printf 'x\n' > "$seed/$2"; G -C "$seed" add -A; G -C "$seed" commit -qm "$1"
       G -C "$seed" push -q origin "$1"; G -C "$seed" checkout -q main; }
br feat/one one.txt; br feat/bad broken.txt; br feat/three three.txt
oid() { G -C "$tmp/remotes/acme/app.git" rev-parse "refs/heads/$1"; }

node() {  # node <n> <branch>: mergeable, but the CI rollup failed (no Actions)
  jq -nc --argjson n "$1" --arg b "$2" --arg oid "$(oid "$2")" \
    '{number: $n, title: "PR \($n)", url: "https://github.com/acme/app/pull/\($n)", isDraft: false, mergeable: "MERGEABLE",
      mergeStateStatus: "UNSTABLE", reviewDecision: null, baseRefName: "main", headRefName: $b, headRefOid: $oid,
      isCrossRepository: false, updatedAt: "2026-01-01T00:00:00Z",
      repository: {nameWithOwner: "acme/app", mergeCommitAllowed: true, squashMergeAllowed: true, rebaseMergeAllowed: false},
      commits: {nodes: [{commit: {statusCheckRollup: {state: "FAILURE"}}}]}}'
}
answer() { for a in "$@"; do node "${a%%:*}" "${a#*:}"; done | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"; }
answer 1:feat/one 2:feat/bad 3:feat/three
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in
  *"api graphql"*) cat "$tmp/answer.json" ;;
  *"pr merge"*) echo "GraphQL: At least 1 approving review is required (mergePullRequest)" >&2; exit 1 ;;
  "auth git-credential"*) exit 0 ;;
  *) exit 1 ;;
esac
SH
printf '#!/bin/sh\n[ "$1" = agents ] && { echo "[]"; exit 0; }\nexit 1\n' > "$tmp/bin/claude"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
cli() { bash ./deploys "$@"; }
answer 1:feat/one
cli prs set autoMerge on >/dev/null
cli prs check acme/app 'echo run >> "$HOME/builds"; true' >/dev/null
builds() { wc -l < "$HOME/builds" 2>/dev/null | tr -d ' '; }

out="$(cli prs run --yes)"
expect "refused merge: said" "$(grep -c 'approving review is required' <<<"$out")" 1
expect "refused merge: built once" "$(builds)" 1
out="$(cli prs run --yes)"
expect "next pass: not built again" "$(builds)" 1
expect "next pass: not merged again" "$(grep -c 'pr merge 1 ' "$tmp/gh.log")" 1
expect "next pass: the reason is listed" "$(grep -c 'skipped acme/app#1: not merged: gh pr merge: .*approving review' <<<"$out")" 1
out="$(DEPLOYS_PRSCHECK_MERGE_RETRY=0 cli prs run --yes)"
expect "after the wait: tried again" "$(builds)" 2

# No DEPLOYS_PRSCHECK_STATUS_LOG: the status goes to gh, which refuses it here. The pass goes on.
answer 3:feat/three
out="$(DEPLOYS_PRSCHECK_STATUS_LOG='' cli prs run --yes)"
expect "status refused: said" "$(grep -c 'could not set the status deploy-center/verify' <<<"$out")" 1
expect "status refused: the pass still tries the merge" "$(grep -c 'pr merge 3 ' "$tmp/gh.log")" 1

# A server error is no refusal: tried in every pass, never held.
answer 3:feat/three
sed -i.bak 's|GraphQL: At least 1 approving review is required (mergePullRequest)|HTTP 502|' "$tmp/bin/gh"
: > "$tmp/gh.log"
cli prs run --yes >/dev/null
expect "network error: not held, no refusal noted" "$(jq '.refused // {} | to_entries | map(select(.value.why | test("502"))) | length' "$DEPLOYS_CONFIG/prs-state.json")" 0
sed -i.bak 's|HTTP 502|GraphQL: At least 1 approving review is required (mergePullRequest)|' "$tmp/bin/gh"

# An error that names no rule: one more try, then it waits.
answer 2:feat/bad
sed -i.bak 's|GraphQL: At least 1 approving review is required (mergePullRequest)|GraphQL: Something went wrong|' "$tmp/bin/gh"
: > "$HOME/builds"
cli prs run --yes >/dev/null; cli prs run --yes >/dev/null; cli prs run --yes >/dev/null
expect "unknown error: tried twice, then held" "$(builds):$(grep -c 'pr merge 2 ' "$tmp/gh.log")" 2:2

# The check runs without this shell's tokens, and git in the kept clone runs no hook (a husky hooksPath, say).
br feat/env env.txt; answer 4:feat/env
clone="$(echo "$DEPLOYS_CONFIG"/prscheck/*app)"
printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$tmp" > "$clone/.git/hooks/post-checkout"; chmod +x "$clone/.git/hooks/post-checkout"
cli prs check acme/app 'echo "token=${FAKE_API_TOKEN:-none} key=${ANTHROPIC_API_KEY:-none}" > "$HOME/env-seen"' >/dev/null
FAKE_API_TOKEN=abc ANTHROPIC_API_KEY=abc cli prs run --yes >/dev/null
expect "check env: no token, no API key" "$(cat "$HOME/env-seen" 2>/dev/null)" "token=none key=none"
expect "clone: no hook runs" "$([ -e "$tmp/hook-ran" ] && echo ran || echo not)" not

# Another required check still runs: held a quarter of an hour, not six.
cp "$tmp/bin/gh" "$tmp/bin/gh.was"
sed -i.bak 's|^  \*"pr merge"\*).*|  *"pr merge"*) echo "Required status check \\"preview\\" is expected." >\&2; exit 1 ;;|' "$tmp/bin/gh"
br feat/pending pending.txt; answer 5:feat/pending
cli prs check acme/app 'true' >/dev/null
export DEPLOYS_NOW=1800000000
cli prs run --yes >/dev/null
out="$(cli prs run --yes)"
expect "pending check: held 15 minutes" "$(grep -c 'skipped acme/app#5: not merged: .*in 15 min' <<<"$out")" 1
expect "pending check: the list says why" "$(cli prs --json | jq -r '.prs[0].why' | grep -c '^merge refused: .*is expected')" 1
export DEPLOYS_NOW=1800000960
out="$(cli prs run --yes)"
expect "pending check: tried again after that" "$(grep -c 'pr merge 5 ' "$tmp/gh.log")" 2
unset DEPLOYS_NOW

# A base that wants linear history: squash instead.
sed -i.bak 's|^  \*"pr merge"\*).*|  *"pr merge"*"--squash"*) exit 0 ;;\
  *"pr merge"*) echo "This branch requires a linear history" >\&2; exit 1 ;;|' "$tmp/bin/gh"
br feat/linear linear.txt; answer 6:feat/linear
out="$(cli prs run --yes)"
expect "linear history: squashed" "$(grep -c 'merge acme/app#6: merged.*(squash)' <<<"$out")" 1

# A required review is said as that, not as waiting for the check.
jq -c '.data.search.nodes[0] += {reviewDecision: "REVIEW_REQUIRED", mergeStateStatus: "BLOCKED"}' "$tmp/answer.json" > "$tmp/a2" && mv "$tmp/a2" "$tmp/answer.json"
expect "review required: blocked with the reason" "$(cli prs --json | jq -r '.prs[0] | "\(.state): \(.why)"')" "blocked: a review is required"
mv "$tmp/bin/gh.was" "$tmp/bin/gh"

# A check that fails once and passes the second time blames nobody.
br feat/flaky flaky.txt; answer 7:feat/flaky
cli prs check acme/app 'if test -e flaky.txt && ! test -e "$HOME/flaked"; then touch "$HOME/flaked"; exit 1; fi' >/dev/null
out="$(cli prs run --yes)"
expect "flaky check: said" "$(grep -c '#7 passed on a second run' <<<"$out")" 1
expect "flaky check: no failure status, merge tried" "$(grep -c "^$(oid feat/flaky) failure" "$tmp/status.log"):$(grep -c 'pr merge 7 ' "$tmp/gh.log")" 0:1

# Which line of the log names the failure.
PRS_FILE=/dev/null CONFIG_DIR="$tmp/config" . lib/prscheck.sh
printf '0 errors so far\nnpm warn error-prone package\n FAIL  tests/a.test.ts > adds\nnote: done\n' > "$tmp/x.log"
expect "why: the FAIL line, not the noise" "$(prscheck_why "$tmp/x")" "FAIL  tests/a.test.ts > adds"

# An install is due when a package.json asks for something new, not when a script is renamed.
d="$tmp/hash"; mkdir -p "$d/packages/a"; printf '{"scripts":{"a":"x"},"dependencies":{"x":"1"}}' > "$d/packages/a/package.json"
h1="$(prscheck_lockhash "$d")"; printf '{"scripts":{"b":"y"},"dependencies":{"x":"1"}}' > "$d/packages/a/package.json"
h2="$(prscheck_lockhash "$d")"; printf '{"dependencies":{"x":"2"}}' > "$d/packages/a/package.json"
expect "install hash: workspace dependencies only" "$([ "$h1" = "$h2" ] && [ "$h2" != "$(prscheck_lockhash "$d")" ] && echo yes)" yes

# Claude's fix: its "RESULT: PASS" is not enough, the check is run again before the push.
SCAN_TOOLS=(Read "Bash(npm test*)")
sc_claude() { printf '%s\n' "${SCAN_TOOLS[@]}"; }
got="$(prscheck_claude "$tmp" prompt 'export npm_config_engine_strict=false; (cd web && npm run lint) && CI=1 npm run test && rm * | cat')"
expect "claude may run each part of the check, word for word" "$(printf '%s\n' "$got" | grep -c -x -F -e 'Bash(export npm_config_engine_strict=false)' -e 'Bash(npm run lint)' -e 'Bash(CI=1 npm run test)')" 3
expect "a part with a pattern or pipe is not allowed" "$(printf '%s\n' "$got" | grep -c 'rm ')" 0
expect "the list of others is as before" "${#SCAN_TOOLS[@]}" 2
mkdir -p "$tmp/wt"; : > "$tmp/wt/ok"
prscheck_why() { echo boom; }
prscheck_exec() { (cd "$1" && bash -c "$(jq -r .run <<<"$2")"); }
rc() { "$@" >/dev/null 2>&1 && echo 0 || echo 1; }
expect "verified: the check passes" "$(rc prscheck_verified "$tmp/wt" '{"run":"test -e ok"}' ok)" 0
expect "verified: a red check is said" "$(prscheck_verified "$tmp/wt" '{"run":"false"}' ok)" "the check still fails: boom"

[ "$fails" = 0 ] && echo "prscheck-merge-tests: all ok" || echo "prscheck-merge-tests: $fails failed"
[ "$fails" = 0 ]
