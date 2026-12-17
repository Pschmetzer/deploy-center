#!/bin/bash
# tests/pgidle-tests.sh — `deploys pg-idle`: which local Postgres servers count as unused. Fixtures only, nothing is killed.
set -u
. "$(dirname "$0")/isolate.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T" "$HOME"' EXIT
export DEPLOYS_CONFIG="$T/config" DEPLOYS_PERF_FIXTURE="$T/fx"; mkdir -p "$DEPLOYS_CONFIG" "$T/fx"
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }

cat > "$T/fx/ps-pg" <<'PS'
  100     1 /x/bin/postgres -D /tmp/a -p 1
  200     1 /x/bin/postgres -D /tmp/b -p 2
  201   200 postgres: me app 127.0.0.1(5000) idle
  202   200 postgres: checkpointer
  300     1 /x/bin/postgres -D /opt/homebrew/var/postgresql@17
PS
echo "n/private/tmp/idle-db" > "$T/fx/pgcwd-100"
echo "n/private/tmp/used-db" > "$T/fx/pgcwd-200"
echo "n/opt/homebrew/var/postgresql@17" > "$T/fx/pgcwd-300"
run() { DEPLOYS_PERF_NOW="$1" bash "$ROOT/deploys" pg-idle --yes --json 2>&1; }

out="$(run 1000000)"
[ "$(jq -sc '.[0].servers | map(.idleMin)' <<<"$out")" = "[0,0]" ] && ok "first seen counts as used; the Homebrew server is left out" || bad "first look: $out"
out="$(run 1003600)"
[ "$(jq -sc '.[0].servers | map({d: .dataDir, i: .idleMin, c: .clients}) | sort_by(.d)' <<<"$out")" = '[{"d":"/private/tmp/idle-db","i":60,"c":0},{"d":"/private/tmp/used-db","i":0,"c":1}]' ] \
  && ok "without a client it ages; with one it does not" || bad "after an hour: $out"
grep -q 'stopped, unused 60 min: /private/tmp/idle-db' "$DEPLOYS_CONFIG/perf/clean.log" && ok "the unused one is stopped" || bad "not stopped"
grep -q 'used-db' "$DEPLOYS_CONFIG/perf/clean.log" && bad "the used one was stopped" || ok "the used one stays"
# A live session that ran a command naming the scratchpad keeps its server; one that only printed it does not.
mkdir -p "$HOME/.claude/sessions" "$HOME/.claude/projects/p"
echo "{\"pid\":$$,\"sessionId\":\"abc\"}" > "$HOME/.claude/sessions/1.json"
printf '{"input":{"command":"pg_ctl -D /tmp/claude-502/s/111/scratchpad/pg start"}}\n{"output":"/tmp/claude-502/s/222/scratchpad/pg"}\n' > "$HOME/.claude/projects/p/abc.jsonl"
printf '  400     1 /x/bin/postgres -D pg\n  500     1 /x/bin/postgres -D pg\n' > "$T/fx/ps-pg"
echo "n/private/tmp/claude-502/s/111/scratchpad/pg" > "$T/fx/pgcwd-400"; echo "n/private/tmp/claude-502/s/222/scratchpad/pg" > "$T/fx/pgcwd-500"
run 2000000 >/dev/null; out="$(run 2003600)"
[ "$(jq -sc '.[0].servers | sort_by(.dataDir) | map(.idleMin)' <<<"$out")" = "[0,60]" ] && ok "its own session keeps it; a mere listing does not" || bad "owner: $out"

bash "$ROOT/deploys" pg-idle on >/dev/null && [ "$(bash "$ROOT/deploys" pg-idle status)" = on ] && ok "on" || bad "on/status"
exit "$fail"
