#!/bin/bash
# CLI hardening, part 8 (IDEEN-NEU-2026-12-17 CLI): process trees from one reading, link loops, key commands with several lines. Fakes only.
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
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( export DEPLOYS_LIB=1; . ./deploys; "$@" ); }

# proc_descendants: all levels, deepest first, and not the process itself.
bash -c 'bash -c "sleep 30 & wait" & wait' & top=$!
sleep 0.7
d="$(lib proc_descendants "$top" | wc -l | tr -d ' ')"
[ "$d" -ge 2 ] && ok "proc_descendants: two levels below the root found ($d)" || fail "proc_descendants" "$d"
expect "proc_descendants: not the root itself" "$(lib proc_descendants "$top" | grep -cx "$top" || true)" 0
lib disk_kill_tree "$top"; sleep 0.5
expect "disk_kill_tree: nothing of the tree is left" "$(pgrep -f 'sleep 30' | wc -l | tr -d ' ')" 0
expect "proc_descendants: a process without children has none" "$(lib proc_descendants 999999)" ""

# sha256_stdin
expect "sha256_stdin: the hex word only" "$(printf abc | lib sha256_stdin)" "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

# script_dir: a loop of links ends.
ln -s "$tmp/b" "$tmp/a"; ln -s "$tmp/a" "$tmp/b"
out="$(lib script_dir "$tmp/a" 2>&1; echo "rc=$?")"
has "script_dir: a link loop ends" "$out" "rc="

# A key command with several lines: the first is the key, the count is said, the lines are not.
cat > "$tmp/keycmd.sh" <<'SH'
printf 'sk-first-line\nsecond line\n'
SH
out="$( ( export DEPLOYS_LIB=1; . ./deploys; RENDER_API_KEY_CMD="bash $tmp/keycmd.sh" key_of render ) 2>&1 )"
has "key command: more than one line is said" "$out" "printed 2 lines; only the first is used"
case "$out" in *"second line"*) fail "key command: the extra lines are not echoed" "$out" ;; *) ok "key command: the extra lines are not echoed" ;; esac

echo; [ "$fails" = 0 ] && echo "cli r51 tests: all ok" || { echo "cli r51 tests: $fails failed"; exit 1; }
