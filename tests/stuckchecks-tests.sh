#!/bin/bash
# tests/stuckchecks-tests.sh — `deploys stuck-checks`: only long runs under a Claude session of this user; --yes ends them.
set -u
. "$(dirname "$0")/isolate.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T" "$HOME"' EXIT
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }
export DEPLOYS_CONFIG="$T/config" DEPLOYS_STUCK_FIXTURE="$T/fx"; mkdir -p "$DEPLOYS_CONFIG" "$T/fx"
cat > "$T/fx/ps" <<'P'
 100     1 501    05:00:00     0:10.00  50000 /h/.local/share/claude/versions/2.1.5 --resume
 200   100 501    02:10:00     0:01.50  20000 /bin/zsh -c npm exec vitest run
 201   200 501    02:10:00     3:00.00 400000 node /p/node_modules/vitest/vitest.mjs run --token=SECRET
 202   201 501    02:09:59     1:00.00 300000 node /p/node_modules/vitest/dist/worker.js
 210   100 501       10:00     0:01.00  20000 node /p/node_modules/typescript/lib/tsc.js --noEmit
 300     1 501  1-02:00:00    90:00.00 900000 node /p/node_modules/.bin/playwright test
 310   400 501       50:00     0:01.00  10000 tsc -p .
 400     1 502    09:00:00     0:10.00  50000 /h2/.local/share/claude/versions/2.1.5
 410   400 502    09:00:00     0:10.00  50000 vitest run
 420   100 501    40:00     0:10.00  50000 grep vitest /x
P
printf 501 > "$T/fx/uid"
S="bash $ROOT/deploys stuck-checks"
j="$($S --json)"
[ "$(jq -c '[.stuck[].pid]' <<<"$j")" = '[201]' ] && ok "only the long run under a Claude session; its child is part of it" || bad "list: $j"
[ "$(jq -c '.stuck[0].pids' <<<"$j")" = '[201,202]' ] && ok "the tree is 201 and 202" || bad "tree: $j"
case "$j" in *SECRET*) bad "a command line leaked" ;; *) ok "no command line in the output" ;; esac
[ "$($S --json --min 5 | jq -c '[.stuck[].pid]')" = '[201,210]' ] && ok "--min 5 adds the 10 minute tsc" || bad "--min"
echo '{"limitMin":300}' > "$DEPLOYS_CONFIG/stuck-checks.json"
[ "$($S --json | jq -c '.stuck')" = '[]' ] && ok "limit from the config file" || bad "config limit"
echo '{"limitMin":300,"perName":{"vitest":60}}' > "$DEPLOYS_CONFIG/stuck-checks.json"
[ "$($S --json | jq -c '[.stuck[].pid]')" = '[201]' ] && ok "per-tool limit" || bad "perName"
rm -f "$DEPLOYS_CONFIG/stuck-checks.json"
$S >/dev/null; [ ! -e "$T/fx/calls" ] && ok "without --yes nothing is signalled" || bad "signalled without --yes"
$S --yes --pid 999 >/dev/null 2>&1; [ $? = 1 ] && [ ! -e "$T/fx/calls" ] && ok "--pid of an unlisted process: refused" || bad "--pid 999"
$S --yes >/dev/null
grep -q '^TERM 202$' "$T/fx/calls" && grep -q '^TERM 201$' "$T/fx/calls" && ok "--yes: TERM to the run and its child" || bad "calls: $(cat "$T/fx/calls" 2>/dev/null)"
! grep -qE ' (100|300|400|410|310|420)$' "$T/fx/calls" && ok "no other process was touched" || bad "touched: $(cat "$T/fx/calls")"
# runs that are meant to stay: listed as watch, left alone by --yes
cp "$T/fx/ps" "$T/ps.saved"
cat > "$T/fx/ps" <<'P'
 100     1 501    05:00:00     0:10.00  50000 /h/.local/share/claude/versions/2.1.5 --resume
 500   100 501    02:00:00     0:10.00  50000 node /p/node_modules/typescript/lib/tsc.js --watch
 501   100 501    02:00:00     0:10.00  50000 vitest -w
 502   100 501    02:00:00     0:10.00  50000 npx playwright show-report
 503   100 501    02:00:00     0:10.00  50000 node /p/node_modules/.bin/playwright test --ui
 504   100 501    02:00:00     0:10.00  50000 playwright test-server
 505   100 501    02:00:00     0:10.00  50000 npm exec -w web vitest run
 506   100 501    02:00:00     0:10.00  50000 jest -w 4
 507   100 501    02:00:00     0:10.00  50000 tsc --watch=false
 508   100 501    02:00:00     0:10.00  50000 npm exec vitest
 509   508 501    02:00:00     0:10.00  50000 node /p/node_modules/vitest/vitest.mjs --watch
P
rm -f "$T/fx/calls"
j="$($S --json)"
[ "$(jq -c '[.stuck[] | select(.watch) | .pid]' <<<"$j")" = '[500,501,502,503,504,508]' ] && ok "watch, ui, show-report and test-server are marked, also from a child" || bad "watch: $j"
[ "$(jq -c '[.stuck[] | select(.watch | not) | .pid]' <<<"$j")" = '[505,506,507]' ] && ok "npm -w, jest -w and --watch=false are no watch" || bad "no watch: $j"
$S | grep -q '500  tsc (watch)' && ok "the text says watch" || bad "text"
o="$($S --yes)"
[ "$(awk '$1 == "TERM" {print $2}' "$T/fx/calls" | sort | tr '\n' ' ')" = '505 506 507 ' ] && ok "--yes leaves the watch runs" || bad "watch calls: $(cat "$T/fx/calls")"
case "$o" in *"Ended: 3 run(s)"*) ok "and counts only what it ended" ;; *) bad "count: $o" ;; esac
rm -f "$T/fx/calls"; $S --yes --pid 500 >/dev/null
grep -q '^TERM 500$' "$T/fx/calls" && ok "--pid ends a watch run" || bad "--pid watch"
cp "$T/ps.saved" "$T/fx/ps"
$S --min 0 >/dev/null 2>&1; [ $? = 2 ] && ok "--min 0 is a usage error" || bad "--min 0"
exit "$fail"
