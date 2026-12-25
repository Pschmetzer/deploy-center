#!/bin/bash
# The delete steps of `deploys disk` (lib/disk.sh, lib/diskworktrees.sh): what they must never remove. No network, no
# real tool; everything under a made-up home. Run: tests/disk-safety-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
repo="$PWD"
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" TMPDIR="$tmp/T" DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME/Library/Caches" "$TMPDIR" "$DEPLOYS_CONFIG" "$tmp/cwd" "$tmp/bin"
printf '#!/bin/bash\necho p1\necho "n%s/held open/file.sock"\n' "$TMPDIR" > "$tmp/bin/lsof"; chmod +x "$tmp/bin/lsof"
export PATH="$tmp/bin:$PATH"
export CONFIG_DIR="$DEPLOYS_CONFIG"
. lib/disk.sh; . lib/diskworktrees.sh
old() { find "$@" -exec touch -h -t 202001010000 {} + 2>/dev/null; }
there() { [ -e "$1" ] && echo kept || echo gone; }

# A name with a newline: the second half must never be taken as a path of its own (from the current folder).
nl=$'deploys-prs.x\nvictim'
mkdir -p "$TMPDIR/$nl" "$tmp/cwd/victim" "$TMPDIR/deploys-prs.plain" "$TMPDIR/old folder" "$TMPDIR/held open"
: > "$TMPDIR/old folder/f"; : > "$TMPDIR/held open/f"
old "$TMPDIR"
(cd "$tmp/cwd" && disk_run_step own-temp >/dev/null 2>&1)
expect "own-temp: a newline name deletes nothing else" "$(there "$tmp/cwd/victim")" kept
expect "own-temp: the plain folder goes" "$(there "$TMPDIR/deploys-prs.plain")" gone
(cd "$tmp/cwd" && disk_run_step tmp >/dev/null 2>&1)
expect "tmp: a newline name deletes nothing else" "$(there "$tmp/cwd/victim")" kept
expect "tmp: a name with a space goes" "$(there "$TMPDIR/old folder")" gone
expect "tmp: a folder with an open file stays" "$(there "$TMPDIR/held open")" kept
mkdir -p "$TMPDIR/again"; old "$TMPDIR/again"; : > "$TMPDIR/again/new"
expect "tmp: a change after the list keeps it" "$(printf '%s\n' "$TMPDIR/again" | disk_rm_list "$TMPDIR" disk_tmp_still >/dev/null; there "$TMPDIR/again")" kept

# The guard.
mkdir -p "$tmp/root/a" "$tmp/other/b"; ln -s "$tmp/other" "$tmp/root/link"; ln -s "$tmp/other/b" "$tmp/root/direct"
guard() { disk_rm_guard "$1" "$2" && echo may || echo no; }
expect "guard: inside the root" "$(guard "$tmp/root/a" "$tmp/root")" may
expect "guard: outside the root" "$(guard "$tmp/other/b" "$tmp/root")" no
expect "guard: through a linked folder" "$(guard "$tmp/root/link/b" "$tmp/root")" no
expect "guard: a link itself" "$(guard "$tmp/root/direct" "$tmp/root")" no
expect "guard: .. in the path" "$(guard "$tmp/root/a/../../other/b" "$tmp/root")" no
expect "guard: the home folder" "$(guard "$HOME" "$tmp")" no
expect "guard: a relative path" "$(cd "$tmp" && guard root/a "$tmp/root")" no
expect "guard: the root itself" "$(guard "$tmp/root" "$tmp/root")" no

