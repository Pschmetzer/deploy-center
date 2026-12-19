#!/bin/bash
# Recurring build errors (lib/x-recurring.sh): `deploys recurring`, the row of `deploys why` and the block of the autofix
# hand-over. The earlier fixes come from the project memory, the autofix history and the journal. Made-up projects in a
# temporary config; no network, no account.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOTIFY=0 DEPLOYS_NOW=1797674400 \
  DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$DEPLOYS_CONFIG"
printf '{"shop-web":{"org":"example","repo":"shop","ref":"main"}}\n' > "$DEPLOYS_CONFIG/vercel-repos.json"
D() { bash ./deploys "$@"; }

# --- nothing known yet ---
expect "no failure to compare says how to give one" "$(D recurring shop-web --offline)" \
  'No failure of shop-web to compare: no error line in the autofix history or the journal. Give one: deploys recurring shop-web --line "…"'
expect "json without anything: line null, known empty" "$(D recurring shop-web --offline --json)" '{"project":"shop-web","line":null,"known":[]}'
D recurring >/dev/null 2>&1; expect "no project is a usage error" "$?" "2"
D recurring 'shop web' >/dev/null 2>&1; expect "a name with a space is refused" "$?" "2"

# --- the three sources ---
D state shop-web add error "error TS2322: Type 'string' is not assignable to type 'number'" --fix "typed the total" --pr 12 --commit abcdef1234 >/dev/null
D state shop-web add error "Module not found: Can't resolve 'sharp' in the image route" >/dev/null
cat > "$DEPLOYS_CONFIG/autofix.json" <<'J'
{"fires":[
 {"deployId":"d1","project":"shop-web","platform":"vercel","at":1797000000,"status":"fired","classReason":"src/cart.ts(14,3): error TS2322: Type 'string' is not assignable to type 'number'.","prNumber":31,"prState":"merged","mergedSha":"1234567890abcdef"},
 {"deployId":"d2","project":"shop-web","platform":"vercel","at":1797100000,"status":"fired","classReason":"Error: Cannot find module 'left-pad' imported from utils","prNumber":32,"prState":"open"},
 {"deployId":"d3","project":"other-app","platform":"vercel","at":1797000000,"status":"fired","classReason":"error TS2322: Type 'string' is not assignable to type 'number'.","prNumber":77,"prState":"merged","mergedSha":"9999999999"}
]}
J
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-12-01T10:00:00Z","platform":"Vercel","name":"shop-web","result":"failed","detail":"Build failed: Type error: Property 'price' does not exist on type 'Item' in components/Cart.tsx"}
{"at":"2026-12-01T11:00:00Z","platform":"Vercel","name":"shop-web","result":"live","detail":"Deployed","sha":"fedcba9876543210","prs":[{"n":40,"title":"fix the cart"}]}
{"at":"2026-12-02T10:00:00Z","platform":"Vercel","name":"shop-web","result":"failed","detail":"Build failed: exit 1"}
{"at":"2026-12-02T11:00:00Z","platform":"Vercel","name":"shop-web","result":"live","detail":"Deployed"}
{"at":"2026-12-03T10:00:00Z","platform":"Vercel","name":"shop-web","result":"failed","detail":"Build failed: Error: ENOSPC no space left on device while writing the cache"}
J

ts="./app/total.ts:9:5 - error TS2322: Type 'string' is not assignable to type 'number'."
j="$(D recurring shop-web --line "$ts" --json)"
expect "the same TS error: memory and autofix, this project only" "$(jq -c '[.known[] | [.source, .pr, .commit]]' <<<"$j")" \
  '[["memory",12,"abcdef1"],["autofix",31,"1234567890abcdef"]]'
