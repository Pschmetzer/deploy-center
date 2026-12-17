#!/bin/bash
# Tests for large groups in the local check of `deploys prs` (lib/prscheck.sh, lib/prs.sh):
#   1. one build per large group (batch 50 by default, up to 200), a red group is bisected, not checked one by one;
#   2. every open pull request is listed, past 100 and past GitHub's 1000 search results (per repo);
#   3. each base on its own: a red feature branch does not hold the pull requests against main;
#   4. a pull request opened after the base broke is tried as its fix in the next pass.
# No network: a stand-in `gh` answers the search with made-up pull requests of acme/big; git runs against a bare repo.
# Run: tests/prscheck-groups-tests.sh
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
    # A stand-in search over $tmp/all.json when it exists: created:a..b, sort, GitHub's 1000 cap, pages of 100 (cursor:
    # the offset). A query that contains a line of $tmp/fail fails.
    if [ -f "$tmp/all.json" ]; then
      q=""; after=""
      for a in "\$@"; do case "\$a" in q=*) q="\${a#q=}" ;; after=*) after="\${a#after=}" ;; esac; done
      if [ -f "$tmp/fail" ] && printf '%s after=%s\n' "\$q" "\$after" | grep -qFf "$tmp/fail"; then echo "HTTP 502" >&2; exit 1; fi
      jq -c --arg q "\$q" --arg after "\$after" '
        (\$q | capture("created:(?<a>[^ ]+)[.][.](?<b>[^ ]+)") // {a: "", b: ""}) as \$r
        | [.[] | select(\$r.a == "" or (.createdAt >= \$r.a and .createdAt <= \$r.b))] | sort_by(.createdAt)
        | (if (\$q | test("created-desc")) then reverse else . end)
        | length as \$c | .[0:1000] as \$h | (if \$after == "" then 0 else (\$after | tonumber) end) as \$o
        | {data: {viewer: {login: "octo"}, search: {issueCount: \$c,
            pageInfo: {hasNextPage: (\$o + 100 < (\$h | length)), endCursor: "\(\$o + 100)"}, nodes: \$h[\$o:\$o + 100]}}}' "$tmp/all.json"
      exit 0
    fi
    cat "$tmp/answer.json" ;;
  *"pr merge"*) [ -f "$tmp/merge-fails" ] && { echo "merge refused" >&2; exit 1; }; exit 0 ;;
  *"pr create"*) echo "https://github.com/acme/big/pull/999" ;;
  "auth git-credential"*) exit 0 ;;
  *) exit 1 ;;
esac
SH
printf '#!/bin/sh\n[ "$1" = agents ] && { echo "[]"; exit 0; }\nexit 1\n' > "$tmp/bin/claude"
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
expect "batch: 201 refused" "$(cli prs check acme/big true --batch 201 >/dev/null 2>&1; echo $?)" 2
expect "batch: 0 refused" "$(cli prs check acme/big true --batch 0 >/dev/null 2>&1; echo $?)" 2
out="$(cli prs check acme/big "echo run >> '$tmp/runs'; test ! -e broken.txt || { echo \"error: broken.txt is there\"; exit 1; }")"
expect "batch: without --batch, the default is said" "$(grep -c 'up to 50 together' <<<"$out")" 1
expect "batch: without --batch, none stored" "$(jq -c '.localCheck["acme/big"] | has("batch")' "$DEPLOYS_CONFIG/prs.json")" false
expect "help: --batch 1 to 200" "$(cli prs check acme/big true --batch x 2>&1 | grep -c '1 to 200')" 1
# --install: stored next to the check (its own config: acme/big keeps its settings), a missing command is a wrong call.
expect "install: stored with the check" "$(DEPLOYS_CONFIG="$tmp/cfg-install" cli prs check acme/other "npm test" --install "npm ci" >/dev/null 2>&1; jq -c '.localCheck["acme/other"] | [.run, .install]' "$tmp/cfg-install/prs.json")" '["npm test","npm ci"]'
expect "install: without a command, exit 2" "$(DEPLOYS_CONFIG="$tmp/cfg-install" cli prs check acme/other "npm test" --install >/dev/null 2>&1; echo $?)" 2
expect "install: and the stored one stays" "$(jq -r '.localCheck["acme/other"].install' "$tmp/cfg-install/prs.json")" "npm ci"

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
expect "bisect: about log2(n) builds, and one to confirm the red" "$(runs)" 6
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

