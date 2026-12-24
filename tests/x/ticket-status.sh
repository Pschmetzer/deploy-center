#!/bin/bash
# deploys ticket-status (lib/x-ticket-status.sh): the dry run, the change and its failures, with stand-in curl and gh.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
args="$*"; cat >> "$CURL_STDIN"
echo "$args" >> "$CURL_ARGS"
body=""; method=GET; url="${args##* }"
while [ $# -gt 0 ]; do case "$1" in -X) method="$2" ;; --data-binary) body="$(cat "${2#@}")"; echo "$body" >> "$CURL_BODY" ;; esac; shift; done
code=200
case "$method $url $body" in
  "GET "*/issue/ABC-1\?*) r='{"fields":{"status":{"name":"In Review"}}}' ;;
  "GET "*/issue/ABC-2\?*) r='{"fields":{"status":{"name":"done"}}}' ;;
  "GET "*/issue/ABC-1/transitions*) r='{"transitions":[{"id":"31","name":"Ship","to":{"name":"Done"}}]}' ;;
  "POST "*/issue/ABC-1/transitions*) r=''; code=204 ;;
  *linear.app*issueUpdate*) r='{"data":{"issueUpdate":{"success":true}}}' ;;
  *linear.app*ABC-1*) r='{"data":{"issue":{"state":{"name":"In Review"},"team":{"states":{"nodes":[{"id":"s9","name":"Done"}]}}}}}' ;;
  *linear.app*) r='{"errors":[{"message":"Entity not found"}]}' ;;
  *) r='{"errorMessages":["no issue"]}'; code=404 ;;
esac
printf '%s\n%s' "$r" "$code"
C
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case "$*" in
  *pulls/7/commits*) echo 'ABC-2: tidy up, UTF-8 and SHA-256' ;;
  *pulls/7*) echo 'ABC-1 new cart' ;;
esac
G
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" CURL_ARGS="$tmp/curl.args" CURL_STDIN="$tmp/curl.stdin" CURL_BODY="$tmp/curl.body"
export LIVE='{"repo":"acme/shop","sha":"0123456789abcdef","prs":[{"n":7,"title":"ABC-1 new cart"}]}'
unset JIRA_API_TOKEN LINEAR_API_KEY
: > "$CURL_ARGS"; : > "$CURL_STDIN"; : > "$CURL_BODY"
posts() { grep -c -- '-X POST' "$CURL_ARGS" | tr -d ' '; }

has "list: off by default" "$(cli ticket-status list)" "No project sets"
has "set" "$(cli ticket-status set shop --jira https://acme.atlassian.net/ --email dev@acme.example --status Done 2>&1)" "when you run: deploys ticket-status shop --yes"
cli ticket-status set shop --jira http://jira.example --status Done >/dev/null 2>&1; expect "http is refused" "$?" 2

run() { # run <function> [args]: with what deploys gives the functions
  CONFIG_DIR="$DEPLOYS_CONFIG" bash -c '
    set -uo pipefail
    die() { echo "Error: $*" >&2; exit 1; }; die_usage() { echo "$*" >&2; exit 2; }
    readonly_from() { printf %s "${OBSERVER:-}"; }; require_write() { :; }; atomic_write() { cat > "$1"; }; dbg() { :; }
    live_last_or_die() { echo "$LIVE"; }
    . lib/cliout.sh; . lib/http.sh; . lib/x-change.sh; . lib/x-ticket-status.sh; "$@"' _ "$@" 2>&1
}

out="$(run x_ticket_status_main shop)"; expect "no token: exit 1" "$?" 1
has "no token is said" "$out" "No jira token"
export JIRA_API_TOKEN=jira-secret-1
out="$(run x_ticket_status_main shop)"; expect "dry run" "$?" 0
has "would change" "$out" "ABC-1: In Review -> Done (would change)"
has "already there" "$out" "ABC-2: already Done"
case "$out" in *UTF-8*|*SHA-256*) fail "no false keys" "$out" ;; *) ok "no false keys" ;; esac
expect "a dry run posts nothing" "$(posts)" 0
out="$(run ticket_status_live vercel shop)"; expect "without --auto watch does nothing" "$out" ""

out="$(run x_ticket_status_main shop --yes)"; expect "apply" "$?" 0
has "changed" "$out" "ABC-1: In Review -> Done"
expect "one transition posted" "$(posts)" 1
has "its id" "$(cat "$CURL_BODY")" '{"transition":{"id":"31"}}'
case "$out$(cat "$CURL_ARGS")" in *jira-secret-1*|*"$(printf 'dev@acme.example:jira-secret-1' | base64)"*) fail "token not on the command line or screen" "it is" ;; *) ok "token not on the command line or screen" ;; esac
has "basic auth on stdin" "$(cat "$CURL_STDIN")" "Authorization: Basic "
: > "$CURL_ARGS"
has "once per deploy" "$(run x_ticket_status_main shop --yes)" "ABC-1: set for this deploy before"
expect "and no second post" "$(posts)" 0

rm "$DEPLOYS_CONFIG/ticket-status-done.json"
cli ticket-status set shop --linear --status done --auto >/dev/null 2>&1
export LINEAR_API_KEY=lin-secret-1
: > "$CURL_ARGS"
out="$(run ticket_status_live vercel shop)"; expect "watch: always 0" "$?" 0
has "linear changed" "$out" "ABC-1: In Review -> done"
has "a missing ticket is named" "$out" "ABC-2: not changed: Entity not found"
has "the status id" "$(cat "$CURL_BODY")" '"state":"s9"'
rm "$DEPLOYS_CONFIG/ticket-status-done.json"; : > "$CURL_ARGS"
run ticket_status_live vercel shop 1 >/dev/null; OBSERVER=env run ticket_status_live vercel shop >/dev/null
expect "preview and observer send nothing" "$(wc -l < "$CURL_ARGS" | tr -d ' ')" 0

grep -q 'ticket_status_live "$plat" "$PNAME"' lib/verify.sh && ok "watch calls it when ready" || fail "watch calls it when ready" "not in lib/verify.sh"
cli ticket-status off shop >/dev/null; expect "off" "$(cli ticket-status list --json)" "{}"
[ "$fails" = 0 ]
