#!/bin/bash
# Commands and options that had no test through the CLI (docs/IDEAS.md 180): scan start --findings, nightly fix and
# review, prs check --install. Nothing starts a scan or reaches GitHub: there is no Claude Code CLI and no gh here.
# Run: bash tests/cli-coverage-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_NO_GITHUB=1
mkdir -p "$DEPLOYS_CONFIG" "$tmp/bin"
# No claude and no gh: only the system tools, so nothing can start a scan or ask GitHub.
for t in bash sh jq git date mktemp cat sed grep awk tr cut sort uniq head tail wc mkdir rmdir rm mv cp ln chmod env dirname basename \
  printf ps sleep stat touch find xargs perl uname id tee od readlink comm paste seq expr; do
  p="$(PATH=/usr/bin:/bin command -v "$t" 2>/dev/null)" && ln -sf "$p" "$tmp/bin/$t"
done
cli() {  # cli <args...>: stdout and stderr together, then "rc=<exit code>" on the last line
  local rc=0 out
  out="$(env PATH="$tmp/bin" bash ./deploys "$@" 2>&1)" || rc=$?
  printf '%s\nrc=%s' "$out" "$rc"
}
last() { printf '%s' "${1##*$'\n'}"; }

# --- scan start: where --findings and the branch go ---
o="$(cli scan start me/web --findings nope)"
expect "scan start --findings: the id is read after the repo" "$(grep -c 'no check nope' <<<"$o"):$(last "$o")" "1:rc=1"
o="$(cli scan start me/web dev --findings nope)"
expect "scan start <branch> --findings: the id is read after the branch" "$(grep -c 'no check nope' <<<"$o"):$(last "$o")" "1:rc=1"
o="$(cli scan start me/web --findings nope dev)"
expect "scan start --findings <id> <branch>: the order does not matter" "$(grep -c 'no check nope' <<<"$o")" "1"
o="$(cli scan start me/web dev extra)"
expect "scan start: a second branch word is a wrong call, not the branch" "$(grep -c 'Unknown argument extra' <<<"$o"):$(last "$o")" "1:rc=2"
o="$(cli autofix --again)"
expect "autofix --again without --only is a wrong call" "$(last "$o")" "rc=2"
o="$(cli scan start me/web --findings)"
expect "scan start --findings without an id is a wrong call" "$(grep -c 'findings <check id>' <<<"$o"):$(last "$o")" "1:rc=2"
o="$(cli scan start me/web --findings --bogus)"
expect "scan start --findings followed by an option is a wrong call" "$(last "$o")" "rc=2"
o="$(cli scan start me/web --bogus)"
expect "scan start: an unknown option" "$(grep -c 'Unknown option --bogus' <<<"$o"):$(last "$o")" "1:rc=2"
o="$(cli scan start me/web 'a..b')"
expect "scan start: a bad branch is refused" "$(grep -c 'not a branch name' <<<"$o")" "1"
mkdir -p "$DEPLOYS_CONFIG/scan/checks"; echo '{"findings":[]}' > "$DEPLOYS_CONFIG/scan/checks/c1.json"
o="$(cli scan start me/web --findings c1)"
expect "scan start with a known check: stops only at the missing Claude Code CLI" "$(grep -c 'Claude Code CLI is not installed' <<<"$o")" "1"
expect "scan start: nothing was recorded as running" "$(jq '[.runs[]? | select(.status == "running")] | length' "$DEPLOYS_CONFIG/scan/state.json" 2>/dev/null || echo 0)" "0"

# --- nightly fix and review ---
expect "nightly fix: off by default" "$(cli nightly fix)" $'off\nrc=0'
o="$(cli nightly fix on)"
expect "nightly fix on: says it never merges or deploys" "$(grep -c 'never merges or deploys' <<<"$o"):$(last "$o")" "1:rc=0"
expect "nightly fix: on now" "$(cli nightly fix)" $'on\nrc=0'
expect "nightly fix off" "$(cli nightly fix off | grep -c 'fixes nothing by itself') $(cli nightly fix | head -n 1)" "1 off"
expect "nightly fix: another word is a usage line" "$(cli nightly fix maybe | grep -c 'Usage: deploys nightly fix')" "1"
expect "nightly review: off by default" "$(cli nightly review)" $'off\nrc=0'
o="$(cli nightly review on 3)"
expect "nightly review on 3: names the day" "$(grep -c 'day 3' <<<"$o"):$(last "$o")" "1:rc=0"
expect "nightly review: on with its day" "$(cli nightly review)" $'on (day 3)\nrc=0'
o="$(cli nightly review on 9)"
expect "nightly review on 9: refused, the day stays" "$(grep -c 'Usage: deploys nightly review on \[1-7\]' <<<"$o") $(cli nightly review | head -n 1)" "1 on (day 3)"
expect "nightly review off" "$(cli nightly review off | head -n 1) $(cli nightly review | head -n 1)" "No weekly review. off"

# --- prs check --install ---
o="$(cli prs check me/web "npm test" --install "npm ci")"
expect "prs check --install: saved" "$(last "$o"):$(jq -c '.localCheck["me/web"] | [.run, .install]' "$DEPLOYS_CONFIG/prs.json")" 'rc=0:["npm test","npm ci"]'
o="$(cli prs check me/api "make test")"
expect "prs check without --install: an empty install step" "$(last "$o"):$(jq -c '.localCheck["me/api"].install' "$DEPLOYS_CONFIG/prs.json")" 'rc=0:""'
o="$(cli prs check me/web "npm test" --install)"
expect "prs check --install without a command is a wrong call" "$(last "$o"):$(jq -c '.localCheck["me/web"].install' "$DEPLOYS_CONFIG/prs.json")" 'rc=2:"npm ci"'
o="$(cli prs check me/web "npm test" --install "pnpm i" --batch 5)"
expect "prs check --install with --batch" "$(jq -c '.localCheck["me/web"] | [.install, .batch]' "$DEPLOYS_CONFIG/prs.json")" '["pnpm i",5]'

# --- commands that crashed when called bare (found by calling every command without arguments) ---
o="$(cli forecast --json)"
expect "forecast: runs through the CLI (lib/plan.sh is loaded for it)" "$(last "$o"):$(sed '$d' <<<"$o" | jq -r '.spentUsd')" "rc=0:null"
o="$(cli unlock)"
expect "unlock without a project: a usage line, not an unbound variable" "$(grep -c 'unbound variable' <<<"$o"):$(grep -c 'Usage: deploys lock' <<<"$o")" "0:1"

# --- changed and idle read liveAt (what is live) before lastAt (the newest attempt) ---
rule="$(DEPLOYS_LIB=1 bash -c '. ./deploys; printf "%s" "$CHANGED_RULE"')"
row='{"deployable":true,"phase":"failed","fetchError":null,"headAt":200,"lastAt":300,"liveAt":100}'
expect "changed: a failed newer attempt does not make the head look deployed" "$(jq -c "[$row] | $rule | .[0].changed" <<<null)" "true"
expect "changed: without liveAt, lastAt still counts" "$(jq -c "[$row | del(.liveAt)] | $rule | .[0].changed" <<<null)" "false"

echo
[ "$fails" = 0 ] && echo "cli-coverage: all passed" || { echo "cli-coverage: $fails failed"; exit 1; }