# The check identity tells run and install apart even when their text runs together.
expect "cfgid: run and install are not run together" "$([ "$(lib 'prscheck_cfgid "$1"' '{"run":"echo x\nfalse","install":"true"}')" != "$(lib 'prscheck_cfgid "$1"' '{"run":"echo x","install":"false\ntrue"}')" ] && echo yes)" yes
# A blamed pull request whose passing ones before it could not be merged: its fix waits for the next pass.
G -C "$seed" merge -q --no-edit v51; G -C "$seed" push -q origin main
br q61 q61.txt; br q62 broken.txt
answer 61:q61 62:q62
: > "$tmp/merge-fails"
out="$(cli prs run --yes)"
rm -f "$tmp/merge-fails"
expect "fix deferred: #62 blamed" "$(grep -c "^$(oid q62) failure" "$tmp/status.log")" 1
expect "fix deferred: until those before it merged" "$(grep -c 'skipped acme/big#62: failed the check; its fix waits' <<<"$out")" 1

# --- 2. listing: every open pull request, past 100 (pages) and past GitHub's 1000 search results (split by creation time).
dataset() {  # dataset <repo> <from> <to> ...: pull requests <from>..<to> of <repo>, one minute apart, in that order
  while [ "$#" -gt 0 ]; do seq "$2" "$3" | jq -c --arg r "$1" '{r: $r, n: .}'; shift 3; done | jq -sc '[.[] | {number: .n,
    title: "PR \(.n)", url: "https://github.com/\(.r)/pull/\(.n)", isDraft: false, mergeable: "MERGEABLE", mergeStateStatus: "CLEAN",
    reviewDecision: null, baseRefName: "main", headRefName: "b\(.n)", headRefOid: "0", isCrossRepository: false,
    updatedAt: "2026-01-01T00:00:00Z", createdAt: (1767225600 + .n * 60 | todate),
    repository: {nameWithOwner: .r, mergeCommitAllowed: true, squashMergeAllowed: true, rebaseMergeAllowed: false},
    commits: {nodes: [{commit: {statusCheckRollup: {state: "SUCCESS"}}}]}}]' > "$tmp/all.json"
}
dataset acme/big 1 250
: > "$tmp/gh.log"; j="$(cli prs --json)"
expect "list: 250 open pull requests, not 100" "$(jq '.summary.open' <<<"$j")" 250
expect "list: three pages, oldest first, so new ones are not skipped" "$(grep -c 'sort:created-asc' "$tmp/gh.log")" 3
# 2500 in three repos; the middle one has only pull requests that are neither among the oldest nor the newest 1000.
dataset acme/old 1 1200 acme/mid 1201 1400 acme/late 1401 2500
jq -c '. + [.[0]]' "$tmp/all.json" > "$tmp/all2.json" && mv "$tmp/all2.json" "$tmp/all.json"   # one listed twice
: > "$tmp/gh.log"; j="$(cli prs --json)"
expect "list: past 1000: every one" "$(jq '.summary.open' <<<"$j")" 2500
expect "list: past 1000: the repo in the middle too" "$(jq '[.prs[] | select(.repo == "acme/mid")] | length' <<<"$j")" 200
expect "list: each once" "$(jq '[.prs[] | .url] | unique | length' <<<"$j")" 2500
expect "list: past 1000: no error" "$(jq '.errors | length' <<<"$j")" 0
expect "list: past 1000: split by creation time" "$([ "$(grep -c 'created:2008-01-01T00:00:00Z' "$tmp/gh.log")" -ge 1 ] && echo yes)" yes
# A later page that fails: the pages read are kept and the error is said.
dataset acme/big 1 250
printf 'after=100\n' > "$tmp/fail"
j="$(cli prs --json)"
expect "list: a failed page keeps the others" "$(jq '.summary.open' <<<"$j")" 100
expect "list: and says so" "$(jq -r '.errors[0].error' <<<"$j" | grep -c 'only part of the list')" 1
# A failed page in a part of a split search is said too.
dataset acme/old 1 1200
printf 'Z after=100\n' > "$tmp/fail"   # the second page of a part
j="$(cli prs --json)"
expect "list: a failed part is said" "$(jq -r '.errors[0].error' <<<"$j" | grep -c 'HTTP 502')" 1
rm -f "$tmp/fail" "$tmp/all.json"

[ "$fails" = 0 ] && echo "prscheck-groups-tests: all ok" || echo "prscheck-groups-tests: $fails failed"
[ "$fails" = 0 ]
