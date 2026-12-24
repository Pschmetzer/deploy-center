#!/bin/bash
# What archiving, repo copies and scratch folders must not lose (lib/diskarchive.sh, lib/diskworktrees.sh,
# lib/disk.sh). Temp repos only. Run: tests/disk-archive-safety-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
export HOME="$tmp/home" DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
export CONFIG_DIR="$DEPLOYS_CONFIG" DISK_DIR="$DEPLOYS_CONFIG/disk"
. lib/disk.sh; . lib/diskworktrees.sh; . lib/diskarchive.sh
git config --global user.email t@example.invalid; git config --global user.name t; git config --global init.defaultBranch main

git init -q --bare "$tmp/remote.git"; r="$tmp/r"; git clone -q "$tmp/remote.git" "$r" 2>/dev/null
echo a > "$r/a"; git -C "$r" add a; git -C "$r" commit -qm a; git -C "$r" push -q origin main
git -C "$r" tag v1; git -C "$r" push -q origin v1
expect "tags: same on the remote" "$(disk_tags_on_remote "$r" origin && echo yes || echo no)" yes
git -C "$r" commit -qm b --allow-empty; git -C "$r" push -q origin main; git -C "$r" tag -f v1 >/dev/null
expect "tags: another object under the same name" "$(disk_tags_on_remote "$r" origin && echo yes || echo no)" no

# A commit only the reflog knows, and a note, go into the bundle.
git -C "$r" commit -qm lost --allow-empty; lost="$(git -C "$r" rev-parse HEAD)"; git -C "$r" reset -q --hard HEAD~1
git -C "$r" notes add -m note HEAD
b="$(disk_bundle_own "$r" "$tmp/out/own.bundle")"
expect "bundle: written" "$b" "$tmp/out/own.bundle"
git clone -q "$tmp/remote.git" "$tmp/c" 2>/dev/null; git -C "$tmp/c" fetch -q "$b" '+refs/*:refs/*' 2>/dev/null
expect "bundle: reflog commit and note" "$(git -C "$tmp/c" cat-file -t "$lost") $(git -C "$tmp/c" notes show HEAD)" "commit note"
expect "bundle: no temporary refs stay" "$(git -C "$r" for-each-ref refs/deploy-center | wc -l | tr -d ' ')" 0
git clone -q "$tmp/remote.git" "$tmp/c2" 2>/dev/null
expect "bundle: nothing of its own, no bundle" "$(disk_bundle_own "$tmp/c2" "$tmp/out/none.bundle")$([ -e "$tmp/out/none.bundle" ] && echo file)" ""

# Archiving keeps a project with a change git status does not show.
git -C "$r" update-index --skip-worktree a; echo local-key > "$r/a"
expect "archive: a skip-worktree change keeps the project" "$(disk_archive_block "$r")" "changes git status does not show (skip-worktree, assume-unchanged)"
git -C "$r" update-index --no-skip-worktree a; git -C "$r" checkout -q -- a

# build/ is only rebuildable next to a manifest.
mkdir -p "$tmp/p/web/dist" "$tmp/p/data/out"; : > "$tmp/p/web/package.json"
expect "rebuild: by manifest" "$(cd "$tmp/p" && printf 'web/dist\ndata/out/x.csv\nnode_modules/y\nbuild\nweb/.env\n' | disk_ignored_keep | tr '\n' ' ')" "data/out/x.csv build web/.env "

# Scratch folders: patterns with spaces are not split, and anything deep inside counts.
mkdir -p "$HOME/my scratch/a" "$HOME/my" "$HOME/deep/x/y" "$HOME/envy/sub" "$HOME/plain"
git init -q "$HOME/deep/x/y/clone"; git -C "$HOME/deep/x/y/clone" commit -qm local --allow-empty
echo K=1 > "$HOME/envy/sub/.env"
find "$HOME" -exec touch -h -t 202001010000 {} + 2>/dev/null
# shellcheck disable=SC2088  # settings hold "~/..." as written; disk.sh expands it
disk_cfg() { printf '%s\n' "~/my scratch" "~/deep" "~/envy" "~/plain"; }
disk_transcript_days() { echo 14; }
disk_one_line() { return 0; }
export DEPLOYS_DISK_PS="" DEPLOYS_DISK_LSOF=""
expect "scratch: list" "$(disk_scratch_list 2>/dev/null | sed "s#$HOME/##" | tr '\n' '|')" "my scratch|plain|"

# A folder too large to search to the end stays, and the search ends after about the limit.
mkdir -p "$tmp/slow"; printf '#!/bin/bash\nexec sleep 30\n' > "$tmp/slow/find"; chmod +x "$tmp/slow/find"
t0=$SECONDS
expect "scratch: a folder too large to search stays" "$(DEPLOYS_DISK_FIND_SECS=1 PATH="$tmp/slow:$PATH" disk_scratch_hold "$HOME/plain")" "too large to check in 1 s"
[ $((SECONDS - t0)) -lt 15 ] && ok "scratch: gave up after about the limit" || fail "scratch: gave up after about the limit" "took $((SECONDS - t0)) s"
expect "scratch: nothing in the way of an empty folder" "$(disk_scratch_hold "$HOME/plain")" ""
expect "scratch: a .env file holds the folder" "$(disk_scratch_hold "$HOME/envy")" "a .env file"

[ "$fails" -eq 0 ] && echo "All disk archive safety tests passed." || { echo "$fails failed"; exit 1; }
