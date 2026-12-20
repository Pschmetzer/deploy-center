#!/bin/bash
# Round 51: deploy-at plans, claims by <platform>:<name>, limits, settings backup --keep. Made-up projects only.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1800000000
echo '[{"platform":"vercel","name":"shop","at":1800003600,"sha":"abc1234def"},{"platform":"vercel","name":"blog","at":1800007200,"grace":1800},"junk",{"name":"x"}]' > "$DEPLOYS_CONFIG/deploy-at.json"
o="$(cli deploy-at list 2>&1)"; rc=$?
expect "deploy-at list: a plan without a grace does not end the list" "$rc" "0"
has "deploy-at list: both plans" "$o" "vercel:blog"
expect "deploy-at: the grace of an older plan is the default" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; deployat_load' | jq -c 'map(.grace)')" "[1800,1800]"
# a claim made as <platform>:<name> shows next to the outage
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"at":"%s","platform":"Cloudflare Pages","name":"site","result":"failed","detail":"build"}\n' "$now" > "$DEPLOYS_JOURNAL"
export DEPLOYS_NOW="$(date +%s)"
cli claim cloudflare:site "on it" >/dev/null
expect "outages: a claim by <platform>:<name>, the host by its label" "$(cli outages --json | jq -r '.outages[0].claim.note // "none"')" "on it"
# a damaged limits.json is kept, not silently replaced
echo '{"shop":{"max":3,"per":"h"},' > "$DEPLOYS_CONFIG/limits.json"
cli limit web 5/h >/dev/null 2>&1
expect "limit: a damaged file is kept as .bak" "$(cat "$DEPLOYS_CONFIG/limits.json.bak" 2>/dev/null)" '{"shop":{"max":3,"per":"h"},'
echo '{"budget":25}' > "$DEPLOYS_CONFIG/budget.json"
mkdir -p "$tmp/lc"; printf '#!/bin/bash\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
PATH="$tmp/lc:$PATH" cli settings backup --keep 08 >/dev/null 2>&1; expect "settings backup --keep 08" "$?" "0"
expect "scan status without the Claude Code CLI" "$(HOME="$tmp/nohome" PATH=/usr/bin:/bin bash ./deploys scan status 2>/dev/null | jq -c .installed)" "false"
expect "sc_claude_bin: none is an empty answer" "$(HOME="$tmp/nohome" PATH=/usr/bin:/bin DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; b="$(sc_claude_bin)"; echo "[$b]"')" "[]"
exit "$fails"
