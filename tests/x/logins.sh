#!/bin/bash
# deploys logins (lib/x-logins.sh): entries from names.json and logins.json, state from the stamp file, no secret anywhere.
. "$(dirname "$0")/lib.sh"
set +e
echo '[{"id":"vercel:shop","name":"shop","platform":"vercel"},{"id":"render:api","name":"api","platform":"render"}]' > "$DEPLOYS_CONFIG/names.json"
echo '[{"id":"crm","url":"https://crm.example.test","role":"Tester"},{"id":"bad","url":""}]' > "$DEPLOYS_CONFIG/logins.json"
out="$(cli logins list --json)"
expect "entries: github, Vercel app, own one" "$(jq -r 'map(.id)|join(",")' <<<"$out")" "github,vercel:shop,crm"
expect "all missing at first" "$(jq -r 'map(.state)|unique|join(",")' <<<"$out")" "missing"
expect "role kept" "$(jq -r '.[]|select(.id=="crm")|.role' <<<"$out")" "Tester"
cli logins mark crm >/dev/null
expect "marked is signed in" "$(cli logins list --json | jq -r '.[]|select(.id=="crm")|.state')" "signed-in"
echo "{\"crm\": $(( $(date +%s) - 40*86400 ))}" > "$DEPLOYS_CONFIG/logins-state.json"
expect "old stamp is expired" "$(cli logins list --json | jq -r '.[]|select(.id=="crm")|.state')" "expired"
expect "unknown id refused" "$(cli logins open nope 2>&1 | head -1)" "Error: No login entry 'nope'. See: deploys logins list"
echo '[{"id":"x","url":"http://evil.test"}]' > "$DEPLOYS_CONFIG/logins.json"
has "http page not opened" "$(cli logins open x 2>&1)" "Only https"
echo '[{"id":"crm","url":"https://crm.example.test"}]' > "$DEPLOYS_CONFIG/logins.json"
echo "{\"crm\": $(( $(date +%s) - 12*86400 ))}" > "$DEPLOYS_CONFIG/logins-state.json"
expect "close to the end is expiring" "$(cli logins list --json | jq -r '.[]|select(.id=="crm")|.state')" "expiring"
has "watch warns" "$(cli logins watch 2>&1)" "crm: expiring"
expect "watch exit 1" "$(cli logins watch >/dev/null 2>&1; echo $?)" "1"
# One notification per state, not one per run.
rm -f "$DEPLOYS_CONFIG/logins-notified.json"
watch() { DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD="cat >> '$tmp/said'" cli logins watch >/dev/null 2>&1; }
said() { grep -c 'Sign in again' "$tmp/said" 2>/dev/null; }
watch; watch; expect "watch: the same state is told once" "$(said)" "1"
echo "{\"crm\": $(( $(date +%s) - 40*86400 ))}" > "$DEPLOYS_CONFIG/logins-state.json"; watch; watch
expect "watch: expired is news once more" "$(said)" "2"
cli logins mark crm >/dev/null; watch
echo "{\"crm\": $(( $(date +%s) - 40*86400 ))}" > "$DEPLOYS_CONFIG/logins-state.json"; watch
expect "watch: after signing in again it is told again" "$(said)" "3"
# Which account belongs to which service.
echo '[{"id":"crm","url":"https://crm.example.test","profile":"P1"}]' > "$DEPLOYS_CONFIG/logins.json"
expect "account: nothing known, nothing printed" "$(cli logins account)" ""
cli logins account crm me@example.test --note "owner" >/dev/null
expect "account kept, the rest of the entry stays" "$(jq -r '.[0]|.role+"/"+.note+"/"+.profile' "$DEPLOYS_CONFIG/logins.json")" "me@example.test/owner/P1"
cli logins account crm you@example.test >/dev/null
expect "account changed, note stays" "$(cli logins account --json | jq -r '.[0]|.account+"/"+.note')" "you@example.test/owner"
has "new id needs an address" "$(cli logins account shop-a a@example.test 2>&1)" "Add it with --url"
cli logins account shop-a a@example.test --url https://admin.example.test/a >/dev/null
cli logins account shop-b b@example.test --url https://admin.example.test/b >/dev/null
expect "two shops on one host" "$(cli logins account | grep -c admin.example.test)" "2"
cli logins account vercel:shop v@example.test >/dev/null
expect "derived entry keeps its address, no double" "$(cli logins list --json | jq -r '[.[]|select(.id=="vercel:shop")|.url+" "+.role]|join(",")')" "https://shop.vercel.app v@example.test"
hook="$PWD/integrations/claude-code/scripts/session-accounts.sh"
has "hook: a session gets the accounts" "$(echo '{}' | DEPLOYS="$PWD/deploys" bash "$hook" | jq -r '.hookSpecificOutput.additionalContext')" "a@example.test"
expect "hook: off" "$(echo '{}' | DEPLOYS="$PWD/deploys" CLAUDE_PLUGIN_OPTION_ACCOUNTS_HINT=false bash "$hook")" ""
cli logins account crm - >/dev/null
expect "forgotten" "$(cli logins account --json | jq 'any(.[]; .id=="crm")')" "false"
has "only https" "$(cli logins account x y --url http://x.test 2>&1)" "https://"
echo 'broken' > "$DEPLOYS_CONFIG/logins.json"
has "damaged file is not overwritten" "$(cli logins account crm z --url https://x.test 2>&1; cat "$DEPLOYS_CONFIG/logins.json")" "broken"
# Chrome's own cookie file (host, name, expiry in the clear): a fake one.
if command -v sqlite3 >/dev/null 2>&1; then
  export DEPLOYS_CHROME_DIR="$tmp/chrome"; mkdir -p "$DEPLOYS_CHROME_DIR/Default/Network"
  far=$(( (($(date +%s) + 30*86400) + 11644473600) * 1000000 ))
  sqlite3 "$DEPLOYS_CHROME_DIR/Default/Network/Cookies" "create table cookies(host_key text, name text, expires_utc integer); insert into cookies values('.example.test','session_id',$far),('.example.test','_ga',$far);"
  echo '[{"id":"crm","url":"https://crm.example.test"},{"id":"other","url":"https://other.test"}]' > "$DEPLOYS_CONFIG/logins.json"
  out="$(cli logins list --json)"
  expect "chrome cookie: signed in" "$(jq -r '.[]|select(.id=="crm")|.state+"/"+.source' <<<"$out")" "signed-in/chrome"
  expect "no cookie: falls back" "$(jq -r '.[]|select(.id=="other")|.source' <<<"$out")" "mark"
