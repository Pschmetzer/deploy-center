#!/bin/bash
# Retiring worktrees (deploys clean, deploys disk): four ways it lost, left behind or never finished something.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_CLAUDE_SESSIONS_DIR="$tmp/appsessions"; mkdir -p "$DEPLOYS_CLAUDE_SESSIONS_DIR"
g() { git -c user.name=t -c user.email=t@users.noreply.github.com "$@"; }
new_repo() {  # new_repo <folder>
  git init -q "$1"; git -C "$1" symbolic-ref HEAD refs/heads/main; echo '*.env' > "$1/.gitignore"; echo a > "$1/a"
  g -C "$1" add -A; g -C "$1" commit -qm a
}
retire() {  # retire <worktree> <repo>: disk_retire_worktree as the disk commands call it
  bash -c 'set -u; CONFIG_DIR="$DEPLOYS_CONFIG"; DISK_DIR="$CONFIG_DIR/disk"; . lib/disk.sh; . lib/diskworktrees.sh; disk_retire_worktree "$1" "$2"' _ "$1" "$2"
}

# 1: a repository folder with a space in its name: the changes still get a backup ref
repo="$tmp/My Shop"; new_repo "$repo"; g -C "$repo" worktree add -q -b f "$tmp/wt1"; echo b >> "$tmp/wt1/a"
retire "$tmp/wt1" "$repo" >/dev/null 2>&1; expect "space in the name: retired" "$?" "0"
ref="$(git -C "$repo" for-each-ref --format='%(refname)' refs/deploy-center/backup)"
expect "space in the name: the changes are in a ref" "$(git -C "$repo" show "${ref:-HEAD}:a" 2>/dev/null | tr '\n' ' ')" "a b "
expect "space in the name: no stash entry left" "$(git -C "$repo" stash list | wc -l | tr -d ' ')" "0"

# 2: git refuses to remove the folder: the worktree is as before and no copy, ref or stash piles up
repo="$tmp/shop2"; new_repo "$repo"; g -C "$repo" worktree add -q -b f "$tmp/wt2"; echo b >> "$tmp/wt2/a"; echo K=1 > "$tmp/wt2/local.env"
git -C "$repo" worktree lock "$tmp/wt2"
retire "$tmp/wt2" "$repo" >/dev/null 2>&1; expect "refused: exit 1" "$?" "1"
expect "refused: the change is back" "$(tr '\n' ' ' < "$tmp/wt2/a")" "a b "
expect "refused: no backup folder stays" "$(ls "$DEPLOYS_CONFIG/disk/backup" 2>/dev/null | grep -c shop2)" "0"
expect "refused: no ref stays" "$(git -C "$repo" for-each-ref refs/deploy-center/backup | wc -l | tr -d ' ')" "0"
expect "refused: the ignored file is untouched" "$(cat "$tmp/wt2/local.env")" "K=1"

# 3: an app session that names its folder through a link still protects the worktree
mkdir -p "$tmp/real/wt3"; ln -s "$tmp/real" "$tmp/link"; real="$(cd "$tmp/real/wt3" && pwd -P)"
jq -n --arg c "$tmp/link/wt3" '{cwd:$c}' > "$DEPLOYS_CLAUDE_SESSIONS_DIR/local_1.json"
r="$(bash -c 'CONFIG_DIR="$DEPLOYS_CONFIG"; DISK_DIR="$CONFIG_DIR/disk"; . lib/disk.sh; . lib/diskworktrees.sh; l="$(disk_wt_sessions)"; disk_wt_used "$l" "$1" && echo used || echo unused' _ "$real")"
expect "session folder behind a link: in use" "$r" "used"
rm -f "$DEPLOYS_CLAUDE_SESSIONS_DIR/local_1.json"

# 4: clean: a detached worktree with commits that are on no branch stays, even when they add up to nothing
git init -q --bare "$tmp/origin.git"; mkdir -p "$tmp/code"; repo="$tmp/code/shop"; new_repo "$repo"
git -C "$repo" remote add origin "$tmp/origin.git"; git -C "$repo" push -q origin main; git -C "$repo" fetch -q origin
g -C "$repo" worktree add -q --detach "$tmp/wt4" main; echo x > "$tmp/wt4/x"; g -C "$tmp/wt4" add x; g -C "$tmp/wt4" commit -qm x
g -C "$tmp/wt4" revert -n HEAD >/dev/null; g -C "$tmp/wt4" commit -qm undo
g -C "$repo" worktree add -q --detach "$tmp/wt5" main
# GNU find's `-mtime -0` still matches what was written within the last second (BSD find's matches nothing).
sleep 2
cli clean --root "$tmp/code" --days 0 --worktrees --yes >/dev/null 2>&1
expect "detached with its own commits: stays" "$([ -d "$tmp/wt4" ] && echo there || echo gone)" "there"
expect "detached on main: goes" "$([ -d "$tmp/wt5" ] && echo there || echo gone)" "gone"
[ "$fails" = 0 ] && echo "All worktree retire tests passed." || { echo "$fails failed"; exit 1; }
