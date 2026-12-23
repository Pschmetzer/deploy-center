#!/bin/bash
# deploys overview (lib/x-overview.sh): made-up Codex results, checks and nightly state.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
mkdir -p "$CONFIG_DIR/codex" "$CONFIG_DIR/scan"
co="$tmp/checkout"; git init -q "$co"; git -C "$co" remote add origin git@github.com:acme/web.git
expect "owner/name of an ssh origin" "$(overview_github "$co")" "acme/web"
jq -n --arg p "$co" '{at:"2026-01-01T00:00:00Z", repos:[{repo:"web", path:$p, status:"scanned", findings:[{severity:"high", file:"a.ts", line:1, title:"t", detail:"d"}]}]}' > "$CONFIG_DIR/codex/2026-01-01-000000.json"
jq -n --arg p "$co" '{at:"2026-01-02T00:00:00Z", repos:[{repo:"web", path:$p, status:"unchanged"}]}' > "$CONFIG_DIR/codex/2026-01-02-000000.json"
echo '{"checks":[{"id":"c1","repo":"Acme/Web","at":5,"status":"done","osv":2,"gitleaks":3,"semgrep":0,"tools":{}}]}' > "$CONFIG_DIR/scan.json"
echo '{"repos":{"acme/web":{"newLeaks":1,"newFindings":0,"known":["a","b"]}}}' > "$CONFIG_DIR/scan/nightly-state.json"
o="$(DEPLOYS_SCAN_DIR="$CONFIG_DIR/scan" x_overview_main --no-prs --json)"
expect "one row from three sources" "$(jq -c '[.repos[] | [(.repo | ascii_downcase), (.codex.findings | length), .check.gitleaks, .nightly.newLeaks, .nightly.known, .prs]]' <<<"$o")" '[["acme/web",1,3,1,2,null]]'
printf '{"at":"2026-01' > "$CONFIG_DIR/codex/2026-01-03-000000.json"
expect "a cut-off scan file does not empty the list" "$(codex_open_findings 2>/dev/null | jq -c '.codex.findings | length')" "1"
rm "$CONFIG_DIR/codex/2026-01-03-000000.json"
json=0
has "text" "$(DEPLOYS_SCAN_DIR="$CONFIG_DIR/scan" x_overview_main --no-prs)" "codex 1 high/1  osv 2  secrets 3  semgrep 0"
