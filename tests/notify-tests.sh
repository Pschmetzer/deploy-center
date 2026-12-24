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
# A fake curl: the config on stdin goes to curl-stdin, the arguments to curl-args, the posted body (--data-binary @file) to curl-body.
cat > "$T/bin/curl" <<'FAKE'
#!/bin/bash
[ "${1:-}" = "--help" ] && exit 0
T="$(dirname "$0")/.."
echo "$@" >> "$T/curl-args"; cat >> "$T/curl-stdin"
prev=""; for a in "$@"; do [ "$prev" = "--data-binary" ] && cat "${a#@}" >> "$T/curl-body" && echo >> "$T/curl-body"; prev="$a"; done
code="${FAKE_CODE:-204}"
[ "$code" -lt 400 ] || { echo "curl: (22) The requested URL returned error: $code" >&2; exit 22; }
exit 0
FAKE
chmod +x "$T/bin/curl"
export PATH="$T/bin:$PATH"
N="bash $ROOT/deploys notify"
URL='https://hooks.example.test/SECRETPATH'
out="$(DEPLOYS_NOTIFY_URL=$URL $N check --dry-run)"
[ "$(printf '%s\n' "$out" | grep -c 'dry run')" = 3 ] && ok "three findings: red build, signed-out account, waiting session" || bad "dry: $out"
case "$out" in *app-old*|*app-fixed*|*"account default"*|*alt*) bad "a stale, fixed or default thing was told: $out" ;; *) ok "an old, a fixed and the default account are not told" ;; esac
[ ! -e "$T/c/notify-state.json" ] && [ ! -e "$T/curl-args" ] && ok "--dry-run sends nothing and keeps no state" || bad "dry run left traces"
out="$(DEPLOYS_NOTIFY_URL=$URL $N check)"
[ "$(grep -c '^url' "$T/curl-stdin")" = 3 ] && ok "three posts to the webhook" || bad "posts: $(cat "$T/curl-stdin" 2>/dev/null)"
! grep -q SECRETPATH "$T/curl-args" && ok "the URL is on no command line" || bad "URL in curl args"
case "$out" in *SECRETPATH*) bad "URL printed" ;; *) ok "the URL is not printed" ;; esac
rm -f "$T/curl-stdin" "$T/curl-body"
out="$(DEPLOYS_NOTIFY_URL=$URL $N check)"
[ ! -e "$T/curl-stdin" ] && ok "told once: the second run is quiet ($out)" || bad "told twice"
printf '{"accounts":[{"sessions":[{"id":"s9","title":"Another","state":"waiting"}]}]}' > "$T/fx/waiting.json"
DEPLOYS_NOTIFY_URL=$URL $N check >/dev/null
[ "$(grep -c Another "$T/curl-body")" = 1 ] && ok "a new waiting session is told" || bad "new session"
[ "$(jq -c '.told | map(select(startswith("wait:")))' "$T/c/notify-state.json")" = '["wait:s9"]' ] && ok "a session that stopped waiting leaves the state" || bad "state: $(cat "$T/c/notify-state.json")"
# one notice, the file as the source, the plain format
rm -f "$T/curl-stdin" "$T/curl-args" "$T/curl-body"; printf '%s\nplain\n' "$URL" > "$T/c/notify-webhook"; chmod 600 "$T/c/notify-webhook"
$N 'Say "hi"' && [ "$(cat "$T/curl-body")" = 'Say "hi"' ] && grep -q 'text/plain' "$T/curl-args" && ok "notice with quotes, plain format (the bare text), URL from the file" || bad "plain: $(cat "$T/curl-body" 2>/dev/null)"
! grep -q SECRETPATH "$T/curl-args" && ok "file source: URL on no command line" || bad "URL in args (file)"
[ "$($N status --json | jq -r '.webhook.source')" = file ] && [ "$($N status | grep -c SECRETPATH)" = 0 ] && ok "status names the source, never the URL" || bad "status"
FAKE_CODE=500 $N 'x' 2>"$T/err"; rc=$?
[ "$rc" = 1 ] && grep -q 'HTTP 500' "$T/err" && ! grep -q SECRETPATH "$T/err" && ok "a failing webhook: exit 1, code named, URL not" || bad "failure: rc=$rc $(cat "$T/err")"
# the format follows the host; a text cannot ping a channel; a long text is cut for Discord
printf '%s\n' 'https://hooks.slack.com/services/T0/B0/SECRETPATH' > "$T/c/notify-webhook"
rm -f "$T/curl-body"; $N 'Fix @everyone <!channel> now'
[ "$(jq -r .text "$T/curl-body")" = 'Fix @everyone &lt;!channel&gt; now' ] && ok "slack host: JSON text, < and > escaped (no channel ping)" || bad "slack: $(cat "$T/curl-body")"
printf '%s\n' 'https://discord.com/api/webhooks/1/SECRETPATH' > "$T/c/notify-webhook"
rm -f "$T/curl-body"; $N "hi @everyone $(head -c 3000 /dev/zero | tr '\0' x)"
[ "$(jq -c '.allowed_mentions' "$T/curl-body")" = '{"parse":[]}' ] && [ "$(jq -r '.content | length' "$T/curl-body")" -lt 2000 ] && ok "discord host: mentions off, a long text is cut" || bad "discord: $(head -c 200 "$T/curl-body")"
printf '%s\n' 'https://ntfy.sh/SECRETPATH' > "$T/c/notify-webhook"
rm -f "$T/curl-body" "$T/curl-args"; $N 'plain ntfy'
[ "$(cat "$T/curl-body")" = 'plain ntfy' ] && grep -q 'text/plain' "$T/curl-args" && ok "ntfy host: the bare text, not JSON" || bad "ntfy: $(cat "$T/curl-body")"
rm -f "$T/curl-body"; DEPLOYS_NOTIFY_FORMAT=teams $N 'x' && jq -e '.attachments[0].contentType == "application/vnd.microsoft.card.adaptive"' "$T/curl-body" >/dev/null && ok "DEPLOYS_NOTIFY_FORMAT is honoured" || bad "format env"
# notify-test: the webhook is tested too, the URL is never shown
printf '%s\n' "$URL" > "$T/c/notify-webhook"
T_="bash $ROOT/deploys notify-test"
out="$($T_ 2>&1)"; rc=$?
[ "$rc" = 0 ] && case "$out" in *"Webhook: ok."*) true ;; *) false ;; esac && ok "notify-test: a working webhook is ok, exit 0" || bad "notify-test ok: rc=$rc $out"
out="$(FAKE_CODE=404 $T_ 2>&1)"; rc=$?
[ "$rc" = 1 ] && case "$out" in *"Webhook: failed (HTTP 404)"*) true ;; *) false ;; esac && ! printf '%s' "$out" | grep -q SECRETPATH && ok "notify-test: a broken webhook shows the HTTP code, exit 1, no URL" || bad "notify-test 404: rc=$rc $out"
j="$(FAKE_CODE=500 $T_ --json 2>&1)"
[ "$(jq -r '.webhook.set,.webhook.ok,.webhook.result' <<<"$j" | tr '\n' ' ')" = "true false HTTP 500 " ] && ok "notify-test --json: webhook set, not ok, HTTP 500" || bad "notify-test json: $j"
rm -f "$T/c/notify-webhook"
out="$($T_ 2>&1)"; rc=$?
[ "$rc" = 0 ] && case "$out" in *"Webhook: not set"*) true ;; *) false ;; esac && ok "notify-test: no webhook is not a failure" || bad "notify-test none: rc=$rc $out"
printf 'http://insecure.example.test/x\n' > "$T/c/notify-webhook"
$N 'x' >/dev/null 2>&1; [ $? = 0 ] && [ "$($N status --json | jq -r .webhook.set)" = false ] && ok "an http URL is not used" || bad "http url"
$N check --hours 0 >/dev/null 2>&1; [ $? = 2 ] && ok "--hours 0 is a usage error" || bad "--hours 0"
$N >/dev/null 2>&1; [ $? = 2 ] && ok "no text: usage, exit 2" || bad "no args"
# A broken webhook: the own command says each finding once; only the webhook is tried again on the next run.
rm -rf "$T/c2" "$T/cmdlog" "$T/curl-stdin"; mkdir -p "$T/c2"; rm -f "$T/c/notify-webhook"
printf '{"accounts":[{"sessions":[]}]}' > "$T/fx/waiting.json"; echo '[]' > "$T/fx/accounts.json"
for _ in 1 2; do FAKE_CODE=500 DEPLOYS_CONFIG="$T/c2" DEPLOYS_NOTIFY_URL=$URL DEPLOYS_NOTIFY_CMD="cat >> $T/cmdlog" $N check >/dev/null 2>&1; done
[ "$(wc -l < "$T/cmdlog" | tr -d ' ')" = 1 ] && ok "a broken webhook: the own command ran once for the finding" || bad "command ran $(wc -l < "$T/cmdlog" | tr -d ' ') times"
[ "$(grep -c '^url' "$T/curl-stdin")" = 2 ] && ok "the webhook is tried again on the next run" || bad "webhook tries: $(grep -c '^url' "$T/curl-stdin")"
DEPLOYS_CONFIG="$T/c2" DEPLOYS_NOTIFY_URL=$URL DEPLOYS_NOTIFY_CMD="cat >> $T/cmdlog" $N check >/dev/null 2>&1
[ "$(wc -l < "$T/cmdlog" | tr -d ' ')" = 1 ] && [ "$(jq -c '.local' "$T/c2/notify-state.json")" = '[]' ] && ok "once the webhook works, the finding is told and the local mark is gone" || bad "state: $(cat "$T/c2/notify-state.json")"
exit "$fail"
