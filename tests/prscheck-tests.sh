#!/bin/bash
# Tests for the local check of `deploys prs` (lib/prscheck.sh): repos without CI, checked on this Mac, then merged.
# No network: a stand-in `gh` answers the search with made-up pull requests of acme/app (their CI "failed", as when
# GitHub Actions does not run) and logs merges; git runs against a bare repo in a temp folder.
# Run: tests/prscheck-tests.sh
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
  *"pr merge"*) exit 0 ;;
  *"pr create"*) echo "https://github.com/acme/app/pull/99" ;;
  "auth git-credential"*) exit 0 ;;
  *) exit 1 ;;
esac
SH
printf '#!/bin/sh\n[ "$1" = agents ] && { echo "[]"; exit 0; }\nexit 1\n' > "$tmp/bin/claude"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
cli() { bash ./deploys "$@"; }
merged() { grep -c "pr merge $1 " "$tmp/gh.log"; }

expect "without a local check: red CI is red" "$(cli prs --json | jq -r '.prs[0].state')" red
cli prs set autoMerge on >/dev/null
out="$(cli prs check acme/app 'test ! -e broken.txt' --batch 3)"
expect "check on: said" "$(grep -c 'checked on this Mac' <<<"$out")" 1
j="$(cli prs --json)"
expect "with a local check: queued, CI ignored" "$(jq -r '[.prs[].state] | unique | join(",")' <<<"$j")" queued
expect "summary counts queued" "$(jq '.summary.queued' <<<"$j")" 3

out="$(cli prs run --dry-run)"
expect "dry run: would check" "$(grep -c 'would check acme/app: #1, #2, #3' <<<"$out")" 1
expect "dry run: nothing merged" "$(grep -c 'pr merge' "$tmp/gh.log")" 0

# Pass 1: all three fail together (#2 is broken); the bisection finds #2: #1 passes and is merged, #2 is blamed.
out="$(cli prs run --yes)"
expect "pass 1: #1 merged" "$(merged 1)" 1
expect "pass 1: #2 not merged" "$(merged 2)" 0
expect "pass 1: success status on #1" "$(grep -c "^$(oid feat/one) success" "$tmp/status.log")" 1
expect "merge only with the checked head" "$(grep -c "pr merge 1 --repo acme/app --merge --match-head-commit $(oid feat/one)" "$tmp/gh.log")" 1
expect "pass 1: failure status on #2" "$(grep -c "^$(oid feat/bad) failure" "$tmp/status.log")" 1

# Pass 2: #1 is gone; #2 failed at this commit and is left out; #3 passes and is merged.
answer 2:feat/bad 3:feat/three
out="$(cli prs run --yes)"
expect "pass 2: #3 merged" "$(merged 3)" 1
expect "pass 2: #2 still not merged" "$(merged 2)" 0
expect "pass 2: #2 blamed once" "$(grep -c "^$(oid feat/bad) failure" "$tmp/status.log")" 1

# A base that fails by itself blames nobody.
printf 'x\n' > "$seed/broken.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm "main breaks"; G -C "$seed" push -q origin main
br feat/four four.txt
answer 4:feat/four
out="$(cli prs run --yes)"
expect "red base: nothing merged" "$(merged 4)" 0
expect "red base: no failure status on the pull request" "$(grep -c "^$(oid feat/four) failure" "$tmp/status.log")" 0
expect "red base: said" "$(grep -c 'check acme/app: main itself fails' <<<"$out")" 1

