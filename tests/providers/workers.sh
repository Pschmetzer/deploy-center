#!/bin/bash
# Tests for providers/workers.sh (Cloudflare Workers Builds). No network: tests/lib/fake-curl.sh
# answers from tests/fixtures/workers. Run: bash tests/providers/workers.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
root="$PWD"
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config"
cp tests/lib/fake-curl.sh "$tmp/bin/curl"
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export FIXTURES="$root/tests/fixtures" CALLS="$tmp/calls.log" DEPLOYS_NO_GITHUB=1
printf '{"enabled":["workers"]}\n' > "$tmp/config/providers.json"
# shellcheck source=/dev/null
. tests/fixtures/workers/env
run() {  # run <shell code>: with deploys sourced
  : > "$CALLS"
  PATH="$tmp/bin:/usr/bin:/bin" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 DEPLOYS_LIB=1 \
    /bin/bash -c '. ./deploys; set +e; '"$1" 2>"$tmp/err" </dev/null
}
writes() { grep -cE '^curl (POST|PUT|PATCH|DELETE) ' "$CALLS"; }

l="$(run workers_json)"
expect "list: repo, branch, address and what is live (not the running build)" \
  "$(jq -c '.[0] | [.name, .repo, .ref, .domain, .phase, .latestId, .lastSha[0:4], .lastMsg, .auto, .deployable]' <<<"$l")" \
  '["api","example/api","main","api.example.com","building","b-2","aaaa","fix: MSG",true,true]'
expect "list: a worker without Git builds is shown, not deployable" "$(jq -c '.[1] | [.name, .auto, .deployable, .domain]' <<<"$l")" '["docs",false,false,"docs.example.workers.dev"]'

out="$(run 'workers_deploy_json api --sha abc1234')"
expect "deploy: starts on the production trigger" "$(jq -c '[.id, .phase]' <<<"$out"):$(grep -c '^curl POST .*/builds/triggers/tr-api/builds$' "$CALLS")" '["b-3","queued"]:1'
rm -rf "$tmp/config/locks"
run 'workers_deploy_json docs' >/dev/null; rc=$?
expect "deploy: a worker without a trigger is refused, nothing sent" "$rc:$(writes):$(grep -c 'no build trigger' "$tmp/err")" "1:0:1"
run 'workers_deploy_json nope' >/dev/null; rc=$?
expect "deploy: an unknown worker is refused" "$rc:$(writes):$(grep -c 'No Cloudflare Worker named' "$tmp/err")" "1:0:1"

expect "off: both triggers are patched" "$(run 'workers_off api'; grep -c '^curl PATCH ' "$CALLS")" "$(printf 'Cloudflare Workers: api no longer builds on push\n2')"
expect "off: what was excluded before is remembered" "$(jq -cS . "$tmp/config/workers-off.json")" '{"tr-api":[],"tr-pre":["main"]}'
expect "on --dry-run: says so, changes nothing" "$(run 'workers_on api --dry-run --json' | jq -c '[.on, .skipped]'):$(writes)" '[1,0]:0'
expect "on: put back, and forgotten" "$(run 'workers_on api' >/dev/null; writes):$(jq -c . "$tmp/config/workers-off.json")" '2:{}'
expect "on: a worker this tool did not turn off stays" "$(run 'workers_on api' | grep -c 'stays as it is'):$(writes)" "1:0"

expect "cancel: a running build" "$(run 'workers_cancel api b-2' | jq -r .phase):$(grep -c '^curl PUT ' "$CALLS")" "canceled:1"
run 'workers_cancel api ../x' >/dev/null; rc=$?
expect "cancel: an id that climbs out of the path is refused without a call" "$rc:$(grep -c . "$CALLS")" "1:0"
expect "logs: the lines of the newest build" "$(run 'workers_logs api 1')" "Installing dependencies"
expect "history: a table" "$(run 'workers_history api 25' | grep -c 'success')" "1"

echo
if [ "$fails" = 0 ]; then echo "All Workers provider tests passed."; else echo "$fails failed."; exit 1; fi
