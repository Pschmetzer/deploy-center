#!/bin/bash
# docs/IDEEN-4.md 147: with DEPLOYS_VERCEL_REST=1 and a token, Vercel calls go straight to api.vercel.com
# through curl instead of `vercel api`. Fakes only: no network, no real token.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"

# A fake curl: records its arguments and stdin, answers with FAKE_CODE and FAKE_BODY.
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
printf '%s\n' "$@" > "$CURL_ARGS"; cat > "$CURL_STDIN"
out=""; while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
printf '%s' "${FAKE_BODY:-{\}}" > "$out"; printf '%s' "${FAKE_CODE:-200}"
SH
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" CURL_ARGS="$tmp/args" CURL_STDIN="$tmp/stdin" VERCEL_TOKEN="tok_fake_123"

run() { ( DEPLOYS_LIB=1 . ./deploys; . providers/vercel.sh; vercel_rest "$@" ); }

out="$(FAKE_BODY='{"ok":1}' run /v2/user 2>/dev/null)"
expect "vercel_rest: prints the body" "$out" '{"ok":1}'
expect "vercel_rest: the token is on stdin" "$(grep -c 'Bearer tok_fake_123' "$tmp/stdin")" 1
expect "vercel_rest: the token is not an argument" "$(grep -c tok_fake_123 "$tmp/args")" 0
expect "vercel_rest: GET by default" "$(grep -A1 -x -e '-X' "$tmp/args" | tail -n 1)" GET
expect "vercel_rest: the address" "$(tail -n 1 "$tmp/args")" "https://api.vercel.com/v2/user"

echo '{"a":1}' > "$tmp/in.json"
run /v1/x --method post --input "$tmp/in.json" --dangerously-skip-permissions >/dev/null 2>&1
expect "vercel_rest: method is upper-cased" "$(grep -A1 -x -e '-X' "$tmp/args" | tail -n 1)" POST
expect "vercel_rest: the input file is sent" "$(grep -c "^@$tmp/in.json\$" "$tmp/args")" 1

err="$(FAKE_CODE=403 FAKE_BODY='{"error":{"message":"Not authorized"}}' run /v2/user 2>&1 >/dev/null)"; rc=$?
expect "vercel_rest: a 403 fails with the API's words" "$rc:$err" "1:vercel: Not authorized (HTTP 403)"
FAKE_CODE=403 FAKE_BODY='{}' run /v2/user >/dev/null 2>&1; expect "vercel_rest: a 403 exits non-zero" "$?" 1

# vercel_api_raw takes the REST path when asked for, or when there is no CLI; else the CLI.
printf '#!/bin/bash\necho cli\n' > "$tmp/bin/vercel"; chmod +x "$tmp/bin/vercel"
vercel() { echo cli; }
api() { ( DEPLOYS_LIB=1 . ./deploys; . providers/vercel.sh; vercel() { echo cli; }; "$@" ) 2>/dev/null; }
expect "api_raw: the CLI by default" "$(api vercel_api_raw /v2/user)" cli
expect "api_raw: REST when asked" "$(DEPLOYS_VERCEL_REST=1 FAKE_BODY='{"r":1}' api vercel_api_raw /v2/user)" '{"r":1}'

# `deploys where`: no answer is not "not logged in".
where_with() { ( DEPLOYS_LIB=1 . ./deploys; . providers/vercel.sh; msg="$1"; vercel_run() { echo "$msg" >&2; return 1; }; vercel_where | tail -n 1 ) 2>/dev/null; }
expect "where: offline is said as such" "$(where_with 'Error: fetch failed')" "vercel user  unknown, Vercel could not be asked (Error: fetch failed)"
expect "where: a login problem stays one" "$(where_with 'Error: not logged in')" "vercel user  not logged in"

# Without the CLI (no Node): a token is enough. A PATH with no vercel on it.
rm "$tmp/bin/vercel"
nocli() { ( PATH="$tmp/bin:/usr/bin:/bin"; DEPLOYS_LIB=1 . ./deploys; . providers/vercel.sh; "$@" ) 2>/dev/null; }
expect "no CLI: REST by itself" "$(FAKE_BODY='{"r":2}' nocli vercel_api_raw /v2/user)" '{"r":2}'
expect "no CLI: ready with a token" "$(nocli vercel_ready && echo yes)" yes
expect "no CLI: the costs request goes over REST too" "$(FAKE_BODY='{"BilledCost":1}' nocli cost_charges 2026-01-01 2026-01-02 '')" '{"BilledCost":1}'
expect "no CLI: doctor asks the API" "$(FAKE_BODY='{}' nocli vercel_doctor)" '{"vercelCli":false,"vercelApi":true,"vercelLoggedIn":true}'
expect "no CLI: where names the user" "$(FAKE_BODY='{"user":{"username":"ada"}}' nocli vercel_where | tail -n 1)" "vercel user  ada"
expect "DEPLOYS_VERCEL_REST=0 keeps the CLI" "$(DEPLOYS_VERCEL_REST=0 nocli vercel_use_rest || echo cli)" cli

[ "$fails" = 0 ] && echo "all ok" || { echo "$fails failed"; exit 1; }
