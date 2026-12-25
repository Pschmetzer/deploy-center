#!/bin/bash
# deploys env and check-sarif. Fakes only: a stand-in curl for
# Render, a stand-in vercel. Run: bash tests/x/env-and-more.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir -p "$tmp/bin"; export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls" RENDER_API_KEY=rnd_x USER=tester
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
m=GET; prev=""; data=""; url=""; for a in "$@"; do case "$prev" in -X) m="$a" ;; --data-binary) data="$(cat "${a#@}")" ;; esac; case "$a" in https://*) url="$a" ;; esac; prev="$a"; done
cat >/dev/null; echo "$m ${url#https://api.render.com/v1} $data" >> "$CALLS"; echo "ARGV $*" >> "$CALLS.argv"
case "$m $url" in
  "GET "*env-vars*) printf '%s\n200' '[{"envVar":{"key":"B_KEY","value":"topsecret"},"cursor":"c"},{"envVar":{"key":"A_KEY","value":"x"},"cursor":"d"}]' ;;
  "GET "*/services*) printf '%s\n200' '[{"service":{"id":"srv-1","name":"api","type":"web_service","repo":"https://github.com/acme/api","branch":"main","autoDeploy":"no","suspended":"not_suspended","serviceDetails":{}},"cursor":"c"}]' ;;
  *) printf '{}\n200' ;;
esac
C
cat > "$tmp/bin/vercel" <<'V'
#!/bin/bash
body=""; prev=""; for a in "$@"; do [ "$prev" = --input ] && body="$(cat "$a")"; prev="$a"; done
echo "vercel $* BODY[$body]" >> "$CALLS"
case "$*" in
  *--method*) echo '{}' ;;
  *"/v2/teams"*) echo '{"teams":[],"pagination":{}}' ;;
  *"/projects/web/env"*) echo '{"envs":[{"id":"e1","key":"OLD","target":["production"]},{"id":"e2","key":"BOTH","target":["production","preview"]}]}' ;;
  *"/projects"*) echo '{"projects":[{"id":"prj_1","name":"web","targets":{}}],"pagination":{}}' ;;
  *) echo '{}' ;;
esac
V
chmod +x "$tmp/bin/"*
echo '{"enabled":["render"]}' > "$DEPLOYS_CONFIG/providers.json"

expect "env: names in order, never a value" "$(cli env api --json | jq -c '[.variables[].key]'),$(cli env api | grep -c topsecret)" '["A_KEY","B_KEY"],0'
expect "env sets nothing: more words are refused, and only reads went out" "$(echo x | cli env api set K >/dev/null 2>&1; echo $?),$(grep -vc '^GET' "$CALLS")" "2,0"

echo '{"enabled":["vercel"]}' > "$DEPLOYS_CONFIG/providers.json"; echo '{"web":{"org":"acme","repo":"web","ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
expect "env at Vercel: names with their targets" "$(cli env vercel:web --json 2>/dev/null | jq -c '[.variables[] | [.key, .targets]]')" '[["BOTH",["production","preview"]],["OLD",["production"]]]'

# --- SARIF ---
mkdir -p "$DEPLOYS_CONFIG/scan/checks"
sd="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; printf %s "$SCAN_DIR"')"; mkdir -p "$sd/checks"
echo '{"repo":"acme/web","base":"main","sha":"abc","osv":{"count":1,"items":[{"file":"package-lock.json","package":"left","version":"1.0","ecosystem":"npm","ids":["GHSA-1"]}]},"gitleaks":{"count":1,"items":[{"file":"k.env","line":3,"rule":"aws"}]},"semgrep":{"count":1,"items":[{"file":"./a.js","line":7,"rule":"js.eval","severity":"ERROR","message":"eval"}]}}' > "$sd/checks/check-1.json"
expect "check-sarif: rule, level, place; no key places unless asked" "$(cli check-sarif check-1 2>/dev/null | jq -c '[.version, (.runs[0].results | map([.ruleId, .level, .locations[0].physicalLocation.artifactLocation.uri, .locations[0].physicalLocation.region.startLine]))]')" '["2.1.0",[["osv/GHSA-1","warning","package-lock.json",null],["js.eval","error","a.js",7]]]'
expect "check-sarif --with-secrets" "$(cli check-sarif check-1 --with-secrets | jq '.runs[0].results | length')" "3"
expect "check-sarif: an id that leaves the folder" "$(cli check-sarif ../x >/dev/null 2>&1; echo $?)" "2"

echo
[ "$fails" = 0 ] && echo "All tests of env and check-sarif passed." || { echo "$fails failed."; exit 1; }