fi
# The bridge to the app: a made-up app answers and keeps what it was asked.
unset DEPLOYS_CHROME_DIR
echo '[{"id":"crm","url":"https://crm.example.test/start"}]' > "$DEPLOYS_CONFIG/logins.json"
export DEPLOYS_TESTING=1 DEPLOYS_CLAUDE_BROWSER_DIR="$tmp/cb" DEPLOYS_CLAUDE_BROWSER_NOAPP=1
expect "access: unknown without the app" "$(cli logins list --json | jq -r '.[]|select(.id=="crm")|.access')" "unknown"
mkdir -p "$tmp/cb/inbox" "$tmp/cb/outbox"
# It answers as long as the suite runs: a fixed number of rounds was over too soon on a busy Mac, and each question then waited 12 minutes.
( while [ -d "$tmp" ]; do for f in "$tmp"/cb/inbox/*.json; do [ -f "$f" ] || continue
    id="$(basename "$f" .json)"; c="$(jq -r .cmd "$f")"; mv "$f" "$tmp/asked-$c.json"
    case "$c" in
      login-stored) a='{"ok":true,"stored":{"crm":true},"browser":{"crm":"connected"}}'; [ ! -f "$tmp/stored" ] || a="$(cat "$tmp/stored")" ;;
      login-request) a='{"ok":false,"result":"denied","error":"the person said no"}'
        case "$(jq -r .url "$tmp/asked-$c.json")" in
          *[Nn]ew.example.test*) a='{"ok":true,"result":"signed-in"}' ;;
          *junk.example.test*) a='{"ok":false,"result":"discarded","error":"not wanted"}' ;;
          *closed.example.test*) a='{"ok":false,"result":"refused","error":"closed"}' ;;
        esac ;;
      login-check) a='{"ok":false,"result":"signed-out"}'; [ ! -f "$tmp/check" ] || a="$(cat "$tmp/check")" ;;
      login-page) a='{"ok":true,"result":"ok","url":"https://crm.example.test/x","title":"CRM","text":"Hello","truncated":false,"fields":["Search"],"buttons":["Show key"],"signInForm":false}' ;;
      *) a='{"ok":true,"result":"ok"}' ;;
    esac
    printf '%s' "$a" > "$tmp/cb/outbox/.$id"; mv "$tmp/cb/outbox/.$id" "$tmp/cb/outbox/$id.json"
  done; sleep 0.1; done ) & app=$!
expect "access: yes from the app" "$(cli logins list --json | jq -r '.[]|select(.id=="crm")|.access+"/"+.browser')" "yes/connected"
echo '{"ok":true,"stored":{},"browser":{},"checked":{"crm":"signed-out"}}' > "$tmp/stored"
expect "list: what the page showed beats the guess" "$(cli logins list --json | jq -r '.[]|select(.id=="crm")|.state+"/"+.checked')" "expired/signed-out"
echo '[{"id":"crm","url":"https://crm.example.test/start"},{"id":"never","url":"https://never.example.test"}]' > "$DEPLOYS_CONFIG/logins.json"
echo '{"ok":true,"stored":{},"browser":{"never":"missing"},"checked":{"never":"signed-out"}}' > "$tmp/stored"
expect "list: a site never signed in stays missing" "$(cli logins list --json | jq -r '.[]|select(.id=="never")|.state')" "missing"
echo '[{"id":"crm","url":"https://crm.example.test/start"}]' > "$DEPLOYS_CONFIG/logins.json"
rm -f "$tmp/stored"
echo '{"ok":false,"result":"needs-person","error":"wants a passkey"}' > "$tmp/check"
out="$(DEPLOYS_LOGIN_POLL=1 cli logins wait crm --timeout 2 2>&1)"; has "wait: a status line with the hint" "$out" "crm is needs-person (wants a passkey), waiting"
echo '{"ok":false,"result":"unknown"}' > "$tmp/check"; rm -f "$tmp/asked-login-request.json"
out="$(DEPLOYS_LOGIN_POLL=1 cli logins wait crm --timeout 2 2>&1)"; expect "wait: unknown is not signed in" "$?" "3"
expect "wait: unknown asks for nothing" "$([ -f "$tmp/asked-login-request.json" ] && echo asked || echo no)" "no"
rm -f "$tmp/check"
out="$(cli logins wait crm --timeout 30 2>&1)"; expect "wait: a no ends it" "$?" "1"; has "wait: says why" "$out" "the person said no"
rm -f "$tmp/asked-login-request.json"
echo '{"ok":false,"result":"needs-person"}' > "$tmp/check"
out="$(DEPLOYS_LOGIN_POLL=1 cli logins wait crm --timeout 2 2>&1)"; expect "wait: timeout has a code of its own" "$?" "3"; has "wait: says so" "$out" "not signed in after 2 seconds"
expect "wait: a page that waits for the person is not asked for again" "$([ -f "$tmp/asked-login-request.json" ] && echo asked || echo no)" "no"
echo '{"ok":true,"result":"signed-in"}' > "$tmp/check"
expect "wait: signed in" "$(cli logins wait crm)" "Signed in: crm"
rm -f "$tmp/check"
out="$(cli logins request crm 2>&1)"; expect "request: a no fails" "$?" "1"; has "request: says why" "$out" "the person said no"
out="$(cli logins page crm /x --session "My task" 2>&1)"; has "page: text" "$out" "Hello"; has "page: fields" "$out" "Fields: Search"; has "page: icon buttons" "$out" "Buttons without a text: Show key"
expect "page: address and name sent" "$(jq -r '.url+" "+.session' "$tmp/asked-login-page.json")" "https://crm.example.test/x My task"
expect "show: says it" "$(cli logins show crm)" "Shown in Deploy Center: crm"
expect "show: only the entry's address" "$(jq -r .url "$tmp/asked-login-show.json")" "https://crm.example.test/start"
cli logins type crm Search -- "-a b" >/dev/null 2>&1
expect "type: field and text sent" "$(jq -r '.field+"|"+.text' "$tmp/asked-login-type.json")" "Search|-a b"
cli logins click crm More "Order paid" >/dev/null 2>&1
expect "click: text and row sent" "$(jq -r '.text+"|"+.field' "$tmp/asked-login-click.json")" "More|Order paid"
# A key from one page to another: both addresses and the names go to the app, never a value.
echo '[{"id":"crm","url":"https://crm.example.test/start"},{"id":"shop","url":"https://shop.example.test/x"}]' > "$DEPLOYS_CONFIG/logins.json"
has "handover: says what it did" "$(cli logins handover shop /hooks crm /settings --show "Show key" --field Secret --save Save 2>&1)" "Handed over"
expect "handover: both pages and names sent" "$(jq -r '[.url,.to,.show,.field,.save]|join("|")' "$tmp/asked-login-handover.json")" "https://shop.example.test/hooks|https://crm.example.test/settings|Show key|Secret|Save"
has "handover: every name is needed" "$(cli logins handover shop /hooks crm /settings --show X --field Y 2>&1)" "Usage:"
has "handover: unknown target" "$(cli logins handover shop /hooks nope /x --show X --field Y --save Z 2>&1)" "No login entry 'nope'"
echo '[{"id":"crm","url":"https://crm.example.test/start"}]' > "$DEPLOYS_CONFIG/logins.json"
# The app is restarted while a question is open: the sign-in is asked again, a click is not repeated.
export DEPLOYS_CLAUDE_BROWSER_DIR="$tmp/cb2"; mkdir -p "$tmp/cb2/inbox" "$tmp/cb2/outbox"
restart() {  # <command> [args]: takes the request, "restarts", answers a second one
  local n=0 g i; echo 1 > "$tmp/cb2/pid"; : > "$tmp/cb2/n"
  ( while [ -d "$tmp" ]; do for g in "$tmp"/cb2/inbox/*.json; do [ -f "$g" ] || continue
      n=$((n + 1)); echo "$n" > "$tmp/cb2/n"; mv "$g" "$tmp/again.json"
      if [ "$n" = 1 ]; then echo 2 > "$tmp/cb2/pid"; else printf '{"ok":true,"result":"signed-in"}' > "$tmp/cb2/outbox/$(basename "$g")"; exit; fi
    done; sleep 0.1; done ) & g=$!
  cli logins "$@" 2>&1; kill "$g" 2>/dev/null; wait "$g" 2>/dev/null
}
cli logins account crm me@example.test >/dev/null
has "restart: the sign-in is asked again" "$(restart request crm)" "Signed in"
expect "request: the account is named to the app" "$(jq -r .account "$tmp/again.json")" "me@example.test"
has "restart: a click is not repeated" "$(restart click crm Next)" "was restarted"
expect "restart: the click went out once" "$(cat "$tmp/cb2/n")" "1"
export DEPLOYS_CLAUDE_BROWSER_DIR="$tmp/cb"
has "path must be a path" "$(cli logins page crm evil.test 2>&1)" "starts with /"
has "unknown entry refused" "$(cli logins click nope Next 2>&1)" "No login entry 'nope'"
# A site that is not listed: an entry without a login, once; a discarded one is not proposed again.
f="$DEPLOYS_CONFIG/logins.json"
has "new site: signed in" "$(cli logins request "https://New.example.test/login?token=abc#x" --session "My task" 2>&1)" "Signed in. See the page: deploys logins page new.example.test"
expect "new site: entry" "$(jq -c '.[-1]' "$f")" '{"id":"new.example.test","label":"new.example.test","url":"https://New.example.test/login","proposed":true,"by":"My task"}'
expect "new site: said so to the app" "$(jq -r .proposed "$tmp/asked-login-request.json")" "true"
cli logins request https://new.example.test/other >/dev/null 2>&1
expect "known host: no second entry" "$(jq length "$f")/$(jq -r .proposed "$tmp/asked-login-request.json")" "2/false"
cli logins request https://junk.example.test >/dev/null 2>&1; rm -f "$tmp/asked-login-request.json"
has "discarded: not proposed again" "$(cli logins request https://junk.example.test/x 2>&1)" "do not ask for it again"
expect "discarded: the app is not asked, the list leaves it out" "$([ -f "$tmp/asked-login-request.json" ] && echo asked)$(cli logins list --json | jq '[.[]|select(.id=="junk.example.test")]|length')" "0"
cli logins request https://closed.example.test >/dev/null 2>&1
expect "closed site: no entry" "$(jq '[.[]|select(.id=="closed.example.test")]|length' "$f")" "0"
for u in http://new.example.test https://me:pw@new.example.test https://new.example.test:8443 https://localhost "https://a.example.test/x y" "https://"; do
  has "address refused: $u" "$(cli logins request "$u" 2>&1)" "Only a plain https address"
done
expect "logins.json stays private" "$(stat -f %Lp "$f" 2>/dev/null || stat -c %a "$f")" "600"
echo '{broken' > "$f"; has "damaged file: nothing written" "$(cli logins request https://new.example.test 2>&1)" "damaged JSON"; expect "damaged file kept" "$(cat "$f")" "{broken"
kill "$app" 2>/dev/null
[ "$fails" = 0 ]
