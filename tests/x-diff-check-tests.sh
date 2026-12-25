#!/bin/bash
# deploys diff-check (and diff --files): a made-up compare answer; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

cmp="$(jq -nc '{files:[
  {filename:"src/a.ts",status:"modified",patch:"@@ -1,2 +1,4 @@\n const old = \"https://api.known.io/x\"\n+console.log(user)\n+fetch(\"https://collect.tracker.io/p\"); fetch(\"https://api.known.io/y\")\n+const k = \"sk_test_abcdefgh123456\""},
  {filename:"src/a.test.ts",status:"added",patch:"@@ -0,0 +1,2 @@\n+console.log(1)\n+it.only(\"x\", f)"},
  {filename:"vercel.json",status:"modified",patch:"@@ -3 +3 @@\n-  \"schedule\": \"0 3 * * *\"\n+  \"schedule\": \"*/5 * * * *\""}]}')"
r="$(lib diff_check_from "$cmp")"
expect "debug lines with their line number; in tests only .only" "$(jq -c '[.debug[] | "\(.file):\(.line)"]' <<<"$r")" '["src/a.ts:2","src/a.test.ts:2"]'
expect "only the host that was not there before" "$(jq -c '[.hosts[].host]' <<<"$r")" '["collect.tracker.io"]'
expect "the test key, not in full" "$(jq -r '.testKeys[0].text | test("abcdefgh") | not' <<<"$r")" 'true'
expect "the cron change in words" "$(jq -c '.crons[0] | [.when, .was]' <<<"$r")" '["every 5 minutes",["0 3 * * *"]]'
d='{"fileList":[{"file":"src/a.ts","additions":3,"deletions":1},{"file":"vercel.json","additions":1,"deletions":1}],"risky":["vercel.json"]}'
expect "diff --files: each file with its lines" "$(lib diff_files all <<<"$d" | tr '\t\n' '  ')" '+3 -1 src/a.ts +1 -1 vercel.json '
expect "diff --only risky: only the risky ones" "$(lib diff_files risky <<<"$d" | tr '\t\n' '  ')" '+1 -1 vercel.json '
expect "nothing waiting, nothing found" "$(lib diff_check_from '{"files":[]}' | jq -c '[.debug,.hosts,.testKeys,.crons]')" '[[],[],[],[]]'
exit "$fails"
