#!/bin/bash
# Tests for providers/heroku.sh. No network and no account: curl, security and sleep are
# stand-ins (tests/lib/fake-curl.sh answers from tests/fixtures/heroku). Run: bash tests/providers/heroku.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
# The security stand-in reads stdin: never wait on a terminal.
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in: $2" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/real"
cp tests/lib/fake-curl.sh "$tmp/real/curl"
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
# Logs the arguments (headers included), the body and the key config, then answers like fake-curl.
cfg="$(cat)"; prev=""; body=""
for a in "$@"; do [ "$prev" = --data-binary ] && body="$(cat "${a#@}")"; prev="$a"; done
echo "args $*" >> "$CALLS"; [ -z "$body" ] || echo "body $body" >> "$CALLS"
printf '%s' "$cfg" | "$REAL_CURL" "$@"
# A header file asked for (-D): write what a real answer would carry.
prev=""; for a in "$@"; do [ "$prev" = -D ] && printf 'HTTP/2 200\r\nRateLimit-Remaining: 4321\r\n\r\n' > "$a"; prev="$a"; done
CURL
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
echo "security $* STDIN[$(cat)]" >> "$CALLS"
case "$1" in find-generic-password) exit 44 ;; esac
exit 0
SEC
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/* "$tmp/real"/*
export PATH="$tmp/bin:$PATH" REAL_CURL="$tmp/real/curl" FIXTURES="$PWD/tests/fixtures" CALLS="$tmp/calls.log" DEPLOYS_CONFIG="$tmp/config" USER=tester
export HEROKU_API_KEY="hk_secret_key_123"
: > "$CALLS"
# shellcheck source=../../providers/heroku.sh
. ./providers/heroku.sh

R=3f1b8d9a-0001-4a2e-8c3b-5d6e7f8a9b01
expect "meta: no push switch, no cancel, rollback and logs yes" "$(heroku_meta | jq -c '[.id, .keyEnv[0], .caps.off, .caps.cancel, .caps.rollback, .caps.logs]')" '["heroku","HEROKU_API_KEY",false,false,true,true]'
j="$(heroku_json)"
expect "json: phases from the newest release" "$(echo "$j" | jq -cS 'map({(.name): .phase}) | add')" '{"alpha":"ready","beta":"building","delta":null,"epsilon":"ready","gamma":"failed"}'
expect "json: the sha comes from the newest succeeded deploy release" "$(echo "$j" | jq -c '.[] | select(.name == "alpha") | [.lastSha, .lastMsg, .url, .dashboardUrl]')" '["9f8e7d6","Deploy 9f8e7d6","https://alpha-1a2b3c4d5e6f.herokuapp.com","https://dashboard.heroku.com/apps/alpha"]'
expect "json: a release that is not a deploy gives no sha" "$(echo "$j" | jq -c '.[] | select(.name == "epsilon") | [.lastSha, .lastMsg, .paused]')" '[null,"Initial release",true]'
expect "json: a pending first release has no live sha" "$(echo "$j" | jq -c '.[] | select(.name == "beta") | .lastSha')" "null"
expect "json: fractions in a timestamp are read" "$(echo "$j" | jq -c '.[] | select(.name == "beta") | .lastAt')" "1772449200"
expect "has: prints the name, unknown is 1, odd names stay local" "$(heroku_has alpha):$(heroku_has nope >/dev/null; echo $?):$(: > "$CALLS"; heroku_has 'A/b' >/dev/null; echo $?):$(grep -c '^args' "$CALLS")" "alpha:1:1:0"

# Every call carries the version header; lists carry a Range; nothing carries the key in an argument.
: > "$CALLS"; heroku_latest alpha >/dev/null
expect "latest asks for one release, newest first" "$(grep -c 'Range: version ..; order=desc,max=1' "$CALLS")" "1"
expect "every call has the v3 Accept header" "$(grep -c 'Accept: application/vnd.heroku+json; version=3' "$CALLS")" "$(grep -c '^args' "$CALLS")"
expect "the key is in no argument" "$(grep -c 'hk_secret_key_123' "$CALLS")" "0"
expect "latest: succeeded and the dynos up is ready" "$(heroku_latest alpha | cut -f2,3)" "$(printf 'ready\tsucceeded')"
expect "latest: an app without a release is none" "$(heroku_latest delta)" "$(printf 'none\t\tnone')"
expect "status: a release id" "$(heroku_status alpha "$R" | cut -f1,2)" "$(printf '%s\tready' "$R")"
expect "status: an odd id is refused before a call" "$( : > "$CALLS"; (heroku_status alpha '../x') >/dev/null 2>&1; echo $?:"$(grep -c '^args' "$CALLS")")" "1:0"

# A release that succeeded while its dynos start (or crash) is not ready yet.
rm -rf "$tmp/fx"; cp -R tests/fixtures "$tmp/fx"; export FIXTURES="$tmp/fx"
printf '%s\n200\n' '[{"id":"d-1","type":"web","state":"starting"}]' > "$tmp/fx/heroku/GET_apps_alpha_dynos.json"
expect "status: dynos still starting means building" "$(heroku_status alpha "$R" | cut -f2,3)" "$(printf 'building\tstarting')"
printf '%s\n200\n' '[{"id":"d-1","type":"web","state":"crashed"}]' > "$tmp/fx/heroku/GET_apps_alpha_dynos.json"
expect "status: crashed dynos mean failed" "$(heroku_status alpha "$R" | cut -f2,3)" "$(printf 'failed\tcrashed')"
printf '%s\n200\n' '[{"id":"d-1","type":"web","state":"up"},{"id":"d-2","type":"run","state":"crashed"}]' > "$tmp/fx/heroku/GET_apps_alpha_dynos.json"
expect "R36: a crashed one-off dyno does not fail the release" "$(heroku_status alpha "$R" | cut -f2)" "ready"
export FIXTURES="$PWD/tests/fixtures"

# deploy = restart the dynos; the id is the live release.
: > "$CALLS"
d="$(heroku_deploy_json alpha)"
expect "deploy: the live release is the id" "$(echo "$d" | jq -c '[.id, .phase, .state]')" "[\"$R\",\"building\",\"restarting\"]"
expect "deploy: one restart, a DELETE on the dynos" "$(grep -c '^curl DELETE .*/apps/alpha/dynos' "$CALLS"):$(grep -c '^curl POST' "$CALLS")" "1:0"
expect "deploy: the address comes from the app itself, not the whole app list" "$(echo "$d" | jq -r .url):$(grep -c '^curl GET .*/apps$' "$CALLS")" "https://alpha-1a2b3c4d5e6f.herokuapp.com:0"
for o in --sha --preview --no-cache; do
  : > "$CALLS"; msg="$( (heroku_deploy_json alpha $o x) 2>&1 )"
  has "deploy $o is refused" "$msg" "Heroku cannot"
  expect "deploy $o sends nothing" "$(grep -c '^curl' "$CALLS")" "0"
