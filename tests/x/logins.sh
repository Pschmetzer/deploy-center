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
[ "$fails" = 0 ]
