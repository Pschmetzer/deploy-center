#!/bin/bash
# deploys limits (lib/x-limits.sh): GitHub and the platforms in one table; made-up answers, no network.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
[ -z "${GH_DOWN:-}" ] || exit 1
echo '{"resources":{"core":{"remaining":4990,"limit":5000,"reset":1790000600},"search":{"remaining":30,"limit":30,"reset":1790000060},"other":{"remaining":1,"limit":2,"reset":0}}}'
G
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
out="$(cli limits)"; expect "exit 0" "$?" "0"
has "header" "$out" "SERVICE"
has "github core" "$out" "github core"
has "minutes to the reset" "$out" "in 10 min"
case "$out" in *"github other"*) fail "only core, search and graphql" "$out" ;; *) ok "only core, search and graphql" ;; esac
expect "json rows" "$(cli limits --json | jq -c 'map([.service, .remaining, .limit])')" '[["github core",4990,5000],["github search",30,30]]'
has "gh not logged in is a note" "$(GH_DOWN=1 cli limits)" "could not be asked"
cli limits --nonsuch >/dev/null 2>&1; expect "unknown option: exit 2" "$?" "2"

# A platform's row comes from the rateLimit of its doctor.
. ./lib/x-limits.sh
meta_str() { echo "Fake"; }
fake_doctor() { echo '{"rateLimit":{"remaining":7,"resetAt":1790000120}}'; }
none_doctor() { echo '{"rateLimit":null}'; }
bad_doctor() { echo '{"error":"key refused","rateLimit":null}'; }
expect "platform with headers" "$(limits_platform fake | jq -c '.[0] | [.remaining, .resetAt, .note]')" '[7,1790000120,null]'
expect "platform without headers" "$(limits_platform none | jq -r '.[0].note')" "not reported"
expect "platform with an error" "$(limits_platform bad | jq -r '.[0].note')" "key refused"

# Render's headers.
. ./providers/render.sh 2>/dev/null
printf 'Ratelimit-Limit: 400\r\nRatelimit-Remaining: 399\r\nRatelimit-Reset: 1790000060\r\n' > "$tmp/h"
expect "render headers" "$(render_ratelimit "$tmp/h")" '{"remaining":399,"limit":400,"resetAt":1790000060}'
: > "$tmp/h"; expect "render without headers" "$(render_ratelimit "$tmp/h")" "null"
[ "$fails" = 0 ] || exit 1
