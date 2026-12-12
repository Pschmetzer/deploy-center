#!/bin/bash
# Tests for large groups in the local check of `deploys prs` (lib/prscheck.sh, lib/prs.sh):
#   1. one build per large group (batch 50 by default, up to 200), a red group is bisected, not checked one by one;
#   2. every open pull request is listed, past 100 and past GitHub's 1000 search results (per repo);
#   3. each base on its own: a red feature branch does not hold the pull requests against main;
#   4. a pull request opened after the base broke is tried as its fix in the next pass.
# No network: a stand-in `gh` answers the search with made-up pull requests of acme/big; git runs against a bare repo.
# Run: tests/prscheck-groups-tests.sh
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
bare="$tmp/remotes/acme/big.git"; G init -q --bare -b main "$bare"
seed="$tmp/seed"; G init -q -b main "$seed"
printf 'base\n' > "$seed/a.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm base
G -C "$seed" remote add origin "$bare"; G -C "$seed" push -q origin main
br() {  # br <branch> <file> [<from>]: a branch off <from> (main) that adds <file>
  G -C "$seed" checkout -q -b "$1" "${3:-main}"; printf '%s\n' "$1" > "$seed/$2"; G -C "$seed" add -A; G -C "$seed" commit -qm "$1"
  G -C "$seed" push -q origin "$1"; G -C "$seed" checkout -q main
}
oid() { G -C "$bare" rev-parse "refs/heads/$1"; }

node() {  # node <n> <branch> [<base>]: mergeable, the CI rollup failed (no Actions)
  jq -nc --argjson n "$1" --arg h "$2" --arg b "${3:-main}" --arg oid "$(oid "$2" 2>/dev/null || echo 0)" \
    '{number: $n, title: "PR \($n)", url: "https://github.com/acme/big/pull/\($n)", isDraft: false, mergeable: "MERGEABLE",
      mergeStateStatus: "UNSTABLE", reviewDecision: null, baseRefName: $b, headRefName: $h, headRefOid: $oid,
      isCrossRepository: false, updatedAt: "2026-01-01T00:00:00Z",
      repository: {nameWithOwner: "acme/big", mergeCommitAllowed: true, squashMergeAllowed: true, rebaseMergeAllowed: false},
      commits: {nodes: [{commit: {statusCheckRollup: {state: "FAILURE"}}}]}}'
}
answer() {  # answer <n>:<branch>[:<base>] ...
  local a n h b
  for a in "$@"; do
    n="${a%%:*}"; h="${a#*:}"; b=main
    case "$h" in *:*) b="${h#*:}"; h="${h%%:*}" ;; esac
    node "$n" "$h" "$b"
  done | jq -sc '{data: {viewer: {login: "octo"}, search: {issueCount: length, nodes: .}}}' > "$tmp/answer.json"
}

cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in
  *"api graphql"*)
    # Paged answers when $tmp/pages/ has them: page-<cursor>.json (page-.json is the first), per repo with repo:x/y.
    if [ -d "$tmp/pages" ]; then
      after=""; repo=""; desc=""
      for a in "\$@"; do case "\$a" in after=*) after="\${a#after=}" ;; q=*repo:*) repo="\${a##*repo:}"; repo="\${repo//\//_}" ;; esac; done
      for a in "\$@"; do case "\$a" in q=*created-desc*) desc="desc-" ;; esac; done
      [ -f "$tmp/pages/\${repo:+\$repo-}\${desc}fail-\$after" ] && { echo "HTTP 502" >&2; exit 1; }
      cat "$tmp/pages/\${repo:+\$repo-}\${desc}page-\$after.json"; exit 0
    fi
    cat "$tmp/answer.json" ;;
  *"pr merge"*) [ -f "$tmp/merge-fails" ] && { echo "merge refused" >&2; exit 1; }; exit 0 ;;
  *"pr create"*) echo "https://github.com/acme/big/pull/999" ;;
  "auth git-credential"*) exit 0 ;;
  *) exit 1 ;;
esac
SH
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/claude"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
cli() { bash ./deploys "$@"; }
merged() { grep -c "pr merge $1 " "$tmp/gh.log"; }
runs() { wc -l < "$tmp/runs" 2>/dev/null | tr -d ' ' || echo 0; }
lib() { bash -c '. lib/prscheck.sh; '"$1" _ "${@:2}"; }

