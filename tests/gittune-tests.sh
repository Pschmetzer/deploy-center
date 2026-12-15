#!/bin/bash
# tests/gittune-tests.sh — `deploys git-tune`: only unset values, only big repos. Made-up repos.
set -u
. "$(dirname "$0")/isolate.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T" "$HOME"' EXIT
export DEPLOYS_CONFIG="$T/config"; mkdir -p "$DEPLOYS_CONFIG"
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }
for r in big chosen many; do git init -q "$T/src/$r"; head -c 2200000 /dev/urandom > "$T/src/$r/f"; git -C "$T/src/$r" add f; done
git init -q "$T/src/small"
git -C "$T/src/chosen" config core.untrackedCache false
git -C "$T/src/many" config feature.manyFiles true
printf '{"roots":["%s"]}' "$T/src" > "$DEPLOYS_CONFIG/repos.json"
echo '{"gitTuneMB":1}' > "$DEPLOYS_CONFIG/perf.json"
get() { git -C "$T/src/$1" config --get "$2"; }
bash "$ROOT/deploys" git-tune >/dev/null; [ -z "$(get big index.version)" ] && ok "without --yes nothing is set" || bad "set without --yes"
bash "$ROOT/deploys" git-tune --yes >/dev/null
[ "$(get big core.untrackedCache),$(get big index.version)" = true,4 ] && ok "a big repo gets both" || bad "big"
[ "$(get chosen core.untrackedCache),$(get chosen index.version)" = false,4 ] && ok "a chosen value stays" || bad "chosen"
[ -z "$(get many index.version)$(get small index.version)" ] && ok "manyFiles and small repos are left" || bad "many/small"
exit "$fail"
