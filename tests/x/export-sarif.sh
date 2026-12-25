#!/bin/bash
# deploys export --format sarif (lib/export.sh): the findings of one check for GitHub code scanning; no secrets.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_SCAN_DIR="$tmp/scan"
mkdir -p "$DEPLOYS_SCAN_DIR/checks"
cat > "$DEPLOYS_SCAN_DIR/checks/check-acme-shop-1.json" <<'J'
{"repo":"acme/shop","base":"main","sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
 "osv":{"status":"found","count":1,"items":[{"file":"web app/package-lock.json","package":"leftpad","version":"1.0.0","ecosystem":"npm","ids":["GHSA-aaaa"],"vulns":1,"severity":9.8}]},
 "gitleaks":{"status":"found","count":1,"items":[{"rule":"aws-access-token","file":"config/leaked.py","line":4}]},
 "semgrep":{"status":"found","count":1,"items":[{"rule":"js.eval","file":"src/a.js","line":7,"severity":"ERROR","message":"eval of input"}],"secrets":[{"rule":"generic.secrets.x","file":"src/key.js","line":2}]}}
J
sarif() { bash ./deploys export --format sarif "$@"; }
o="$(sarif --check check-acme-shop-1 2>"$tmp/err")"
expect "exit 0 and version" "$?:$(jq -r .version <<<"$o")" "0:2.1.0"
expect "one run per tool" "$(jq -r '[.runs[].tool.driver.name] | join(",")' <<<"$o")" "OSV-Scanner,Semgrep and linters"
expect "the package: id, level, score, encoded path" "$(jq -r '.runs[0] | "\(.results[0].ruleId) \(.results[0].level) \(.tool.driver.rules[0].properties["security-severity"]) \(.results[0].locations[0].physicalLocation.artifactLocation.uri)"' <<<"$o")" "GHSA-aaaa error 9.8 web%20app/package-lock.json"
expect "the code finding" "$(jq -r '.runs[1].results[0] | "\(.ruleId) \(.level) \(.locations[0].physicalLocation.region.startLine) \(.message.text)"' <<<"$o")" "js.eval error 7 eval of input"
expect "no secret is in it" "$(grep -cE 'leaked\.py|key\.js|aws-access|generic\.secrets' <<<"$o")" "0"
has "and it says so" "$(cat "$tmp/err")" "2 secret findings are not in the file"
sarif --check check-acme-shop-1 --out "$tmp/r.sarif" >/dev/null 2>&1
expect "--out writes it, mode 0600" "$(jq -r '.runs | length' "$tmp/r.sarif"):$(ls -l "$tmp/r.sarif" | cut -c1-10)" "2:-rw-------"
jq '.semgrep.status = "error"' "$DEPLOYS_SCAN_DIR/checks/check-acme-shop-1.json" > "$DEPLOYS_SCAN_DIR/checks/half.json"
o="$(sarif --check half 2>"$tmp/err")"
expect "a tool that failed gets no run" "$(jq -r '[.runs[].tool.driver.name] | join(",")' <<<"$o")" "OSV-Scanner"
has "and it is named" "$(cat "$tmp/err")" "semgrep is left out (status: error)"
sarif >/dev/null 2>&1; expect "without --check" "$?" "2"
sarif --check nosuch >/dev/null 2>&1; expect "an unknown check" "$?" "1"
sarif --check ../x >/dev/null 2>&1; expect "a path is no id" "$?" "2"
sarif --check half --days 3 >/dev/null 2>&1; expect "journal options are refused" "$?" "2"
bash ./deploys export --check half >/dev/null 2>&1; expect "--check needs sarif" "$?" "2"
exit "$fails"
