#!/bin/bash
# deploy --env (Vercel's custom environments), logs --json, report --html and the reading of key names without a program.
# Fakes only: a stand-in vercel and gh, a made-up host. Run: bash tests/x/hosts-more.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir -p "$tmp/bin"; export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls"; : > "$CALLS"
cat > "$tmp/bin/vercel" <<'V'
#!/bin/bash
body=""; prev=""; for a in "$@"; do [ "$prev" = --input ] && body="$(cat "$a")"; prev="$a"; done
case "$*" in
  *"--method POST"*) echo "POST $body" >> "$CALLS"; echo '{"id":"dpl_9","url":"web-x.vercel.app","readyState":"QUEUED"}' ;;
  *custom-environments*) echo '{"environments":[{"id":"env_1","slug":"staging","type":"preview"},{"id":"env_2","slug":"live","type":"production"}]}' ;;
  *"/v2/teams"*) echo '{"teams":[],"pagination":{}}' ;;
  *"/v9/projects/web"*) echo '{"id":"prj_1","name":"web"}' ;;
  *deployments*) echo '{"deployments":[],"pagination":{}}' ;;
  *) echo '{}' ;;
esac
V
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/"*
echo '{"enabled":["vercel"]}' > "$DEPLOYS_CONFIG/providers.json"; echo '{"web":{"org":"acme","repo":"web","ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"

cli deploy vercel:web --env staging --yes >/dev/null 2>"$tmp/err"
expect "--env: the custom environment is named, no production target" "$(sed 's/^POST //' "$CALLS" | jq -c '[.customEnvironmentSlugOrId, .target]')" '["env_1",null]'
no_start() { : > "$CALLS"; rm -rf "$DEPLOYS_CONFIG/locks"; cli deploy "$@" --yes >"$tmp/out" 2>"$tmp/err"; echo "$?,$(wc -l < "$CALLS" | tr -d ' ')"; }
expect "--env production starts nothing" "$(no_start vercel:web --env production)" "2,0"
expect "an environment of type production starts nothing" "$(no_start vercel:web --env live)" "1,0"
expect "an unknown one starts nothing and names those there" "$(no_start vercel:web --env nope),$(grep -c 'staging' "$tmp/err")" "1,0,1"
expect "--env --dry-run starts nothing" "$(no_start vercel:web --env staging --dry-run),$(cat "$tmp/out")" "0,0,Would deploy Vercel: web (staging). Nothing was started."
rm -rf "$DEPLOYS_CONFIG/locks"; : > "$CALLS"; DEPLOYS_VERCEL_ENV=staging cli deploy vercel:web --preview --yes >/dev/null 2>&1
expect "the variable alone changes nothing" "$(sed 's/^POST //' "$CALLS" | jq -c 'has("customEnvironmentSlugOrId")')" "false"

# --- a made-up host ---
app="$tmp/app"; mkdir -p "$app"; cp -R deploys lib providers "$app/"
cat > "$app/providers/zfake.sh" <<'F'
zfake_meta() { printf '%s\n' '{"id":"zfake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["ZF_TOKEN", "ZF_OTHER"],"keychain":"","caps":{"logs":true,"preview":true}}'; }
zfake_ready() { return 0; }
zfake_json() { echo '[{"id":"p1","name":"one"}]'; }
zfake_has() { [ "$1" = one ] && echo p1; }
zfake_logs() { printf 'Step 1\nToken=abcdef1234567890abcdef\nError: "boom"\n'; }
zfake_deploy_json() { echo start >> "$CALLS"; echo '{"id":"d"}'; }
F
echo '{"enabled":["zfake"]}' > "$DEPLOYS_CONFIG/providers.json"
fake() { bash "$app/deploys" "$@"; }
expect "logs --json: the lines, masked" "$(fake logs one --json | jq -c '[.project, .deploy, .runtime, (.lines | length), .lines[2]]'),$(fake logs one --json | grep -c abcdef1234567890)" '["one",null,false,3,"Error: \"boom\""],0'
expect "logs --json --grep --id" "$(fake logs one --json --grep STEP --id d7 | jq -c '[.deploy, .lines]')" '["d7",["Step 1"]]'
expect "--env on another host starts nothing" "$(: > "$CALLS"; fake deploy one --env staging >/dev/null 2>&1; echo "$?,$(cat "$CALLS")")" "1,"
expect "key_of: the first variable that is set, then the second" "$(DEPLOYS_LIB=1 ZF_OTHER=k2 bash -c '. "$0" 2>/dev/null; key_of zfake; ZF_TOKEN=k1; echo; key_of zfake; key_of_env zfake && echo " yes"' "$app/deploys" | tr '\n' ' ')" "k2 k1 yes "

# --- report --html ---
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"at":"%s","platform":"Vercel","name":"<script>x</script>","result":"live","seconds":90}\n' "$now" > "$DEPLOYS_JOURNAL"
h="$(cli report --html --no-savings)"
expect "report --html: a name is text, never markup" "$(grep -c '<script' <<<"$h"),$(grep -c '&lt;script&gt;' <<<"$h")" "0,2"
expect "report --html loads nothing from outside" "$(grep -cE 'https?://|src=|url\(' <<<"$h")" "0"
expect "report --html is a well-formed page" "$(python3 - "$h" <<'P'
import sys
from html.parser import HTMLParser
class C(HTMLParser):
    st=[]
    def handle_starttag(s,t,a):
        if t!='meta': s.st.append(t)
    def handle_endtag(s,t): assert s.st.pop()==t,t
c=C(); c.feed(sys.argv[1]); print(len(c.st))
P
)" "0"

echo
[ "$fails" = 0 ] && echo "All tests of --env, logs --json, report --html and key names passed." || { echo "$fails failed."; exit 1; }
