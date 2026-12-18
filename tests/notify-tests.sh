#!/bin/bash
# tests/notify-tests.sh — `deploys notify`: one notice, `check` once per finding, the webhook URL never on a command line.
set -u
. "$(dirname "$0")/isolate.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T" "$HOME"' EXIT
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }
mkdir -p "$T/c" "$T/fx" "$T/bin"
export DEPLOYS_CONFIG="$T/c" DEPLOYS_JOURNAL="$T/j" DEPLOYS_NOTIFY_FIXTURE="$T/fx" DEPLOYS_NOTIFY=0
echo '[{"name":"default","loggedIn":false},{"name":"work","loggedIn":false},{"name":"alt","loggedIn":true}]' > "$T/fx/accounts.json"
echo '{"accounts":[{"sessions":[{"id":"s1","title":"Fix the login","state":"waiting"},{"id":"s2","title":"x","state":"running"}]}]}' > "$T/fx/waiting.json"
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"; old="$(date -u -d '2 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-2d +%Y-%m-%dT%H:%M:%SZ)"
printf '{"at":"%s","platform":"Vercel","name":"app-one","result":"failed"}\n{"at":"%s","platform":"Vercel","name":"app-old","result":"failed"}\n{"at":"%s","platform":"Vercel","name":"app-fixed","result":"failed"}\n{"at":"%s","platform":"Vercel","name":"app-fixed","result":"live"}\n' "$now" "$old" "$now" "$now" > "$T/j"
printf '#!/bin/bash\necho "$@" >> "%s/curl-args"; cat >> "%s/curl-stdin"; printf "${FAKE_CODE:-204}"\n' "$T" "$T" > "$T/bin/curl"; chmod +x "$T/bin/curl"
export PATH="$T/bin:$PATH"
N="bash $ROOT/deploys notify"
URL='https://hooks.example.test/SECRETPATH'
out="$(DEPLOYS_NOTIFY_URL=$URL $N check --dry-run)"
[ "$(printf '%s\n' "$out" | grep -c 'dry run')" = 3 ] && ok "three findings: red build, signed-out account, waiting session" || bad "dry: $out"
case "$out" in *app-old*|*app-fixed*|*"account default"*|*alt*) bad "a stale, fixed or default thing was told: $out" ;; *) ok "an old, a fixed and the default account are not told" ;; esac
[ ! -e "$T/c/notify-state.json" ] && [ ! -e "$T/curl-args" ] && ok "--dry-run sends nothing and keeps no state" || bad "dry run left traces"
out="$(DEPLOYS_NOTIFY_URL=$URL $N check)"
[ "$(grep -c '^data' "$T/curl-stdin")" = 3 ] && ok "three posts to the webhook" || bad "posts: $(cat "$T/curl-stdin" 2>/dev/null)"
! grep -q SECRETPATH "$T/curl-args" && ok "the URL is on no command line" || bad "URL in curl args"
case "$out" in *SECRETPATH*) bad "URL printed" ;; *) ok "the URL is not printed" ;; esac
rm -f "$T/curl-stdin"
out="$(DEPLOYS_NOTIFY_URL=$URL $N check)"
[ ! -e "$T/curl-stdin" ] && ok "told once: the second run is quiet ($out)" || bad "told twice"
printf '{"accounts":[{"sessions":[{"id":"s9","title":"Another","state":"waiting"}]}]}' > "$T/fx/waiting.json"
DEPLOYS_NOTIFY_URL=$URL $N check >/dev/null
[ "$(grep -c Another "$T/curl-stdin")" = 1 ] && ok "a new waiting session is told" || bad "new session"
[ "$(jq -c '.told | map(select(startswith("wait:")))' "$T/c/notify-state.json")" = '["wait:s9"]' ] && ok "a session that stopped waiting leaves the state" || bad "state: $(cat "$T/c/notify-state.json")"
# one notice, the file as the source, the plain format
rm -f "$T/curl-stdin" "$T/curl-args"; printf '%s\nplain\n' "$URL" > "$T/c/notify-webhook"; chmod 600 "$T/c/notify-webhook"
$N 'Say "hi"' && grep -q '^data = "Say \\"hi\\""$' "$T/curl-stdin" && ok "notice with quotes, plain format, URL from the file" || bad "plain: $(cat "$T/curl-stdin" 2>/dev/null)"
! grep -q SECRETPATH "$T/curl-args" && ok "file source: URL on no command line" || bad "URL in args (file)"
[ "$($N status --json | jq -r '.webhook.source')" = file ] && [ "$($N status | grep -c SECRETPATH)" = 0 ] && ok "status names the source, never the URL" || bad "status"
FAKE_CODE=500 $N 'x' 2>"$T/err"; rc=$?
[ "$rc" = 1 ] && grep -q 'HTTP 500' "$T/err" && ! grep -q SECRETPATH "$T/err" && ok "a failing webhook: exit 1, code named, URL not" || bad "failure: rc=$rc $(cat "$T/err")"
printf 'http://insecure.example.test/x\n' > "$T/c/notify-webhook"
$N 'x' >/dev/null 2>&1; [ $? = 0 ] && [ "$($N status --json | jq -r .webhook.set)" = false ] && ok "an http URL is not used" || bad "http url"
$N check --hours 0 >/dev/null 2>&1; [ $? = 2 ] && ok "--hours 0 is a usage error" || bad "--hours 0"
$N >/dev/null 2>&1; [ $? = 2 ] && ok "no text: usage, exit 2" || bad "no args"
exit "$fail"