# Transcripts are packed before they go, and stay when packing fails.
P="$HOME/.claude/projects/-Users-x-code-my app"
mkdir -p "$P/s1/subagents" "$P/memory"; echo one > "$P/s1.jsonl"; echo two > "$P/s1/subagents/a.jsonl"; echo keep > "$P/memory/m.md"
old "$P/s1.jsonl" "$P/s1"
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/tar"; chmod +x "$tmp/bin/tar"; hash -r
rc=0; disk_run_step transcripts >/dev/null 2>&1 || rc=$?
expect "transcripts: no archive, nothing goes" "$rc $(there "$P/s1.jsonl") $(there "$P/s1")" "1 kept kept"
rm -f "$tmp/bin/tar"; hash -r
disk_run_step transcripts >/dev/null 2>&1
expect "transcripts: the old session goes, memory stays" "$(there "$P/s1.jsonl") $(there "$P/s1") $(there "$P/memory/m.md")" "gone gone kept"
a="$(find "$DEPLOYS_CONFIG/disk/backup/transcripts" -name 'transcripts-*.tar.gz' | head -n 1)"
tar -xzf "$a" -C "$HOME/.claude/projects"
expect "transcripts: brought back from the archive" "$(cat "$P/s1.jsonl" "$P/s1/subagents/a.jsonl" | tr '\n' ' ')" "one two "
mv "$a" "${a%/*}/transcripts-20200101-000000-1-1.tar.gz"; a="${a%/*}/transcripts-20200101-000000-1-1.tar.gz"  # a name of another run
old "$a"; disk_run_step transcripts >/dev/null 2>&1
expect "transcripts: an archive older than 7 days goes" "$(there "$a")" gone

# clear caches: the cache of a running app stays, also when its name is longer than what `ps -c` prints.
mkdir -p "$HOME/Library/Caches/Made Up Studio Pro" "$HOME/Library/Caches/Idle Tool"
printf '#!/bin/bash\ncase "$*" in *axco*) echo "Made Up Studio P" ;; *) echo "/Applications/Made Up Studio Pro.app/Contents/MacOS/Made Up Studio Pro" ;; esac\n' > "$tmp/bin/ps"; chmod +x "$tmp/bin/ps"; hash -r
expect "caches: a running app with a long name keeps its cache" "$(disk_caches_list | grep -c '/Made Up Studio Pro$') $(disk_caches_list | grep -c '/Idle Tool$')" "0 1"
rm -f "$tmp/bin/ps"; hash -r

# clear caches says when something stayed.
mkdir -p "$HOME/Library/Caches/locked/inner" "$HOME/Library/Caches/plain"; : > "$HOME/Library/Caches/locked/inner/f"
chmod 500 "$HOME/Library/Caches/locked/inner"
if [ "$(id -u)" != 0 ]; then
  rc=0; disk_clear_run caches >/dev/null 2>&1 || rc=$?
  expect "caches: a failed delete is reported" "$rc" 1
  expect "caches: the rest still goes" "$(there "$HOME/Library/Caches/plain")" gone
fi
chmod 700 "$HOME/Library/Caches/locked/inner"

# `disk clear pip` stopped while it measures leaves no temp folder behind.
mkdir -p "$HOME/.cache/pip" "$tmp/one"
printf '#!/bin/bash\nmkdir "%s/one/d" && echo "%s/one/d"\n' "$tmp" "$tmp" > "$tmp/bin/mktemp"
printf '#!/bin/bash\n: > "%s/measuring"\nexec sleep 30\n' "$tmp" > "$tmp/bin/du"
chmod +x "$tmp/bin/mktemp" "$tmp/bin/du"; hash -r
perl -MPOSIX -e 'POSIX::setsid(); $SIG{INT} = "DEFAULT"; exec @ARGV' bash "$repo/deploys" disk clear pip >/dev/null 2>&1 &
run=$!
for _ in $(seq 100); do [ -e "$tmp/measuring" ] && break; sleep 0.1; done
expect "clear pip: the temp folder is there while it measures" "$(there "$tmp/one/d")" kept
kill -INT -- "-$run" 2>/dev/null; wait "$run" 2>/dev/null
expect "clear pip: Ctrl-C leaves no temp folder" "$(there "$tmp/one/d")" gone
rm -f "$tmp/bin/mktemp" "$tmp/bin/du"; hash -r

cd "$repo" || exit 1
[ "$fails" = 0 ] && echo "disk safety tests: all ok" || echo "disk safety tests: $fails failed"
exit "$fails"