done
expect "deploy: an app without a release has nothing to restart" "$( (heroku_deploy_json delta) 2>&1 | grep -c 'nothing to restart')" "1"

# history: the releases as a table; the description is not printed
: > "$CALLS"
h="$(table() { cat; }; heroku_history alpha 4)"
expect "history: header" "$(echo "$h" | head -n 1)" "$(printf 'WHEN (UTC)\tSTATE\tCOMMIT\tRELEASE\tTRIGGER\tLIVE')"
has "history: n asked in the Range" "$(cat "$CALLS")" "max=4"
expect "history: the live deploy" "$(echo "$h" | sed -n 2p)" "$(printf '2026-03-02 10:00\tsucceeded\t9f8e7d6\tv7\tdeploy\tyes')"
expect "history: an add-on release has no commit" "$(echo "$h" | sed -n 3p | cut -f3-6)" "$(printf -- '-\tv6\taddon\t-')"
expect "history: a failed deploy" "$(echo "$h" | sed -n 5p | cut -f2-5)" "$(printf 'failed\t0f0f0f0\tv4\tdeploy')"
case "$h" in *DATABASE*) fail "history: no description" "$h" ;; *) ok "history: no description" ;; esac
( heroku_history alpha 1x ) >/dev/null 2>&1; expect "history: a non-number is refused" "$?" 1

