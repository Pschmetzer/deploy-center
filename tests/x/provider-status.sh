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
  *status.claude*) echo '{"status":{"indicator":"minor","description":"Elevated errors"}}' ;;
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
o="$(PATH="$tmp/bin:$PATH" cli provider-status)"; has "Claude is asked without being named" "$o" "INCIDENT claude  Elevated errors"
expect "json" "$(PATH="$tmp/bin:$PATH" cli provider-status github vercel --json | jq -c '[.incidents, (.providers | length)]')" "[1,2]"
expect "only status.json pages are asked" "$(grep -vc '/api/v2/status.json$' "$CURL_LOG")" "0"
cli provider-status nope >/dev/null 2>&1; expect "an unknown provider exits 2" "$?" "2"
o="$(bash -c '. lib/x-provider-status.sh; pstatus_row claude ""')"
expect "an unreadable Claude page is unknown" "$(jq -r .indicator <<<"$o")" "unknown"
# --components / --uses: only a component you use counts
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
u="${*: -1}"
case "$u" in
  *vercel-status*/status.json) echo '{"status":{"indicator":"minor","description":"Partially Degraded Service"}}' ;;
  *vercel-status*/components.json) echo '{"components":[{"name":"Dashboard","status":"degraded_performance"},{"name":"Builds","status":"operational"},{"name":"Edge Network","status":"operational"},{"name":"Group","group":true,"status":"degraded_performance"}]}' ;;
  *githubstatus*/status.json) echo '{"status":{"indicator":"minor","description":"Minor Service Outage"}}' ;;
  *githubstatus*/components.json) echo '{"components":[{"name":"Git Operations","status":"partial_outage"}]}' ;;
  *) exit 22 ;;
esac
C
o="$(PATH="$tmp/bin:$PATH" cli provider-status vercel --components)"; rc=$?
has "components: the affected one is listed" "$o" "- Dashboard: degraded_performance"; expect "components: still an incident without --uses" "$rc" "1"
o="$(PATH="$tmp/bin:$PATH" cli provider-status vercel --uses Builds,Edge)"; rc=$?
has "uses: an incident outside your components is quiet" "$o" "none of the components you use is affected"; expect "uses: exit 0" "$rc" "0"
o="$(PATH="$tmp/bin:$PATH" cli provider-status github --uses 'git operations')"; rc=$?
has "uses: a component you use alarms" "$o" "INCIDENT github"; expect "uses: exit 1" "$rc" "1"
expect "pstatus_components: a body that is not JSON is null" "$(bash -c '. lib/x-provider-status.sh; pstatus_components "nope" ""')" "null"

# A page of your own named claude, from before it was built in: asked once, at your address, and still changeable.
echo 'claude=https://status.example.com' > "$DEPLOYS_CONFIG/status-pages.txt"
o="$(PATH="$tmp/bin:$PATH" cli provider-status --json 2>&1)"
expect "own claude page: one row" "$(jq '[.providers[] | select(.provider == "claude")] | length' <<<"$o")" "1"
expect "own claude page: your address" "$(bash -c '. lib/x-provider-status.sh; CONFIG_DIR="$1"; pstatus_url claude' _ "$DEPLOYS_CONFIG")" "https://status.example.com"
has "own claude page: add still works" "$(cli provider-status add claude https://status.example.org 2>&1)" "Added claude"
echo 'anthropic=https://status.claude.com' > "$DEPLOYS_CONFIG/status-pages.txt"
o="$(PATH="$tmp/bin:$PATH" cli provider-status --json 2>&1)"
expect "the same page under your name: no second row" "$(jq -r '[.providers[].provider | select(. == "claude" or . == "anthropic")] | join(",")' <<<"$o")" "anthropic"

exit "$fails"
