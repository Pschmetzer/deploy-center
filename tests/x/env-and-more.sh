#!/bin/bash
# deploys env, check-sarif, rate-check --all and deploy-changed --at-once. Fakes only: a stand-in curl for
# Render, a stand-in vercel, a made-up host. Run: bash tests/x/env-and-more.sh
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

# --- a made-up host for the rest ---
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  "api rate_limit") echo '{"resources":{"core":{"limit":5000,"remaining":4000,"reset":0}}}' ;;
  *contents/*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *check-runs*) echo '{"check_runs":[]}' ;;
  */commits/main*) echo '{"sha":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","commit":{"committer":{"date":"2026-01-01T00:00:00Z"},"message":"change"}}' ;;
  "api repos/acme/"*/*) exit 1 ;;
  *) echo '{}' ;;
esac
GH
chmod +x "$tmp/bin/gh"
cat > "$app/providers/zfake.sh" <<'FAKE'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":[],"keychain":"","caps":{"sha":true}}'; }
zfake_ready() { return 0; }
zfake_json() { jq -nc '[["p1","one"],["p2","two"],["p3","three"]] | map({id:.[0], name:.[1], repo:"acme/\(.[1])", ref:"main", lastSha:("a" * 40), auto:false, deployable:true})'; }
zfake_has() { case "$1" in one) echo p1;; two) echo p2;; three) echo p3;; *) return 1;; esac; }
zfake_deploy_json() { echo "start $1" >> "$CALLS"; echo "{\"id\":\"dpl_$1\",\"state\":\"building\"}"; }
zfake_status() { echo "ask $1" >> "$CALLS"; if [ "$(grep -c "^ask $1$" "$CALLS")" -lt 2 ]; then printf '%s\tbuilding\tB\n' "$2"; else printf '%s\tready\tR\n' "$2"; fi; }
zfake_latest() { printf 'x\tready\tR\n'; }
zfake_doctor() { printf '{"provider":"zfake","rateLimit":{"remaining":42,"resetAt":null}}\n'; }
FAKE
echo '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
fake() { DEPLOYS_WATCH_EVERY=0 bash "$app/deploys" "$@"; }
expect "rate-check --all names the hosts" "$(fake rate-check --all --json | jq -c '[(.budgets | length), .hosts]')" '[1,[{"name":"zfake","remaining":42,"resetsInMin":null}]]'
: > "$CALLS"; fake deploy-changed --yes --at-once 1 >/dev/null 2>&1
expect "--at-once 1: each start waits until the one before is over" "$(paste -sd' ' - < "$CALLS")" "start p1 ask p1 ask p1 start p2 ask p2 ask p2 start p3"
: > "$CALLS"; fake deploy-changed --yes >/dev/null 2>&1
expect "without it: started one after the other, nothing asked" "$(paste -sd' ' - < "$CALLS")" "start p1 start p2 start p3"
expect "--at-once takes a number" "$(fake deploy-changed --at-once 0 >/dev/null 2>&1; echo $?)" "2"

echo
[ "$fails" = 0 ] && echo "All tests of env, check-sarif, rate-check and --at-once passed." || { echo "$fails failed."; exit 1; }