# A red base: the pull request that fixes it is merged, even when it is not the first.
br feat/five five.txt
G -C "$seed" checkout -q -b feat/fix main; G -C "$seed" rm -q broken.txt; G -C "$seed" commit -qm fix; G -C "$seed" push -q origin feat/fix; G -C "$seed" checkout -q main
answer 4:feat/four 5:feat/five 6:feat/fix
out="$(cli prs run --yes)"
expect "red base: the fix alone passes and is merged first" "$(merged 4)$(merged 5)$(merged 6)" 001
G -C "$seed" merge -q feat/fix; G -C "$seed" push -q origin main
answer 4:feat/four 5:feat/five
out="$(cli prs run --yes)"
expect "red base: once fixed, the others are merged" "$(merged 4)$(merged 5)" 11
# Alone in the queue behind one that still fails: the fix is found.
br feat/eight eight.txt
G -C "$seed" checkout -q -b feat/bad2 main; printf 'y\n' > "$seed/broken.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm bad2; G -C "$seed" push -q origin feat/bad2; G -C "$seed" checkout -q main
printf 'x\n' > "$seed/broken.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm "main breaks again"; G -C "$seed" push -q origin main
G -C "$seed" checkout -q -b feat/fix2 main; G -C "$seed" rm -q broken.txt; G -C "$seed" commit -qm fix2; G -C "$seed" push -q origin feat/fix2; G -C "$seed" checkout -q main
answer 7:feat/bad2 9:feat/fix2
out="$(cli prs run --yes)"
expect "red base: the fix behind a broken one is merged" "$(merged 9)" 1
expect "red base: the broken one is not" "$(merged 7)" 0
G -C "$seed" merge -q feat/fix2; G -C "$seed" push -q origin main
br feat/ten ten.txt
answer 10:feat/ten

# The brake holds the run.
out="$(DEPLOYS_PRS_BRAKE="swap 90%" cli prs run --yes)"
expect "brake: nothing merged" "$(merged 10)" 0
out="$(cli prs run --yes)"
expect "after the brake: merged" "$(merged 10)" 1

# Nothing here deploys: the code calls no deploy command, and a pass leaves no deploy behind.
expect "no deploy command in the local check" "$(grep -cE 'deploys (vercel|render) deploy|vercel deploy|_deploy |deploy_one' lib/prscheck.sh)" 0
expect "no deploy in the journal" "$(cat "$DEPLOYS_JOURNAL" 2>/dev/null | grep -c '"deploy')" 0

# The check of a repo, read from its package.json.
d="$tmp/detect"; mkdir -p "$d"
printf '{"scripts":{"build":"vite build","typecheck":"tsc -b","test":"vitest","dev":"vite"}}' > "$d/package.json"; : > "$d/package-lock.json"
expect "detect: typecheck, test, build in order" "$(bash -c '. lib/prscheck.sh; prscheck_detect "$1"' _ "$d" | jq -r .run)" \
  "export npm_config_engine_strict=false; npm run typecheck && CI=1 npm run test && npm run build"
expect "detect: npm ci with a lockfile" "$(bash -c '. lib/prscheck.sh; prscheck_detect "$1"' _ "$d" | jq -r .install)" "npm_config_engine_strict=false; npm ci"
printf '{"scripts":{"test":"echo \\"Error: no test specified\\" && exit 1"}}' > "$d/package.json"
expect "detect: the npm placeholder test is no check: merged when clean" "$(bash -c '. lib/prscheck.sh; prscheck_detect "$1"' _ "$d" | jq -r .run)" true
rm -f "$d/package.json"; mkdir -p "$d/web"; printf '{"scripts":{"build":"vite build"}}' > "$d/web/package.json"
expect "detect: a folder's package.json without one in the root" "$(bash -c '. lib/prscheck.sh; prscheck_detect "$1"' _ "$d" | jq -r .run)" \
  "export npm_config_engine_strict=false; (cd web && npm run build)"
rm -rf "$d/web"
expect "detect: nothing to run: merged when clean" "$(bash -c '. lib/prscheck.sh; prscheck_detect "$1"' _ "$d" | jq -r .run)" true
: > "$d/Package.swift"
expect "detect: Swift" "$(bash -c '. lib/prscheck.sh; prscheck_detect "$1"' _ "$d" | jq -r .run)" "export npm_config_engine_strict=false; swift build && swift test"

# A red pull request: Claude fixes it on its branch with a new commit; nothing is closed, the branch keeps its history.
br feat/red2 broken.txt
cat > "$tmp/bin/claude" <<'SH'
#!/bin/bash
case "$1" in -p) rm -f broken.txt; echo '{"result":"Removed it.\nRESULT: PASS"}' ;; *) exit 1 ;; esac
SH
chmod +x "$tmp/bin/claude"
before="$(oid feat/red2)"
answer 11:feat/red2
out="$(cli prs run --yes)"
expect "red, claude agents without an answer: nothing pushed" "$(oid feat/red2)" "$before"
sed -i.bak 's/^case "$1" in -p)/case "$1" in agents) echo "[]" ;; -p)/' "$tmp/bin/claude"; chmod +x "$tmp/bin/claude"
answer 11:feat/red2
out="$(cli prs run --yes)"
expect "red: not merged" "$(merged 11)" 0
expect "red: a fix commit on top of the branch" "$(G -C "$tmp/remotes/acme/app.git" merge-base --is-ancestor "$before" feat/red2 && [ "$(oid feat/red2)" != "$before" ] && echo yes)" yes
expect "red: never closed" "$(grep -c '^close' "$tmp/status.log")" 0
answer 11:feat/red2
out="$(cli prs run --yes)"
expect "red: after the fix, checked again and merged" "$(merged 11)" 1

