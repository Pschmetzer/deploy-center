#!/bin/bash
# deploys team-chat (lib/x-team-chat.sh), with a stand-in launchctl and curl; nothing leaves this Mac.
. "$(dirname "$0")/lib.sh"
fake_launchctl
mkdir -p "$tmp/bin"
# curl: keeps what it got on standard input (the address) and its arguments, answers 200.
printf '%s\n' '#!/bin/bash' 'cat >> "'"$tmp"'/curl.stdin"; echo "$*" >> "'"$tmp"'/curl.args"; printf 200' > "$tmp/bin/curl"
chmod +x "$tmp/bin/curl"; export PATH="$tmp/bin:$PATH"
secret="https://hooks.slack.com/services/T000/B000/madeupsecret"

expect "off and empty at first" "$(cli team-chat status --json)" '{"set":false,"kind":null,"on":false}'
cli team-chat on >/dev/null 2>&1; expect "no switch without an address" "$?" "1"
out="$(echo "not an address" | cli team-chat url 2>&1)"; expect "plain text is refused" "$?" "1"
out="$(cli team-chat url "$secret" 2>&1)"; expect "an address as a word is refused" "$?" "2"
case "$out" in *madeupsecret*) fail "the refused word is not repeated" "$out" ;; *) ok "the refused word is not repeated" ;; esac
out="$(echo "$secret" | cli team-chat url)"; expect "saved from standard input" "$out" "Saved (slack)."
expect "only the owner may read it" "$(ls -l "$DEPLOYS_CONFIG/team-chat-url" | cut -c1-10)" "-rw-------"
expect "status never shows it" "$(cli team-chat status --json)" '{"set":true,"kind":"slack","on":false}'
out="$(cli team-chat test 2>&1)"; expect "test message" "$?" "0"
has "the address goes to curl on stdin" "$(cat "$tmp/curl.stdin")" "madeupsecret"
case "$out$(cat "$tmp/curl.args")" in *madeupsecret*) fail "the address stays out of output and arguments" "$out" ;; *) ok "the address stays out of output and arguments" ;; esac

printf '{"at":"2026-01-01T00:00:00Z","name":"old","platform":"Vercel","result":"live"}\n' > "$DEPLOYS_JOURNAL"
cli team-chat on --lang de >/dev/null; expect "switched on" "$(cli team-chat status --json | jq .on)" "true"
has "the job runs team-chat run" "$(cat "$tmp/agents/app.deploycenter.teamchat.plist")" "<string>team-chat</string><string>run</string><string>--lang</string><string>de</string>"
case "$(cat "$tmp/agents/app.deploycenter.teamchat.plist")" in *madeupsecret*) fail "no address in the job file" x ;; *) ok "no address in the job file" ;; esac
expect "in the list of jobs" "$(cli jobs --json | jq -r '.[] | select(.name == "team-chat") | .enabled')" "true"
: > "$tmp/curl.stdin"
printf '{"at":"%s","name":"shop","platform":"Vercel","result":"failed"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$DEPLOYS_JOURNAL"
out="$(cli team-chat run 2>&1)"; expect "a new failed deploy is posted" "$?" "0"
has "posted to the saved address" "$(cat "$tmp/curl.stdin")" "madeupsecret"
cli team-chat url --clear >/dev/null
expect "removing the address switches off" "$(cli team-chat status --json)" '{"set":false,"kind":null,"on":false}'
exit "$fails"