# rollback: a new release from the next older one that succeeded and has code (v6 has none).
: > "$CALLS"
: > "$CALLS"
t="$(heroku_rollback_target alpha)"
expect "rollback target: v5, with its commit and the live release, read only" "$(echo "$t" | jq -c '[.version, .id, .wasLive, (.liveId != null), (.createdAt | type)]'):$(grep -c '^curl POST' "$CALLS")" '[5,"3f1b8d9a-0003-4a2e-8c3b-5d6e7f8a9b03",true,true,"number"]:0'
expect "rollback target: none for an app with one release" "$( (heroku_rollback_target epsilon) >/dev/null 2>&1; echo $?)" "1"
: > "$CALLS"
rb="$(heroku_rollback alpha)"
expect "rollback: names the new release" "$(echo "$rb" | jq -c '[.phase, .version, .message]')" '["building",8,"Heroku: alpha is going back to v5 (a new release)"]'
expect "rollback: the body names v5's release" "$(grep '^body ' "$CALLS" | sed 's/^body //' | jq -r '.release')" "3f1b8d9a-0003-4a2e-8c3b-5d6e7f8a9b03"
expect "rollback: a release given by id is not called a version" "$(heroku_rollback alpha 3f1b8d9a-0003-4a2e-8c3b-5d6e7f8a9b03 | jq -r .message)" "Heroku: alpha is going back to release 3f1b8d9a-0003-4a2e-8c3b-5d6e7f8a9b03 (a new release)"
expect "rollback: an app with one release has nowhere to go" "$( (heroku_rollback epsilon) 2>&1 | grep -c 'no earlier release')" "1"

# logs: the end of the newest build, line breaks trimmed
expect "logs: the last two lines" "$(heroku_logs alpha 2 | tr '\n' '|')" "-----> Node.js app detected|-----> Build succeeded!|"
expect "logs: lines must be a number" "$( (heroku_logs alpha x) >/dev/null 2>&1; echo $?)" "2"
expect "logs: an app with no build says so" "$( (heroku_logs beta 5) 2>&1 | grep -c 'no build with a log')" "1"
: > "$CALLS"
expect "url" "$(heroku_url alpha)" "https://alpha-1a2b3c4d5e6f.herokuapp.com"
expect "url: one call for the app, not the app list" "$(grep -c '^curl GET' "$CALLS"):$(grep -c '^curl GET .*/apps/alpha$' "$CALLS")" "1:1"
expect "url --dashboard" "$(heroku_url alpha --dashboard)" "https://dashboard.heroku.com/apps/alpha"

for f in "heroku_off alpha" "heroku_cancel alpha x"; do
  : > "$CALLS"; msg="$( ($f) 2>&1 )"; rc=$?
  expect "$f is refused: $rc, nothing sent" "$rc:$(grep -c '^curl' "$CALLS")" "1:0"
  has "$f says so" "$msg" "Heroku cannot"
done

# errors: the host's message is kept; a refused key is said
rm -rf "$tmp/fx"; cp -R tests/fixtures "$tmp/fx"; export FIXTURES="$tmp/fx"
printf '%s\n422\n' '{"id":"invalid_params","message":"Release not found"}' > "$tmp/fx/heroku/POST_apps_alpha_releases.json"
expect "rollback: Heroku's own message comes through" "$( (heroku_rollback alpha) 2>&1 | grep -c 'HTTP 422 (Heroku refused it) \[E-HTTP-422\]: Release not found')" "1"
export FIXTURES="$PWD/tests/fixtures"
expect "a 401 names the fix" "$( (CURLSTUB=401 heroku_json) 2>&1 | grep -c 'check HEROKU_API_KEY')" "1"

# set-key
: > "$CALLS"
expect "set-key saves a working key" "$(printf 'hk_new\n' | heroku_set_key 2>&1 | tail -n 1)" "Heroku key saved and working."
expect "set-key: the key went to security on stdin" "$(grep -c '^security -i STDIN\[add-generic-password .* -s deploy-center-heroku -w "hk_new"\]' "$CALLS")" "1"
expect "set-key: and was in no curl argument" "$(grep '^args' "$CALLS" | grep -c hk_new)" "0"
: > "$CALLS"
expect "set-key refuses a key Heroku does not take" "$(printf 'hk_bad\n' | CURLSTUB=401 heroku_set_key 2>&1 | grep -c 'nothing was saved'):$(grep -c '^security -i' "$CALLS")" "1:0"
expect "set-key refuses a space or a quote" "$(printf 'a b\n' | heroku_set_key 2>&1 | grep -c 'does not look like'):$(printf 'a"b\n' | heroku_set_key 2>&1 | grep -c 'does not look like')" "1:1"

