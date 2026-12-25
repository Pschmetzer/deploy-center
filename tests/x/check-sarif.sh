#!/bin/bash
# deploys check-sarif: the findings of a security check for GitHub code scanning. No network. Run: bash tests/x/check-sarif.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir -p "$DEPLOYS_CONFIG/scan/checks"
sd="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; printf %s "$SCAN_DIR"')"; mkdir -p "$sd/checks"
echo '{"repo":"acme/web","base":"main","sha":"abc","osv":{"count":1,"items":[{"file":"package-lock.json","package":"left","version":"1.0","ecosystem":"npm","ids":["GHSA-1"]}]},"gitleaks":{"count":1,"items":[{"file":"k.env","line":3,"rule":"aws"}]},"semgrep":{"count":1,"items":[{"file":"./a.js","line":7,"rule":"js.eval","severity":"ERROR","message":"eval"}]}}' > "$sd/checks/check-1.json"
expect "check-sarif: rule, level, place; no key places unless asked" "$(cli check-sarif check-1 2>/dev/null | jq -c '[.version, (.runs[0].results | map([.ruleId, .level, .locations[0].physicalLocation.artifactLocation.uri, .locations[0].physicalLocation.region.startLine]))]')" '["2.1.0",[["osv/GHSA-1","warning","package-lock.json",null],["js.eval","error","a.js",7]]]'
expect "check-sarif --with-secrets" "$(cli check-sarif check-1 --with-secrets | jq '.runs[0].results | length')" "3"
expect "check-sarif: an id that leaves the folder" "$(cli check-sarif ../x >/dev/null 2>&1; echo $?)" "2"

echo
[ "$fails" = 0 ] && echo "All tests of check-sarif passed." || { echo "$fails failed."; exit 1; }
