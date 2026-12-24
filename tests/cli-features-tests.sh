#!/bin/bash
# `deploys cache`, `prompt --format`, and the stale lock files of `doctor --fix` (docs/IDEEN-72.md #430, #441, #436).
# Fakes only; nothing is started and no real account is asked.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] lacks [$3]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0 DEPLOYS_NO_GITHUB=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG/etag"

# cache: list, would-remove, remove, refuse what is no cache.
echo '{"a":1}' > "$DEPLOYS_CONFIG/etag/x.body"; echo '[]' > "$DEPLOYS_CONFIG/deps-cache.json"; echo '["alpha"]' > "$DEPLOYS_CONFIG/stars.json"
expect "cache --json: both caches, no star list" "$(bash deploys cache --json | jq -c 'map(.name) | sort')" '["deps","etag"]'
expect "cache --json: bytes and files" "$(bash deploys cache ls --json | jq -r '.[] | select(.name == "etag") | "\(.bytes):\(.files)"')" "8:1"
has "cache: the table names the cache" "$(bash deploys cache)" "etag"
has "cache clear: without --yes only says" "$(bash deploys cache clear deps)" "Would remove deps"
expect "cache clear: without --yes nothing is gone" "$(find "$DEPLOYS_CONFIG" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep -c deps-cache)" 1
bash deploys cache clear deps etag --yes >/dev/null
expect "cache clear --yes: the caches are gone" "$(find "$DEPLOYS_CONFIG" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep -c 'deps-cache\|^etag$')" 0
expect "cache clear: the settings stay" "$(cat "$DEPLOYS_CONFIG/stars.json")" '["alpha"]'
bash deploys cache clear stars >/dev/null 2>&1; expect "cache clear: a name that is no cache is exit 2" "$?" 2
bash deploys cache clear >/dev/null 2>&1; expect "cache clear: no name is exit 2" "$?" 2
expect "cache clear: ../ is no name" "$(bash deploys cache clear ../x --yes >/dev/null 2>&1; echo $?)" 2
mkdir -p "$DEPLOYS_CONFIG/team-cache"; echo x > "$DEPLOYS_CONFIG/team-cache/a"; echo '{"kind":"vercel"}' > "$DEPLOYS_CONFIG/build-cache.json"; bash deploys cache clear --all --yes >/dev/null
expect "cache clear --all: the build-cache setup is no cache" "$(cat "$DEPLOYS_CONFIG/build-cache.json")" '{"kind":"vercel"}'
expect "cache clear --all --yes: team cache gone, stars stay" "$([ -e "$DEPLOYS_CONFIG/team-cache" ] && echo there || echo gone):$(cat "$DEPLOYS_CONFIG/stars.json")" 'gone:["alpha"]'

# prompt --format
printf '{"at":"%s","platform":"Render","name":"web#1","result":"failed","detail":"x"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$DEPLOYS_JOURNAL"
expect "prompt: plain" "$(bash deploys prompt)" "1 failed (web#1)"
expect "prompt --format tmux: coloured, # escaped" "$(bash deploys prompt --format tmux)" '#[fg=red]1 failed (web##1)#[default]'
expect "prompt --format zsh: coloured" "$(bash deploys prompt --format zsh)" '%F{red}1 failed (web#1)%f'
has "prompt --format starship: the snippet" "$(bash deploys prompt --format starship)" "[custom.deploys]"
bash deploys prompt --format bogus >/dev/null 2>&1; expect "prompt --format bogus is exit 2" "$?" 2

# doctor --fix: lock files left behind, named, nothing removed
# (perl, not `touch -d '3 hours ago'`: BSD touch on macOS has no relative dates)
touch "$DEPLOYS_CONFIG/stars.json.lock" "$DEPLOYS_CONFIG/it's.json.lock" "$DEPLOYS_CONFIG/new.json.lock"
perl -e '$t = time - 10800; utime $t, $t, @ARGV' "$DEPLOYS_CONFIG/stars.json.lock" "$DEPLOYS_CONFIG/it's.json.lock"
out="$(bash deploys doctor --fix 2>&1)"
has "doctor --fix: names an old lock file" "$out" "stars.json.lock"
case "$out" in *new.json.lock*) fail "doctor --fix: a young lock is not named" "named" ;; *) ok "doctor --fix: a young lock is not named" ;; esac
has "doctor --fix: the command is quoted" "$out" "rm -rf '"
expect "doctor --fix: nothing was removed" "$(find "$DEPLOYS_CONFIG" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep -c 'lock')" 3
expect "doctor --fix --json: changed false, lock fixes in the list" "$(bash deploys doctor --fix --json | jq -r '[.changed, ([.fixes[] | select(.problem | test("lock file"))] | length)] | @csv')" "false,2"
# doctor --fix: the lock folder of a running job is not "left over", the one of a dead process is
mkdir "$DEPLOYS_CONFIG/live-job.lock" "$DEPLOYS_CONFIG/dead-job.lock"
sleep 120 & livepid=$!
echo "$livepid" > "$DEPLOYS_CONFIG/live-job.lock/pid"; echo 999999 > "$DEPLOYS_CONFIG/dead-job.lock/pid"
perl -e '$t = time - 10800; utime $t, $t, @ARGV' "$DEPLOYS_CONFIG/live-job.lock" "$DEPLOYS_CONFIG/dead-job.lock"
out="$(bash deploys doctor --fix 2>&1)"
kill "$livepid" 2>/dev/null; wait "$livepid" 2>/dev/null
expect "doctor --fix: a lock held by a running process is not named" "$(echo "$out" | grep -c 'live-job.lock')" 0
has "doctor --fix: a lock of a dead process is named" "$out" "dead-job.lock"
rm -rf "$DEPLOYS_CONFIG/live-job.lock" "$DEPLOYS_CONFIG/dead-job.lock"
expect "doctor: says whether npm is there (the app's Vercel setup)" "$(bash deploys doctor </dev/null | jq -r '.npm | type')" "boolean"

# deploy-at cancel is refused to an observer too: the planned deploy stays
echo '[{"platform":"vercel","name":"some-app","at":4102444800,"sha":null,"grace":1800,"agreedAt":1}]' > "$DEPLOYS_CONFIG/deploy-at.json"
out="$(DEPLOYS_READONLY=1 bash deploys deploy-at cancel some-app 2>&1)"; rc=$?
expect "deploy-at cancel as an observer: exit 1" "$rc" 1
has "deploy-at cancel as an observer: refused" "$out" "Observer mode"
expect "deploy-at cancel as an observer: the plan stays" "$(jq length "$DEPLOYS_CONFIG/deploy-at.json")" 1

echo; [ "$fails" = 0 ] && echo "cli feature tests: all ok" || { echo "cli feature tests: $fails failed"; exit 1; }
