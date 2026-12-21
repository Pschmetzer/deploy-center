#!/bin/bash
# deploys backlog-check: a made-up idea file against a made-up lib folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/root/lib"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
: > "$tmp/root/lib/x-release-name.sh"; : > "$tmp/root/lib/x-memo.sh"
cat > "$tmp/ideas.md" <<'MD'
- [Feature] [P3] Zeta idea: something later (Aufwand S)
- [Feature] [P2] Release name for every deploy: generated names (Aufwand S)
- [Feature] [P1] Alpha idea: first (Aufwand L)
- [Feature] [P2] Beta idea: second (Aufwand S)
- [x] Ticked idea: not looked at (Aufwand S)
MD
j="$(lib x_backlog_check_main "$tmp/ideas.md" --root "$tmp/root" --json)"
expect "the one with a command" "$(jq -c '[.possiblyDone[] | .command]' <<<"$j")" '["release-name"]'
expect "order: P1, then P2 small, then P3" "$(jq -c '[.open[] | .idea | sub("^(\\[[^]]*\\] *)+"; "") | .[0:5]]' <<<"$j")" '["Alpha","Beta ","Zeta "]'
expect "the file is untouched" "$(grep -c '^- \[x\]' "$tmp/ideas.md")" "1"
expect "text form" "$(lib x_backlog_check_main "$tmp/ideas.md" --root "$tmp/root" | head -n 1)" "Possibly done (1): a guess, check before you tick it"
expect "a missing file" "$(lib x_backlog_check_main "$tmp/none.md" >/dev/null 2>&1; echo $?)" "1"
exit "$fails"
