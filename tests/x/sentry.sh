#!/bin/bash
# deploys sentry (lib/x-sentry.sh): set up per project, the report with a stand-in curl, and that a failed one stays 0.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
# The stand-in curl keeps its arguments and its stdin apart: the token may only be in the second.
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
echo "$*" >> "$CURL_ARGS"
cfg="$(cat)"; printf '%s\n' "$cfg" >> "$CURL_STDIN"
out=""; while [ $# -gt 0 ]; do [ "$1" != -o ] || out="$2"; [ "$1" != --data-binary ] || { cat "${2#@}"; echo; } >> "$CURL_BODY"; shift; done
[ -z "$out" ] || echo '{}' > "$out"
printf '%s' "${CURL_CODE:-201}"
C
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\necho '\''[{"name":"shop","lastSha":"0123456789abcdef0123456789abcdef01234567"}]'\''\n' > "$tmp/self"
chmod +x "$tmp/bin/curl" "$tmp/bin/security" "$tmp/self"
export PATH="$tmp/bin:$PATH" CURL_ARGS="$tmp/curl.args" CURL_STDIN="$tmp/curl.stdin" CURL_BODY="$tmp/curl.body"
unset SENTRY_AUTH_TOKEN
: > "$CURL_ARGS"; : > "$CURL_STDIN"

has "list: off by default" "$(cli sentry list)" "No project reports"
out="$(cli sentry set shop --org acme --project shop-web --url https://de.sentry.io/ 2>&1)"
has "set" "$out" "shop reports to Sentry acme/shop-web (production)."
has "set names the missing token" "$out" "No token yet"
expect "list --json" "$(cli sentry list --json | jq -r .shop.url)" "https://de.sentry.io"
cli sentry set shop --org 'a/b' --project x >/dev/null 2>&1; expect "a slug with a slash is refused" "$?" 2
cli sentry set shop --org a --project x --url http://sentry.example >/dev/null 2>&1; expect "http is refused" "$?" 2

# The functions themselves, with what deploys gives them.
run() { # run <function> [args]: in a fresh shell, the way watch and `deploys sentry report` call it
  CONFIG_DIR="$DEPLOYS_CONFIG" SELF="$tmp/self" bash -c '
    set -uo pipefail
    die() { echo "Error: $*" >&2; exit 1; }; die_usage() { echo "$*" >&2; exit 2; }
    readonly_from() { printf %s "${OBSERVER:-}"; }; require_write() { :; }; resolve() { PLAT=vercel; PNAME="$1"; }
    atomic_write() { cat > "$1"; }; dbg() { :; }
    . lib/cliout.sh; . lib/http.sh; . lib/x-sentry.sh; "$@"' _ "$@" 2>&1
}

out="$(run x_sentry_main report shop)"
has "report without --yes only says" "$out" "Would report release 0123456789ab and a deploy to acme/shop-web (production) at https://de.sentry.io."
expect "and sends nothing" "$(wc -l < "$CURL_ARGS" | tr -d ' ')" 0

run sentry_live vercel shop >/dev/null; expect "no token: still 0" "$?" 0
export SENTRY_AUTH_TOKEN=test-token-123
: > "$CURL_ARGS"; : > "$CURL_STDIN"
out="$(CURL_CODE=500 run sentry_live vercel shop)"; expect "a failed report is 0" "$?" 0
has "and says the deploy is fine" "$out" "the deploy itself is not affected"
expect "a failed report is not remembered" "$([ -e "$DEPLOYS_CONFIG/sentry-sent.json" ] && echo yes || echo no)" no

: > "$CURL_ARGS"; : > "$CURL_STDIN"
out="$(run sentry_live vercel shop)"
has "reported" "$out" "Sentry: reported 0123456 of shop."
has "release address" "$(cat "$CURL_ARGS")" 'https://de.sentry.io/api/0/organizations/acme/releases/'
has "deploy address" "$(cat "$CURL_ARGS")" '/releases/0123456789abcdef0123456789abcdef01234567/deploys/'
has "token on stdin" "$(cat "$CURL_STDIN")" "Bearer test-token-123"
case "$(cat "$CURL_ARGS")" in *test-token-123*) fail "token not on the command line" "it is" ;; *) ok "token not on the command line" ;; esac
case "$out" in *test-token-123*) fail "token not printed" "$out" ;; *) ok "token not printed" ;; esac
has "version and project in the body" "$(cat "$CURL_BODY")" '"projects":["shop-web"]'

: > "$CURL_ARGS"
run sentry_live vercel shop >/dev/null; expect "the same commit once" "$(wc -l < "$CURL_ARGS" | tr -d ' ')" 0
rm "$DEPLOYS_CONFIG/sentry-sent.json"
run sentry_live vercel shop 1 >/dev/null; expect "a preview is not reported" "$(wc -l < "$CURL_ARGS" | tr -d ' ')" 0
OBSERVER=env run sentry_live vercel shop >/dev/null; expect "an observer sends nothing" "$(wc -l < "$CURL_ARGS" | tr -d ' ')" 0
run sentry_live vercel other >/dev/null; expect "a project not set up sends nothing" "$(wc -l < "$CURL_ARGS" | tr -d ' ')" 0

grep -q 'sentry_live "$plat" "$PNAME"' lib/verify.sh && ok "watch calls it when ready" || fail "watch calls it when ready" "not in lib/verify.sh"
cli sentry off shop >/dev/null; expect "off" "$(cli sentry list --json)" "{}"
[ "$fails" = 0 ]