# A red base that no waiting pull request fixes: Claude fixes the base on its own branch and a pull request is opened.
printf 'x\n' > "$seed/broken.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm "main breaks for good"; G -C "$seed" push -q origin main
br feat/twelve twelve.txt
answer 12:feat/twelve
out="$(cli prs run --yes)"
expect "base fix: said" "$(grep -c 'Claude fixes main itself' <<<"$out")" 1
expect "base fix: a branch with the fix" "$(G -C "$tmp/remotes/acme/app.git" for-each-ref --format=x 'refs/heads/deploy-center/fix-main-*' | wc -l | tr -d ' ')" 1
expect "base fix: a pull request opened" "$(grep -c 'pr create --repo acme/app --base main --head deploy-center/fix-main-' "$tmp/gh.log")" 1
expect "base fix: #12 not blamed" "$(grep -c "^$(oid feat/twelve) failure" "$tmp/status.log")" 0
out="$(cli prs run --yes)"
expect "base fix: once per base commit" "$(grep -c 'pr create' "$tmp/gh.log")" 1

# Drafts, with readyDrafts on: marked ready.
br feat/draft draft.txt
node 13 feat/draft | jq -c '.isDraft = true' | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: 1, nodes: .}}}' > "$tmp/answer.json"
cli prs run --yes >/dev/null
expect "draft: left alone by default" "$(grep -c 'pr ready 13' "$tmp/gh.log")" 0
cli prs set readyDrafts on >/dev/null
cli prs run --yes >/dev/null
expect "draft: marked ready with readyDrafts on" "$(grep -c 'pr ready 13 --repo acme/app' "$tmp/gh.log")" 1
answer 13:feat/draft

# off also removes the rule `auto` added on GitHub (a stand-in gh lists it as id 7 and logs the DELETE).
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in
  *"api graphql"*) cat "$tmp/answer.json" ;;
  "api --paginate repos/acme/app/rulesets?per_page=100 --jq"*) echo 7 ;;
  "api -X DELETE repos/acme/app/rulesets/7") exit 0 ;;
  "api repos/acme/app --jq"*) echo main ;;
  *) exit 1 ;;
esac
SH
cli prs check acme/app off >/dev/null
expect "check off" "$(cli prs --json | jq -r '.prs[0].state')" red
expect "check off: the rule on GitHub goes too" "$(grep -c '^api -X DELETE repos/acme/app/rulesets/7$' "$tmp/gh.log")" 1
# The rules cannot be read: off says the rule may stay instead of nothing.
sed -i.bak 's|^  "api --paginate repos/acme/app/rulesets.*$|  "api --paginate"*) exit 1 ;;|' "$tmp/bin/gh"
cli prs check acme/app on >/dev/null 2>&1 || true
out="$(cli prs check acme/app off 2>&1)"
expect "check off: a failed rule lookup is reported" "$(printf '%s\n' "$out" | grep -c 'may stay')" 1

# auto changes nothing without --yes: no local check, no rule.
out="$(cli prs check auto)"
expect "auto without --yes: lists the repo" "$(printf '%s\n' "$out" | grep -c 'acme/app')" 1
expect "auto without --yes: no local check" "$(jq -r '.localCheck["acme/app"] // "none"' "$DEPLOYS_CONFIG/prs.json")" none
expect "auto without --yes: no rule" "$(grep -c 'POST repos/acme/app/rulesets' "$tmp/gh.log")" 0
cli prs check auto --yes >/dev/null
expect "auto --yes: the local check is set" "$(jq -r '.localCheck["acme/app"] | type' "$DEPLOYS_CONFIG/prs.json")" object

[ "$fails" = 0 ] && echo "prscheck-tests: all ok" || echo "prscheck-tests: $fails failed"
[ "$fails" = 0 ]