# More than one page of apps: 206 and Next-Range on the first answer, the Range comes back on the second.
mkdir -p "$tmp/pg"
cat > "$tmp/pg/curl" <<'CURL'
#!/bin/bash
cat >/dev/null; hdr=""; rng=""; prev=""
for a in "$@"; do [ "$prev" = -D ] && hdr="$a"; [ "$prev" = -H ] && case "$a" in Range:*) rng="$a" ;; esac; prev="$a"; done
echo "range[$rng]" >> "$CALLS"
if [ -z "$rng" ]; then
  printf 'HTTP/2 206\r\nNext-Range: id ]33333333-3333-4333-8333-333333333333..; max=200\r\n\r\n' > "$hdr"
  printf '[{"name":"one","id":"1"}]\n206'
else
  : > "$hdr"; printf '[{"name":"two","id":"2"}]\n200'
fi
CURL
chmod +x "$tmp/pg/curl"
: > "$CALLS"
expect "apps: a second page is read with the Next-Range" "$(PATH="$tmp/pg:$PATH" heroku_apps | jq -c 'map(.name)'):$(grep -c 'range\[Range: id \]3' "$CALLS")" '["one","two"]:1'

doc="$(heroku_doctor)"
expect "doctor: the key, the count and the rate limit from the header" "$(echo "$doc" | jq -c '[.key, .keyOk, .apps, .expiresAt, .rateLimit]')" '["env",true,5,null,{"remaining":4321,"resetAt":null}]'
expect "doctor: plenty left, no warning" "$(echo "$doc" | jq -c '.warning')" null
expect "doctor: under 10% left says so (IDEEN-72 #505)" "$( (heroku_ratelimit() { echo '{"remaining":120,"resetAt":null}'; }; heroku_doctor) | jq -r '.warning')" "rate limit nearly used up: 120 of about 4500 requests left this hour"
expect "doctor: a refused key is reported" "$(CURLSTUB=401 heroku_doctor | jq -c '[.keyOk, (.error | length > 0)]')" "[false,true]"
expect "ratelimit: no header is null" "$(printf 'HTTP/2 200\r\n\r\n' > "$tmp/h"; heroku_ratelimit "$tmp/h")" "null"

# A 429 with Retry-After: that many seconds are waited (not the fixed 3); over a minute is not waited at all.
mkdir -p "$tmp/rl"
cat > "$tmp/rl/curl" <<'CURL'
#!/bin/bash
cat >/dev/null; hdr=""; prev=""; for a in "$@"; do [ "$prev" = -D ] && hdr="$a"; prev="$a"; done
n=$(cat "$RLCOUNT" 2>/dev/null || echo 0); echo $((n+1)) > "$RLCOUNT"
if [ "$n" -lt "${RLFAIL:-1}" ]; then printf 'HTTP/2 429\r\nRetry-After: %s\r\n\r\n' "$RLWAIT" > "$hdr"; printf '{"message":"slow down"}\n429'
else : > "$hdr"; printf '[]\n200'; fi
CURL
printf '#!/bin/bash\necho "$1" >> "$SLEEPS"\n' > "$tmp/rl/sleep"
chmod +x "$tmp/rl"/*
export RLCOUNT="$tmp/rlcount" SLEEPS="$tmp/sleeps"
: > "$SLEEPS"; echo 0 > "$RLCOUNT"
RLWAIT=7 PATH="$tmp/rl:$PATH" heroku_call GET /apps >/dev/null 2>&1
expect "429: the Retry-After seconds are waited" "$(cat "$SLEEPS")" "7"
: > "$SLEEPS"; echo 0 > "$RLCOUNT"
RLFAIL=9 RLWAIT=500 PATH="$tmp/rl:$PATH" heroku_call GET /apps >/dev/null 2>&1; rc=$?
expect "429: a wait over a minute is not waited, the call fails" "$rc:$(cat "$SLEEPS" | wc -l | tr -d ' '):$(cat "$RLCOUNT")" "1:0:1"

( heroku_history ../x 5 ) >/dev/null 2>&1; rc=$?
expect "R36: history refuses a bad app name" "$rc" "1"

echo
[ "$fails" = 0 ] && echo "All Heroku tests passed." || { echo "$fails failed."; exit 1; }