# --- 1. batch: 50 by default, 1 to 200, old entries (batch 5 written as the default) get the new default.
expect "batch: default 50" "$(lib 'prscheck_batch "$1"' '{"run":"x"}')" 50
expect "batch: an old entry with batch 5 gets the default" "$(lib 'prscheck_batch "$1"' '{"run":"x","batch":5}')" 50
expect "batch: an old entry with another batch keeps it" "$(lib 'prscheck_batch "$1"' '{"run":"x","batch":12}')" 12
expect "batch: 5 set on purpose stays" "$(lib 'prscheck_batch "$1"' '{"run":"x","batch":5,"batchSet":true}')" 5
cli prs set autoMerge on >/dev/null
expect "batch: 200 accepted" "$(cli prs check acme/big true --batch 200 >/dev/null 2>&1 && jq -c '.localCheck["acme/big"] | [.batch, .batchSet]' "$DEPLOYS_CONFIG/prs.json")" "[200,true]"
expect "batch: 201 refused" "$(cli prs check acme/big true --batch 201 >/dev/null 2>&1; echo $?)" 1
expect "batch: 0 refused" "$(cli prs check acme/big true --batch 0 >/dev/null 2>&1; echo $?)" 1
out="$(cli prs check acme/big "echo run >> '$tmp/runs'; test ! -e broken.txt || { echo \"error: broken.txt is there\"; exit 1; }")"
expect "batch: without --batch, the default is said" "$(grep -c 'up to 50 together' <<<"$out")" 1
expect "batch: without --batch, none stored" "$(jq -c '.localCheck["acme/big"] | has("batch")' "$DEPLOYS_CONFIG/prs.json")" false
expect "help: --batch 1 to 200" "$(cli prs check acme/big true --batch x 2>&1 | grep -c '1 to 200')" 1

# A group of 12, #6 broken: one build for all, then a bisection (not twelve builds). #1-#5 merged, #6 blamed.
specs=()
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  if [ "$i" = 6 ]; then br "g$i" broken.txt; else br "g$i" "g$i.txt"; fi
  specs+=("$i:g$i")
done
answer "${specs[@]}"
out="$(cli prs run --yes)"
expect "bisect: #1-#5 merged" "$(for i in 1 2 3 4 5; do merged "$i"; done | tr -d '\n')" 11111
expect "bisect: #6 not merged" "$(merged 6)" 0
expect "bisect: failure status on #6 only" "$(grep -c ' failure$' "$tmp/status.log")$(grep -c "^$(oid g6) failure" "$tmp/status.log")" 11
expect "bisect: #7-#12 wait for the next pass" "$(for i in 7 8 9 10 11 12; do merged "$i"; done | tr -d '\n')" 000000
# 12 fails, 6 fails, 3 passes, 4 passes, 5 passes: 5 builds (one by one it would be up to 12).
expect "bisect: about log2(n) builds" "$(runs)" 5
expect "bisect: the reason is the failing run's" "$(grep -c 'check acme/big#6: failed – .*broken' <<<"$out")" 1

# A green group: one build.
: > "$tmp/runs"
answer 7:g7 8:g8 9:g9 10:g10 11:g11 12:g12
cli prs run --yes >/dev/null
expect "green group: one build" "$(runs)" 1
expect "green group: all merged" "$(for i in 7 8 9 10 11 12; do merged "$i"; done | tr -d '\n')" 111111

# --- 3. each base on its own: #20 is stacked on feat/stack, which fails; #21 against main still goes.
br feat/stack broken.txt; br s20 s20.txt feat/stack; br m21 m21.txt
answer 20:s20:feat/stack 21:m21
: > "$tmp/runs"
out="$(cli prs run --yes)"
expect "bases: #21 on main merged though the oldest is on a red base" "$(merged 21)" 1
expect "bases: #20 not merged, not blamed" "$(merged 20)$(grep -c "^$(oid s20) failure" "$tmp/status.log")" 00
expect "bases: the red base is named" "$(grep -c 'check acme/big: feat/stack itself fails the check' <<<"$out")" 1
expect "bases: no fix pull request for a feature branch" "$(grep -c 'pr create' "$tmp/gh.log")" 0
out="$(cli prs run --dry-run)"
expect "bases: dry run checks main too" "$(grep -c 'would check acme/big: #21 on main' <<<"$out")" 1
answer 20:s20:feat/stack
: > "$tmp/runs"
out="$(cli prs run --yes)"
expect "bases: a known red base costs no build in the next pass" "$(runs)" 0
expect "bases: its pull requests wait, with the reason" "$(grep -c 'skipped acme/big#20: feat/stack itself fails.*fixes it yet' <<<"$out")" 1

