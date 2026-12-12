#!/bin/bash
# Backups and swaps of `deploys disk` (lib/diskarchive.sh, diskworktrees.sh, diskapps.sh, diskdedupe.sh): what must
# survive. A made-up home, no network, no real tool. Run: tests/disk-hardening-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; tmp="$(cd "$tmp" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" TMPDIR="$tmp/T" DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 DEPLOYS_TESTING=1
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$HOME" "$TMPDIR" "$DEPLOYS_CONFIG"
export CONFIG_DIR="$DEPLOYS_CONFIG"
. lib/disk.sh; . lib/diskworktrees.sh; . lib/diskarchive.sh; . lib/diskapps.sh; . lib/diskdedupe.sh
there() { [ -e "$1" ] && echo kept || echo gone; }
mode() { ls -ld "$1" | cut -c1-10; }

# The backup of a project: a folder for its owner only, never one that is there already.
r="$tmp/repo"; git init -q "$r"; echo a > "$r/.env"
disk_archive_save "$r" "$DISK_DIR/backup/repo" .env
expect "backup: owner only" "$(mode "$DISK_DIR/backup") $(mode "$DISK_DIR/backup/repo")" "drwx------ drwx------"
rc=0; disk_archive_save "$r" "$DISK_DIR/backup/repo" .env 2>/dev/null || rc=$?
expect "backup: one that is there stays untouched" "$rc $(cat "$DISK_DIR/backup/repo/.env")" "1 a"
printf '#!/bin/sh\n' > "$r/.git/hooks/pre-push"; echo '*.local' >> "$r/.git/info/exclude"
disk_archive_gitlocal "$r" repo >/dev/null
g="$(find "$DISK_DIR/git-local" -mindepth 1 -maxdepth 1 -name 'repo-*' | head -n 1)"
expect "git-local: config, exclude and own hooks" "$(there "$g/config") $(there "$g/hooks/pre-push") $(grep -c '\*.local' "$g/info/exclude") $(find "$g/hooks" -name '*.sample' | wc -l | tr -d ' ')" "kept kept 1 0"

# A worktree that changes after its backup stays.
git -C "$r" commit -q --allow-empty -m init
git -C "$r" worktree add -q "$tmp/wt" -b side >/dev/null 2>&1
cp() { command cp "$@"; : > "$tmp/wt/late"; }
printf '.env\n' > "$tmp/wt/.gitignore"; command git -C "$tmp/wt" add .gitignore; command git -C "$tmp/wt" commit -q -m ignore; echo s > "$tmp/wt/.env"
rc=0; disk_retire_worktree "$tmp/wt" "$r" >/dev/null 2>&1 || rc=$?
unset -f cp
expect "worktree: something new after the backup keeps it" "$rc $(there "$tmp/wt/late")" "1 kept"
rm -f "$tmp/wt/late"
disk_retire_worktree "$tmp/wt" "$r" >/dev/null 2>&1
expect "worktree: clean with ignored files goes" "$(there "$tmp/wt")" gone

# node_modules a stopped run moved aside go back.
clean_cfg() { printf '%s\n' "$tmp/code"; }
w="$tmp/code/app/.claude/worktrees/w1"; mkdir -p "$w/.node_modules.dc-old.99999999/x"
x="$tmp/code/app/.claude/worktrees/w2"; mkdir -p "$x/.node_modules.dc-old.99999999" "$x/node_modules"
y="$tmp/code/app/.claude/worktrees/w3"; mkdir -p "$y/.node_modules.dc-old.$$"
disk_wtdeps_list() { :; }
expect "wt-deps: a left copy is a step of its own" "$(disk_wtdeps_step | cut -f1)" wt-deps
disk_wtdeps_run >/dev/null
expect "wt-deps: put back" "$(there "$w/node_modules/x")" kept
expect "wt-deps: not over a node_modules that is there, nor while its run works" "$(there "$x/.node_modules.dc-old.99999999") $(there "$y/.node_modules.dc-old.$$")" "kept kept"

# A file written while it is being swapped is not overwritten (cp -c: APFS).
if [ "$(uname -s)" = Darwin ]; then
  echo same > "$tmp/keeper"; echo same > "$tmp/file"; n=0
  written="$tmp/file"   # (inside disk_dedupe_one, $tmp is its own local)
  cmp() { command cmp "$@" || return 1; n=$((n + 1)); [ "$n" != 2 ] || { sleep 1; echo same > "$written"; }; return 0; }
  rc=0; disk_dedupe_one "$tmp/keeper" "$tmp/file" 644 >/dev/null || rc=$?
  unset -f cmp
  expect "dedupe: written in between, left alone" "$rc $(find "$tmp" -maxdepth 1 -name '.dc-dedupe.*' | wc -l | tr -d ' ')" "1 0"
  rc=0; disk_dedupe_one "$tmp/keeper" "$tmp/file" 644 >/dev/null || rc=$?
  expect "dedupe: else shared" "$rc" 0
fi

[ "$fails" = 0 ] && echo "disk hardening tests: all ok" || echo "disk hardening tests: $fails failed"
exit "$fails"
