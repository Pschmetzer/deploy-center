#!/bin/bash
# `deploys render workspaces`: services grouped by their owner, names from /owners, ids when those cannot be read.
# A fake curl and fake services; no network. Run: tests/render-workspaces-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" RENDER_API_KEY=rnd_test
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
printf '{"enabled":["render"]}' > "$DEPLOYS_CONFIG/providers.json"
cat > "$tmp/bin/curl" <<'STUB'
#!/bin/bash
cat >/dev/null
for a in "$@"; do url="$a"; done
case "$url" in
  */services\?*) printf '%s\n200' '[{"service":{"id":"srv-1","name":"web","type":"web_service","ownerId":"tea-b","autoDeploy":"yes"}},{"service":{"id":"srv-2","name":"api","type":"web_service","ownerId":"tea-a","autoDeploy":"no","suspended":"suspended"}}]' ;;
  */owners\?*) [ "${OWNERS:-ok}" = ok ] || { printf '{"message":"no"}\n403'; exit 0; }
    printf '%s\n200' '[{"owner":{"id":"tea-a","name":"Acme Labs","type":"team"},"cursor":"x"},{"owner":{"id":"tea-b","name":"Birch Co","type":"team"},"cursor":"y"}]' ;;
  *) printf '{}\n404' ;;
esac
STUB
chmod +x "$tmp/bin/curl"
run() { PATH="$tmp/bin:$PATH" /bin/bash ./deploys render workspaces "$@"; }

j="$(run --json 2>/dev/null)"
expect "workspaces: by name, sorted" "$(jq -c '[.[] | [.workspace, [.services[].name]]]' <<<"$j")" '[["Acme Labs",["api"]],["Birch Co",["web"]]]'
expect "workspaces: state and auto-deploy" "$(jq -c '.[0].services[0] | [.autoDeploy, .state]' <<<"$j")" '["off","suspended"]'
out="$(run 2>/dev/null)"
expect "workspaces: a table with the workspace" "$(grep -c '^Birch Co  *web ' <<<"$out")" 1
j="$(OWNERS=no run --json 2>"$tmp/err")"; rc=$?
expect "workspaces: names unreadable is no failure" "$rc" 0
expect "workspaces: ids stand in" "$(jq -c '[.[] | [.ownerId, .workspace]]' <<<"$j")" '[["tea-a",null],["tea-b",null]]'
expect "workspaces: and says so" "$(grep -c 'ids are shown instead' "$tmp/err")" 1
run extra >/dev/null 2>&1; expect "workspaces: an argument is refused" "$([ $? -ne 0 ] && echo refused)" refused

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