# --- 4. main breaks; four wait (batch 2). The pull request that fixes it is opened later and tried in the next pass.
cli prs check acme/big "echo run >> '$tmp/runs'; test ! -e broken.txt || { echo \"error: broken.txt is there\"; exit 1; }" --batch 2 >/dev/null
for i in 31 32 33 34; do br "w$i" "w$i.txt"; done
printf 'x\n' > "$seed/broken.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm "main breaks"; G -C "$seed" push -q origin main
answer 31:w31 32:w32 33:w33 34:w34
out="$(cli prs run --yes)"
expect "fix: main is red, nobody blamed" "$(grep -c "check acme/big: main itself fails" <<<"$out")$(grep -c ' failure$' "$tmp/status.log")" 11
expect "fix: the text says yet" "$(grep -c 'no waiting pull request fixes it yet' <<<"$out")$(grep -c 'fixes it;' <<<"$out")" 10
cli prs run --yes >/dev/null   # the fourth is tried alone; still red
G -C "$seed" checkout -q -b fix-main main; G -C "$seed" rm -q broken.txt; G -C "$seed" commit -qm "fix main"; G -C "$seed" push -q origin fix-main; G -C "$seed" checkout -q main
answer 31:w31 32:w32 33:w33 34:w34 40:fix-main
: > "$tmp/runs"
out="$(cli prs run --dry-run)"
expect "fix: dry run would try the new one" "$(grep -c 'would try acme/big: #40 alone on main' <<<"$out")" 1
out="$(cli prs run --yes)"
expect "fix: the new pull request, outside the batch, makes main pass and is merged" "$(merged 40)$(grep -c '#40 makes main pass again' <<<"$out")" 11
expect "fix: one build for it" "$(runs)" 1
expect "fix: the others not merged on the red base" "$(for i in 31 32 33 34; do merged "$i"; done | tr -d '\n')" 0000

# --- Review fixes for a red base. main is fixed, then breaks again; #51 waits.
G -C "$seed" merge -q fix-main; G -C "$seed" push -q origin main
br v51 v51.txt
printf 'x\n' > "$seed/broken.txt"; G -C "$seed" add -A; G -C "$seed" commit -qm "main breaks again"; G -C "$seed" push -q origin main
red2="$(oid main)"
answer 51:v51
basefixed() { jq -r --arg s "$red2" '[(.basefix["acme/big"] // [])[] | select(.sha == $s)] | length' "$DEPLOYS_CONFIG/prs-state.json"; }
# Claude signed out when main is found red: no base fix, and none counted.
out="$(PRS_CLAUDE_PROBE='echo {}' cli prs run --yes)"
expect "basefix: Claude down: main found red" "$(grep -c 'check acme/big: main itself fails' <<<"$out")" 1
expect "basefix: Claude down: not counted as tried" "$(basefixed)" 0
# Claude is back in the next pass: the fix is asked for, though main is known red and #51 was tried.
: > "$tmp/runs"
out="$(cli prs run --yes)"
expect "basefix: asked for once Claude is back" "$(grep -c 'Claude fixes main itself' <<<"$out")$(basefixed)" 11
expect "basefix: one build, for the base's log" "$(runs)" 1
out="$(cli prs run --yes)"
expect "basefix: not again at the same commit" "$(grep -c 'Claude fixes main itself' <<<"$out")" 0
# Another check command: the red base found with the old one is checked again.
cli prs check acme/big ": v2; echo run >> '$tmp/runs'; test ! -e broken.txt || { echo \"error: broken.txt is there\"; exit 1; }" --batch 2 >/dev/null
: > "$tmp/runs"
out="$(cli prs run --yes)"
expect "config: a new command checks the red base again" "$(grep -c 'check acme/big: main itself fails' <<<"$out")" 1
# A new push to #51 that fixes main: a new head, tried though #51 was tried; GitHub refuses the merge once.
G -C "$seed" checkout -q v51; G -C "$seed" merge -q --no-edit main; G -C "$seed" rm -q broken.txt; G -C "$seed" commit -qm "v51 fixes main"
G -C "$seed" push -q origin v51; G -C "$seed" checkout -q main
answer 51:v51
: > "$tmp/merge-fails"
out="$(cli prs run --yes)"
expect "new head: tried again and passes" "$(grep -c '#51 makes main pass again' <<<"$out")" 1
expect "merge refused: still a candidate" "$(jq -r --arg k "acme/big#51:$(oid v51)" '.redBase["acme/big@main"].tried | index($k) == null' "$DEPLOYS_CONFIG/prs-state.json")" true
rm -f "$tmp/merge-fails"
out="$(cli prs run --yes)"
expect "merge refused: merged in the next pass" "$(grep -c '#51 makes main pass again' <<<"$out")$(grep -c 'merge acme/big#51: merged' <<<"$out")" 11