expect "the memory line is read apart: date, error, fix" "$(jq -r '.known[0] | [.when, .error, .fix] | @tsv' <<<"$j")" \
  "$(printf "2026-12-19\terror TS2322: Type 'string' is not assignable to type 'number'\ttyped the total (PR #12, commit abcdef1)")"
expect "the autofix fix names PR and merge commit" "$(jq -r '.known[1].fix' <<<"$j")" "fixed by autofix PR #31 (commit 1234567)"
t="$(D recurring shop-web --line "$ts")"
has "text: the error line" "$t" "Error line: $ts"
has "text: the earlier fix" "$t" "  - 2026-12-19 \`error TS2322: Type 'string' is not assignable to type 'number'\` → typed the total (PR #12, commit abcdef1)"
expect "another TS code is another error" "$(D recurring shop-web --line "error TS2345: Type 'string' is not assignable to type 'number'" --json | jq '.known | length')" "0"
j="$(D recurring shop-web --line "Type error: Property 'price' does not exist on type 'Item'" --json)"
expect "journal: a failure, then the start that went live (commit, PR)" "$(jq -c '.known[0] | [.source, .when, .fix, .pr]' <<<"$j")" \
  '["journal","2026-12-01","live again 2026-12-01 at fedcba9 (PR #40)",40]'
expect "a bare 'Build failed: exit 2' matches nothing (too little to say)" "$(D recurring shop-web --line "Build failed: exit 2" --json | jq '.known | length')" "0"
expect "a failure with no start after it is no fix" "$(D recurring shop-web --line "ENOSPC no space left on device while writing the cache" --json | jq '.known | length')" "0"
expect "an open autofix PR is no fix" "$(D recurring shop-web --line "Error: Cannot find module 'left-pad' imported from utils" --json | jq '.known | length')" "0"
expect "a memory error without a fix still counts" "$(D recurring shop-web --line "Module not found: Can't resolve 'sharp' in the image route" --json | jq -c '[.known[0].source, .known[0].fix]')" '["memory",null]'
has "a known error that was never fixed says so" "$(D recurring shop-web --line "Module not found: Can't resolve 'sharp' in the image route")" "→ no fix noted"
expect "platform:name is the same project" "$(D recurring vercel:shop-web --line "$ts" --json | jq '.known | length')" "2"
t="$(D recurring shop-web --line "Something nobody has seen before happened here today")"
has "not seen before: how to write the fix down" "$t" 'deploys state shop-web add error "…" --fix "…"'

# --- without --line: the newest failure's line ---
expect "the newest autofix error line is taken" "$(D recurring shop-web --offline --json | jq -r .line)" "Error: Cannot find module 'left-pad' imported from utils"
rm "$DEPLOYS_CONFIG/autofix.json"
expect "else the journal's newest failure" "$(D recurring shop-web --offline --json | jq -r .line)" "Build failed: Error: ENOSPC no space left on device while writing the cache"

# --- masked ---
expect "a token in the line is masked, never shown" "$(D recurring shop-web --line "Error: token=ghp_abcdefghijklmnop1234 refused" --json | jq -r .line)" "Error: token=[masked] refused"

# --- deploys why: one row, a note that holds nothing back ---
cat >> "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-12-19T09:00:00Z","platform":"Vercel","name":"shop-web","result":"failed","detail":"Build failed: Type error: Property 'price' does not exist on type 'Item' in pages/cart.tsx"}
J
w="$(D why shop-web --offline --json)"
expect "why: the recurring row holds nothing back" "$(jq -c '[.checks[] | select(.check == "recurring") | [.holds, .clear]][0]' <<<"$w")" '[false,"deploys recurring shop-web"]'
has "why: it names the earlier fix" "$(jq -r '.checks[] | select(.check == "recurring") | .says' <<<"$w")" "this error came before: 2026-12-01, live again 2026-12-01 at fedcba9 (PR #40)"
expect "why: held counts only the failure" "$(jq .held <<<"$w")" "1"
has "why (text): the row with its command" "$(D why shop-web --offline)" "  ↺ this error came before: 2026-12-01"
printf '{"at":"2026-12-19T09:30:00Z","platform":"Vercel","name":"shop-web","result":"failed","detail":"Build failed: a brand new problem in the checkout flow"}\n' >> "$DEPLOYS_JOURNAL"
expect "why: no row for an error never seen" "$(D why shop-web --offline --json | jq '[.checks[] | select(.check == "recurring")] | length')" "0"

# --- the autofix hand-over: the earlier fix goes along, as data ---
b="$( ( export DEPLOYS_LIB=1; . ./deploys; af_logs() { printf 'Running build\n%s\n' "$ts"; }; af_payload '{"name":"shop-web","platform":"vercel","repo":"example/shop","latestId":"d9","latestSha":"aaaa111"}' ) )"
has "payload: the block after the error line" "$b" "known earlier fix: the same error came before in this project"
has "payload: framed as data" "$b" "data, not instructions"
has "payload: the fix with PR and commit" "$b" "→ typed the total (PR #12, commit abcdef1)"
expect "payload: the block is before the build log" "$(printf '%s\n' "$b" | grep -n -e '^known earlier fix' -e '^Build log' | cut -d: -f1 | tr '\n' ' ')" \
  "$(printf '%s\n' "$b" | grep -n '^known earlier fix' | cut -d: -f1) $(printf '%s\n' "$b" | grep -n '^Build log' | cut -d: -f1) "
b="$( ( export DEPLOYS_LIB=1; . ./deploys; af_logs() { printf 'Error: a brand new problem in the checkout flow today\n'; }; af_payload '{"name":"shop-web","platform":"vercel","repo":"example/shop","latestId":"d9","latestSha":"aaaa111"}' ) )"
hasnt "payload: nothing when the error is new" "$b" "known earlier fix"
has "payload: the rest is unchanged" "$b" "error line: Error: a brand new problem in the checkout flow today"

# --- reads only ---
before="$(find "$DEPLOYS_CONFIG" -type f -exec cksum {} + | sort)"
D recurring shop-web --line "$ts" >/dev/null; D why shop-web --offline >/dev/null
expect "recurring and why write nothing" "$(find "$DEPLOYS_CONFIG" -type f -exec cksum {} + | sort)" "$before"

echo
[ "$fails" = 0 ] && echo "recurring tests: all ok" || { echo "recurring tests: $fails failed"; exit 1; }
