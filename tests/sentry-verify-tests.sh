#!/bin/bash
# `deploys verify` says how many Sentry issues are new since the live deploy. No network: curl, vercel
# and gh are stand-ins. Run: tests/sentry-verify-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_JOURNAL="$tmp/j.jsonl" DEPLOYS_VERCEL_TEAM=tm1 NO_COLOR=1
export SENTRY_AUTH_TOKEN=fake-token CALLS="$tmp/calls"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG"; : > "$CALLS"
cat > "$tmp/bin/vercel" <<'VC'
#!/bin/bash
[ "${1:-}" = api ] || exit 0
case "$*" in
  *"/v10/projects"*) echo '{"projects":[{"name":"web","targets":{"production":{"id":"dpl_1","createdAt":1800000000000,"readyAt":1800000060000,"readyState":"READY","alias":["web.example.test"]}}}],"pagination":{}}' ;;
  *"/v9/projects/web"*) echo '{"name":"web","id":"p1"}' ;;
  *"/v13/deployments/dpl_1"*) echo '{"id":"dpl_1","name":"web","readyState":"READY","readySubstate":"PROMOTED","target":"production","alias":["web.example.test"],"url":"web-1.example.test"}' ;;
  *) echo '{"deployments":[{"uid":"dpl_1","id":"dpl_1","name":"web","state":"READY","readyState":"READY","readySubstate":"PROMOTED","target":"production","created":1800000000000,"createdAt":1800000000000,"url":"web-1.example.test","meta":{}}]}' ;;
esac
VC
# The site answers $SITE; Sentry answers $SENTRY_BODY with $SENTRY_CODE.
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
url=""; for a in "$@"; do case "$a" in http*) url="$a" ;; esac; done
cfg="$(cat 2>/dev/null)"
[ -n "$url" ] || url="$(printf '%s' "$cfg" | sed -n 's/^url *= *"\(.*\)"/\1/p')"
case "$url" in
  *sentry.io*) echo "$url" >> "$CALLS"; printf '%s\n%s' "$SENTRY_BODY" "${SENTRY_CODE:-200}" ;;
  *) printf '%s' "${SITE:-200}" ;;
esac
CURL
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/gh"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
v() { bash ./deploys verify web --url https://web.example.test --tries 1 --no-rollback "$@" 2>"$tmp/err"; }

export SENTRY_BODY='[{"id":"1"},{"id":"2"}]'
out="$(v)"; rc=$?
expect "not set up: nothing about Sentry, Sentry not asked" "$rc:$(grep -c Sentry <<<"$out"):$(grep -c . "$CALLS")" "0:0:0"
expect "not set up: no sentry key in --json" "$(v --json | jq -c 'has("sentry")')" "false"

echo '{"web":{"org":"acme","project":"web","environment":"production","url":"https://sentry.io"}}' > "$DEPLOYS_CONFIG/sentry.json"
out="$(v)"; rc=$?
expect "two new issues are counted" "$rc:$(grep -c 'Sentry: 2 new issues since the live deploy' <<<"$out")" "0:1"
expect "asked for issues first seen since the live deploy went live" "$(grep -c 'projects/acme/web/issues/?query=firstSeen%3A%3E2027-01-15T08:01:00&environment=production' "$CALLS")" "1"
expect "--json carries it" "$(v --json | jq -c '.sentry | [.newIssues, .atLeast, .since]')" '[2,false,"2027-01-15T08:01:00Z"]'
expect "none new is zero" "$(SENTRY_BODY='[]' v | grep -c 'Sentry: 0 new issues')" "1"
out="$(SENTRY_CODE=403 SENTRY_BODY='{"detail":"no"}' v)"; rc=$?
expect "unreadable is said, never zero, and the check stays ok" "$rc:$(grep -c 'could not be read' <<<"$out"):$(grep -c '0 new' <<<"$out")" "0:1:0"
expect "unreadable in --json is null" "$(SENTRY_CODE=403 SENTRY_BODY='{}' v --json | jq -c '.sentry.newIssues')" "null"
expect "an answer that is no list is unreadable" "$(SENTRY_BODY='{}' v | grep -c 'could not be read')" "1"
out="$(SITE=500 v)"; rc=$?
expect "a failing site keeps its exit code, the count is said too" "$rc:$(grep -c 'Sentry: 2 new issues' <<<"$out")" "2:1"

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
