#!/bin/bash
# Round 43 (docs/IDEEN-43.md): what the docs show runs. `--yes` on a start or rollback is the go-ahead and reaches no
# provider; GitHub Pages takes owner/repo; a rollback id never starts with "-". A made-up provider; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/fz/providers"
cp deploys "$tmp/fz/deploys"; cp -R lib "$tmp/fz/lib"
cat > "$tmp/fz/providers/fake.sh" <<'PROV'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":true,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":true,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { echo '[{"name":"shop","id":"p1","auto":false,"deployable":true,"paused":false,"repo":null,"ref":null,"lastAt":1700000000,"lastSha":"aaaa","lastState":"ready","fetchError":null,"phase":"ready"}]'; }
fake_has() { [ "$1" = shop ] && echo p1; }
# Every option a provider gets is an error here, as in the real ones: --yes must not reach it.
fake_deploy_json() { shift; [ $# = 0 ] || { echo "Unknown option $1" >&2; exit 2; }; echo '{"started":true}'; }
fake_rollback() { echo "to [${2:-}]"; }
PROV
echo '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
d() { DEPLOYS_DIR="$tmp/fz" env -u DEPLOYS_LIB bash "$tmp/fz/deploys" "$@"; }

expect "status --json: a read project has no fetchError" "$(d status --json --no-github 2>/dev/null | jq -c '.[0] | has("fetchError")')" false
sed 's/"fetchError":null/"fetchError":"the deploys could not be read"/' "$tmp/fz/providers/fake.sh" > "$tmp/unread.sh"; cp "$tmp/fz/providers/fake.sh" "$tmp/read.sh"; cp "$tmp/unread.sh" "$tmp/fz/providers/fake.sh"
expect "status --json: an unread project says so" "$(d status --json --no-github 2>/dev/null | jq -r '.[0].fetchError')" "the deploys could not be read"
cp "$tmp/read.sh" "$tmp/fz/providers/fake.sh"
expect "doctor: a provider whose own check fails does not end it" "$(d doctor --json 2>/dev/null | jq -r 'type' 2>/dev/null)" "object"
expect "fake deploy shop --yes: started, --yes not passed on" "$(d fake deploy shop --yes 2>&1)" "Fake: deploy started"
expect "fake rollback shop --yes: --yes is no target id" "$(d fake rollback shop --yes 2>&1)" "to []"
expect "fake rollback shop abc123 --yes: the id stays" "$(d fake rollback shop abc123 --yes 2>&1)" "to [abc123]"
# Every start writes one journal line, also `<p> deploy` without --force, in the provider's own wording too.
lines() { grep -c "$1" "$DEPLOYS_JOURNAL" 2>/dev/null; rm -f "$DEPLOYS_JOURNAL"; }
rm -f "$DEPLOYS_JOURNAL"
d fake deploy shop >/dev/null 2>&1; expect "fake deploy shop: one journal line" "$(lines 'Started from the terminal')" 1
d fake deploy-json shop >/dev/null 2>&1; expect "fake deploy-json shop: still one" "$(lines 'Started from the terminal')" 1
echo 'fake_cli_deploy() { echo "own words"; [ "${2:-}" = "" ] || exit 3; }' >> "$tmp/fz/providers/fake.sh"
expect "fake deploy in its own wording: printed as before" "$(d fake deploy shop 2>&1)" "own words"
expect "… and one journal line" "$(lines 'Started from the terminal')" 1
expect "… a failed start keeps its exit code" "$(d fake deploy shop --boom >/dev/null 2>&1; echo $?)" 3
expect "… and is journaled as failed" "$(lines '"result":"failed"')" 1

out="$(d deploy shop --yes --dry-run 2>&1)"; rc=$?
expect "deploy shop --yes --dry-run: --yes is known" "$rc:$(printf '%s' "$out" | grep -c 'Unknown option')" "0:0"

( DEPLOYS_LIB=1 . ./deploys
  safe_name "example/docs" ghpages 2>/dev/null && echo ok-slash
  ( safe_name "example/docs/x" ghpages ) 2>/dev/null || echo refused-two
  ( safe_name "example/docs" fly ) 2>/dev/null || echo refused-fly ) > "$tmp/sn"
expect "ghpages takes owner/repo, one slash only; other hosts none" "$(tr '\n' ' ' < "$tmp/sn")" "ok-slash refused-two refused-fly "

refused() { case "$2" in *"Not a "*"rc=1"*) ok "$1 rollback: an id starting with - is refused" ;; *) fail "$1 rollback: an id starting with - is refused" "$2" ;; esac; }
refused firebase "$( ( DEPLOYS_LIB=1 . ./deploys; . providers/firebase.sh; firebase_rollback demo-app -x ) 2>&1; echo "rc=$?")"
refused heroku "$( ( DEPLOYS_LIB=1 . ./deploys; . providers/heroku.sh; heroku_rollback demo-app -x ) 2>&1; echo "rc=$?")"
refused railway "$( ( DEPLOYS_LIB=1 . ./deploys; . providers/railway.sh; railway_rollback demo-app -x ) 2>&1; echo "rc=$?")"

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
