#!/bin/bash
# deploys provider-status (lib/x-provider-status.sh): the public status pages, with a stand-in curl.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
u="${*: -1}"; echo "$u" >> "$CURL_LOG"
case "$u" in
  *githubstatus*) echo '{"status":{"indicator":"none","description":"All Systems Operational"}}' ;;
  *vercel-status*) echo '{"status":{"indicator":"major","description":"Major System Outage\u001b[31m"}}' ;;
  *status.render*) echo 'not json' ;;
  *) exit 22 ;;
esac
C
chmod +x "$tmp/bin/curl"; export CURL_LOG="$tmp/curl.log"; : > "$CURL_LOG"
o="$(PATH="$tmp/bin:$PATH" cli provider-status github)"; rc=$?
has "ok line" "$o" "ok       github  All Systems Operational"; expect "exit 0 when calm" "$rc" "0"
o="$(PATH="$tmp/bin:$PATH" cli provider-status github vercel render netlify)"; rc=$?
has "incident" "$o" "INCIDENT vercel  Major System Outage"
has "unexpected body is unknown" "$o" "unknown  render"
has "no answer is unknown" "$o" "unknown  netlify"
expect "exit 1 on an incident" "$rc" "1"
expect "no escape code" "$(grep -c $'\x1b' <<<"$o")" "0"
expect "json" "$(PATH="$tmp/bin:$PATH" cli provider-status github vercel --json | jq -c '[.incidents, (.providers | length)]')" "[1,2]"
expect "only status.json pages are asked" "$(grep -vc '/api/v2/status.json$' "$CURL_LOG")" "0"
cli provider-status nope >/dev/null 2>&1; expect "an unknown provider exits 2" "$?" "2"
exit "$fails"
