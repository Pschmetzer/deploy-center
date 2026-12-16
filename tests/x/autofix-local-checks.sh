#!/bin/bash
# The local autofix runs no full checks unless "autofixChecks" says so.
. "$(dirname "$0")/lib.sh"
set +e
run() { bash -c 'af_bisect_prompt() { :; }; perf_conf() { cat "$DEPLOYS_CONFIG/perf.json" 2>/dev/null; }; . lib/autofixlocal.sh; '"$1"; }
mkdir -p "$DEPLOYS_CONFIG"; echo '{}' > "$DEPLOYS_CONFIG/perf.json"
tools='SCAN_TOOLS=(Read "Bash(npm run *)" "Bash(npx tsc*)" "Bash(npm test*)" "Bash(npm ci*)"); af_local_tools; printf "%s;" "${SCAN_TOOLS[@]}"'
expect "no full runs" "$(run "$tools")" "Read;Bash(npm ci*);Bash(npx vitest related *);Bash(npx vitest run *);Bash(npx eslint *);"
expect "the prompt says so" "$(run af_local_prompt | grep -c 'Never a full typecheck')" 1
echo '{"autofixChecks":"full"}' > "$DEPLOYS_CONFIG/perf.json"
expect "full when set" "$(run af_local_prompt | grep -c '^4. Install and run')" 1
exit "$fails"
