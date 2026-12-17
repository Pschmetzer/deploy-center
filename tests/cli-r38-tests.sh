#!/bin/bash
# Round 38 (docs/IDEEN-38.md, cli): logs and history counts, the log temp file, retries, digest days, overrides, exit codes.
# A made-up provider; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC TMPDIR="$tmp/t"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/fz/providers" "$TMPDIR"
cp deploys "$tmp/fz/deploys"; cp -R lib "$tmp/fz/lib"
cat > "$tmp/fz/providers/fake.sh" <<'PROV'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":true,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":true,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { echo '[{"name":"shop","id":"p1","auto":false,"deployable":true,"paused":false,"repo":null,"ref":null,"lastAt":1700000000,"lastSha":"aaaa","lastState":"ready","fetchError":null,"phase":"ready"}]'; }
fake_has() { [ "$1" = shop ] && echo p1; }
# Arithmetic on the count, as Render does: "08" would be a bad octal number.
fake_logs() { echo "lines $(( $2 + 0 ))"; [ -z "${FAKE_SLOW:-}" ] || sleep 5; }
fake_history() { echo "rows $(( $2 + 0 ))"; }
PROV
echo '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
d() { DEPLOYS_DIR="$tmp/fz" env -u DEPLOYS_LIB bash "$tmp/fz/deploys" "$@"; }
rc_of() { d "$@" >/dev/null 2>&1; echo $?; }

expect "logs shop 08: eight lines, not an octal error" "$(d logs shop 08 2>&1)" "lines 8"
expect "logs --id without a value: exit 2" "$(rc_of logs shop --id)" 2
expect "logs --id --follow: --follow is not a deploy id" "$(rc_of logs shop --id --follow)" 2
expect "history --bogus: exit 2" "$(rc_of history shop --bogus)" 2

# The raw log never stays in the temp folder when the read is stopped.
( FAKE_SLOW=1 d logs shop >/dev/null 2>&1 ) & pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -n "$(ls -A "$TMPDIR")" ] && break; python3 -c 'import time; time.sleep(0.2)'; done
pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
python3 -c 'import time; time.sleep(0.5)'
expect "logs: a stopped read leaves no temp file" "$(find "$TMPDIR" -type f | wc -l | tr -d ' ')" 0

# Digest: the busiest day is the local day.
printf '%s\n' '{"at":"2026-12-10T10:00:00Z","platform":"Fake","name":"shop","result":"live"}' \
  '{"at":"2026-12-10T23:10:00Z","platform":"Fake","name":"shop","result":"live"}' \
  '{"at":"2026-12-10T23:20:00Z","platform":"Fake","name":"shop","result":"live"}' \
  '{"at":"2026-12-11T00:20:00Z","platform":"Fake","name":"shop","result":"live"}' > "$DEPLOYS_JOURNAL"
expect "digest: busiest day in local time" \
  "$(TZ=Pacific/Auckland DEPLOYS_NOW=1797300000 d digest --json --no-savings 2>/dev/null | jq -r '.busiestDay.day')" "2026-12-11"

# Test overrides only in tests; odd values of settings fall back.
echo 'echo SOURCED' > "$tmp/evil.sh"
expect "DEPLOYS_TEAM_LIB outside tests is not sourced" "$(DEPLOYS_TESTING="" DEPLOYS_TEAM_LIB="$tmp/evil.sh" d version 2>&1 | grep -c SOURCED)" 0
expect "DEPLOYS_TEAM_TTL=10m falls back to seconds" "$(DEPLOYS_TEAM_TTL=10m DEPLOYS_LIB=1 bash -c '. ./deploys; echo "$TEAM_TTL"')" 600

# on_many: --dry-run=… is a dry run, an unknown option is not a name.
om() { DEPLOYS_LIB=1 bash -c '. ./deploys; . lib/onmany.sh; one() { echo "ON $1"; }; on_many x X one "a
b" "$@"' _ "$@" 2>&1; }
expect "on_many --dry-run=1 --all: nothing turned on" "$(om --dry-run=1 --all | grep -c '^ON ')" 0
expect "on_many --all --dryrun: refused, not a site name" "$(om --all --dryrun >/dev/null 2>&1; echo $?):$(om --all --dryrun | grep -c '^ON ')" "2:0"

# Usage errors exit 2.
expect "completion ksh: exit 2" "$(rc_of completion ksh)" 2
expect "watch --interval 1: exit 2" "$(rc_of watch shop --interval 1)" 2
expect "watch --and without a name: exit 2" "$(rc_of watch shop --and)" 2

# schedule every without launchd: the printed cron line keeps the interval (*/45 would run at :00 and :45).
# (a folder that has one, on macOS /bin with bash in it, is replaced by links to everything else in it)
pathnolc="" i=0; IFS=: read -ra parts <<<"$PATH"
for dd in "${parts[@]}"; do
  if [ -x "$dd/launchctl" ]; then
    m="$tmp/nolc$((i += 1))"; mkdir -p "$m"
    for f in "$dd"/*; do [ "${f##*/}" = launchctl ] || ln -s "$f" "$m/"; done
    dd="$m"
  fi
  pathnolc="$pathnolc${pathnolc:+:}$dd"
done
out="$(PATH="$pathnolc" bash ./deploys schedule every 45m 2>&1)"
expect "schedule every 45m: an exact cron step" "$(sed -n 2p <<<"$out" | cut -d' ' -f1-5)" "*/30 * * * *"
expect "schedule every 45m: says it is the nearest" "$(grep -c 'the nearest cron can keep' <<<"$out")" 1
expect "schedule every 30m: as asked, no note" "$(PATH="$pathnolc" bash ./deploys schedule every 30m 2>&1 | grep -c 'nearest')" 0
expect "schedule every 20h: daily" "$(PATH="$pathnolc" bash ./deploys schedule every 20h 2>&1 | sed -n 2p | cut -d' ' -f1-5)" "0 0 * * *"
expect "schedule every 2h: every two hours" "$(PATH="$pathnolc" bash ./deploys schedule every 2h 2>&1 | sed -n 2p | cut -d' ' -f1-5)" "0 */2 * * *"
expect "deploy-changed --dry-run --yes: exit 2" "$(rc_of deploy-changed --dry-run --yes)" 2

# completion: a value flag offers its values, not project names; fish marks it -r
expect "completion bash: --platform offers the platforms" "$(bash ./deploys completion bash | grep -c 'COMP_CWORD-1\]}" = --platform .*vercel')" 1
expect "completion bash: --sort offers age commits name" "$(bash ./deploys completion bash | grep -c '= --sort .*age commits name')" 1
expect "completion zsh: --sort offers age commits name" "$(bash ./deploys completion zsh | grep -c 'CURRENT-1\] == --sort')" 1
expect "completion fish: --platform is -r with the platforms" "$(bash ./deploys completion fish | grep -- '-l platform' | grep -vc -- '-r -a .*vercel')" 0
expect "completion: no empty rollback:/cancel: entries left" "$(grep -c '^rollback:$\|^cancel:$' lib/completion.sh)" 0

echo
[ "$fails" = 0 ] && echo "All round 38 CLI tests passed." || { echo "$fails failed."; exit 1; }