# --- 2. listing: past 100 (pages) and past GitHub's 1000 search results (per repo), each pull request once.
mkdir -p "$tmp/pages"
mk() {  # mk <file> <from> <to> <issueCount> <next cursor or ""> [<repo>]
  seq "$2" "$3" | jq -sc --argjson c "$4" --arg next "$5" --arg r "${6:-acme/big}" '{data: {viewer: {login: "octo"},
    search: {issueCount: $c, pageInfo: {hasNextPage: ($next != ""), endCursor: $next},
      nodes: [.[] | {number: ., title: "PR \(.)", url: "https://github.com/\($r)/pull/\(.)", isDraft: false, mergeable: "MERGEABLE",
        mergeStateStatus: "CLEAN", reviewDecision: null, baseRefName: "main", headRefName: "b\(.)", headRefOid: "0",
        isCrossRepository: false, updatedAt: "2026-01-01T00:00:00Z",
        repository: {nameWithOwner: $r, mergeCommitAllowed: true, squashMergeAllowed: true, rebaseMergeAllowed: false},
        commits: {nodes: [{commit: {statusCheckRollup: {state: "SUCCESS"}}}]}}]}}}' > "$tmp/pages/$1"
}
mk page-.json 1 100 250 c1; mk page-c1.json 101 200 250 c2; mk page-c2.json 200 250 250 ""
: > "$tmp/gh.log"; j="$(cli prs --json)"
expect "list: 250 open pull requests, not 100" "$(jq '.summary.open' <<<"$j")" 250
expect "list: one at a page edge is listed once" "$(jq '[.prs[] | select(.pr == 200)] | length' <<<"$j")" 1
expect "list: sorted oldest first in the search, so new ones are not skipped" "$(grep -c 'sort:created-asc' "$tmp/gh.log")" 3
# More than GitHub's search gives (here: two pages allowed): each repo read on its own.
rm -f "$tmp/pages/"*
mk page-.json 1 100 300 c1; mk page-c1.json 101 200 300 c2
mk acme_big-page-.json 1 100 300 c1; mk acme_big-page-c1.json 101 200 300 c2
j="$(PRS_PAGES=2 cli prs --json)"
expect "list: capped search: read per repo" "$(grep -c 'repo:acme/big' "$tmp/gh.log")" 2
# A repo whose pull requests are all newer than the oldest 1000 is found among the newest; a page of it that fails is said.
rm -f "$tmp/pages/"*; : > "$tmp/gh.log"
mk page-.json 1 100 300 c1; mk page-c1.json 101 200 300 c2
mk desc-page-.json 900 950 300 "" acme/late
mk acme_big-page-.json 1 100 300 c1; mk acme_big-page-c1.json 101 200 300 ""
mk acme_late-page-.json 900 950 300 c1 acme/late; : > "$tmp/pages/acme_late-fail-c1"
j="$(PRS_PAGES=2 cli prs --json)"
expect "list: capped: a repo only among the newest is read" "$(grep -c 'repo:acme/late' "$tmp/gh.log")$(jq '[.prs[] | select(.repo == "acme/late")] | length' <<<"$j")" 251
expect "list: capped: its failed page is said" "$(jq -r '.errors[0].error' <<<"$j" | grep -c 'acme/late: HTTP 502')" 1
# A later page that fails: the pages read are kept and the error is said.
rm -f "$tmp/pages/"*; : > "$tmp/gh.log"
mk page-.json 1 100 250 c1; : > "$tmp/pages/fail-c1"
j="$(cli prs --json)"
expect "list: a failed page keeps the others" "$(jq '.summary.open' <<<"$j")" 100
expect "list: and says so" "$(jq -r '.errors[0].error' <<<"$j" | grep -c 'only part of the list')" 1

[ "$fails" = 0 ] && echo "prscheck-groups-tests: all ok" || echo "prscheck-groups-tests: $fails failed"
[ "$fails" = 0 ]
