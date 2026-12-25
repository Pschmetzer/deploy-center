#!/bin/bash
# Retiring and finding Claude worktrees (lib/diskworktrees.sh, lib/clean.sh): what must not be lost. Temp repos and
# a fake lsof only. Run: tests/disk-worktree-tests.sh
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
mkdir -p "$HOME/code" "$DEPLOYS_CONFIG" "$tmp/bin"
printf '#!/bin/bash\necho p1\necho "n%s/elsewhere"\n' "$tmp" > "$tmp/bin/lsof"; chmod +x "$tmp/bin/lsof"
export PATH="$tmp/bin:$PATH"
export CONFIG_DIR="$DEPLOYS_CONFIG" DISK_DIR="$DEPLOYS_CONFIG/disk"
export DEPLOYS_CLAUDE_SESSIONS_DIR="$tmp/sessions"
. lib/clean.sh; . lib/diskworktrees.sh
disk_transcript_days() { echo 14; }
printf '{"roots":["%s/code"]}\n' "$HOME" > "$CONFIG_DIR/clean.json"
git config --global user.email t@example.invalid; git config --global user.name t; git config --global init.defaultBranch main

repo="$HOME/code/app"; git init -q "$repo"
printf 'secret.env\nbig.bin\n' > "$repo/.gitignore"; echo one > "$repo/a"; git -C "$repo" add -A; git -C "$repo" commit -qm one
wt() { git -C "$repo" worktree add -q -b "$1" "$repo/.claude/worktrees/$1"; echo "$repo/.claude/worktrees/$1"; }
echo mine > "$repo/a"; git -C "$repo" stash push -q -m "the user's own"

# Too many ignored files: the worktree stays with its changes.
w="$(wt big)"; echo two > "$w/a"; echo new > "$w/u"; dd if=/dev/zero of="$w/big.bin" bs=1048576 count=52 2>/dev/null
disk_retire_worktree "$w" "$repo" >/dev/null 2>&1; rc=$?
expect "too big: fails and keeps the changes" "$rc $(cat "$w/a") $(cat "$w/u")" "1 two new"

# git refuses to remove it: the changes come back.
w="$(wt stays)"; echo two > "$w/a"; echo new > "$w/u"
git() { case " $* " in *" worktree remove "*) return 1 ;; esac; command git "$@"; }
disk_retire_worktree "$w" "$repo" >/dev/null 2>&1; rc=$?
unset -f git
expect "remove fails: the changes come back" "$rc $(cat "$w/a") $(cat "$w/u")" "1 two new"

# It goes: the backup holds the changes and the ignored file, the user's stash stays.
w="$(wt goes)"; echo three > "$w/a"; echo new > "$w/u"; echo key > "$w/secret.env"
disk_retire_worktree "$w" "$repo" >/dev/null 2>&1; rc=$?
expect "retire: gone" "$rc $([ -e "$w" ] && echo there || echo gone)" "0 gone"
expect "retire: ignored file copied" "$(cat "$DISK_DIR/backup/app-goes/secret.env")" key
expect "retire: changes in the backup ref" "$(git -C "$repo" show refs/deploy-center/backup/app-goes:a) $(git -C "$repo" show 'refs/deploy-center/backup/app-goes^3:u')" "three new"
expect "retire: only the user's stash is left" "$(git -C "$repo" stash list | wc -l | tr -d ' ') $(git -C "$repo" stash list | grep -c "the user's own")" "1 1"

expect "retire: the backup is written to the list (repo, name, ref, branch)" "$(awk -F'\t' -v r="$repo" '$2 == r && $3 == "app-goes" { print $4, $5 }' "$DISK_DIR/backups.tsv")" "refs/deploy-center/backup/app-goes goes"
bl="$(bash ./deploys disk backups --json 2>/dev/null)"
expect "retire: disk backups finds the ref without knowing the repo" "$(jq -r '.stashes[] | select(.name == "app-goes") | [.ref, .branch, (.restore | contains("stash apply refs/deploy-center/backup/app-goes"))] | join(" ")' <<<"$bl")" "refs/deploy-center/backup/app-goes goes true"
w2="$(wt clean-one)"
disk_retire_worktree "$w2" "$repo" >/dev/null 2>&1
expect "retire: a worktree without anything to keep adds no line" "$(grep -c 'clean-one' "$DISK_DIR/backups.tsv")" 0

# The list grew between the look and the drop: the other stash goes back on it.
sr="$tmp/stashes"; git init -q "$sr"; echo 1 > "$sr/f"; git -C "$sr" add -A; git -C "$sr" commit -qm 1
echo ours > "$sr/f"; git -C "$sr" stash push -q -m ours; ours="$(git -C "$sr" rev-parse 'stash@{0}')"
echo other > "$sr/f"; git -C "$sr" stash push -q -m other; other="$(git -C "$sr" rev-parse 'stash@{0}')"
disk_stash_drop "$sr" 0 "$ours"
expect "stash drop: another one that went is put back" "$(git -C "$sr" stash list --format=%H | grep -c -e "$ours" -e "$other")" 2
disk_stash_drop "$sr" 1 "$ours"
expect "stash drop: the own one goes" "$(git -C "$sr" stash list --format=%H)" "$other"

# A local change git status does not show (skip-worktree, assume-unchanged): no backup would hold it, so it stays.
w="$(wt marked)"; git -C "$w" update-index --skip-worktree a; echo local-key > "$w/a"
disk_retire_worktree "$w" "$repo" >/dev/null 2>&1; rc=$?
expect "skip-worktree change: kept" "$rc $(cat "$w/a" 2>/dev/null)" "1 local-key"
git -C "$w" update-index --no-skip-worktree a; git -C "$w" update-index --assume-unchanged a
expect "assume-unchanged change: seen" "$(git -C "$w" status --porcelain | wc -l | tr -d ' ') $(git_hidden_changes "$w" && echo hidden)" "0 hidden"
git -C "$w" update-index --no-assume-unchanged a; git -C "$w" checkout -q -- a; git -C "$w" update-index --skip-worktree a
expect "marked but unchanged: nothing hidden" "$(git_hidden_changes "$w" && echo hidden)" ""
rm "$w/a"
expect "marked and not there (sparse checkout): nothing hidden" "$(git_hidden_changes "$w" && echo hidden)" ""
disk_retire_worktree "$w" "$repo" >/dev/null 2>&1; rc=$?
expect "nothing hidden: it goes" "$rc $([ -e "$w" ] && echo there || echo gone)" "0 gone"

# Sessions: a broken file hides nothing, and a session in a subfolder protects the worktree.
old() { find "$@" -exec touch -h -t 202001010000 {} + 2>/dev/null; }
w="$(wt held)"; mkdir -p "$w/sub" "$tmp/sessions/a"
echo 'not json' > "$tmp/sessions/a/local_0.json"
printf '{"cwd":"%s/sub","isArchived":false}\n' "$w" > "$tmp/sessions/a/local_1.json"
old "$w" "$repo/.git/worktrees/held"
expect "session in a subfolder: kept" "$(disk_old_worktrees | grep '/held' | cut -f1,2)" "$(printf 'keep\tsession')"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"; hash -r
git -C "$repo" update-ref refs/remotes/origin/main HEAD
expect "session: not a finished worktree" "$(disk_done_worktrees | grep -c '/held')" 0
rm "$tmp/sessions/a/local_1.json"
expect "no session: finished" "$(disk_done_worktrees | grep -c '/held')" 1

# More changed files than are looked at: in use, though the ones looked at are old.
w="$(wt many)"; mkdir -p "$w/m"; for i in $(seq 1 205); do : > "$w/m/$i"; done; old "$w" "$repo/.git/worktrees/many"
expect "over 200 changed files: recent" "$(clean_recent "$w" 2 && echo recent || echo idle)" recent
rm -rf "$w/m"; old "$w" "$repo/.git/worktrees/many"
expect "without them: idle" "$(clean_recent "$w" 2 && echo recent || echo idle)" idle
git -C "$repo" worktree remove --force "$w"

# lsof fails: no worktree is offered.
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/lsof"
expect "lsof fails: nothing finished" "$(disk_done_worktrees 2>/dev/null)" ""
expect "lsof fails: nothing old" "$(disk_old_worktrees 2>/dev/null)" ""

# A file deep inside with a non-ASCII name counts as recent use.
w="$(wt deep)"; mkdir -p "$w/d"; echo x > "$w/d/ü.txt"; old "$w" "$repo/.git/worktrees/deep"
touch "$w/d/ü.txt"; touch -t 202001010000 "$w/d"
expect "non-ASCII change: recent" "$(clean_recent "$w" 2 && echo recent || echo idle)" recent

# Sizes add up over several du runs (500 paths each).
printf '#!/bin/bash\nshift 2\nfor f; do printf "100\\t%%s\\n" "$f"; done\necho $# >> "%s/du-runs"\n' "$tmp" > "$tmp/bin/du"; chmod +x "$tmp/bin/du"; hash -r
expect "du: every run counts" "$(for i in $(seq 1200); do printf 'f%s\0' "$i"; done | disk_sum0_kb)" 120000
expect "du: 500 paths a run" "$(tr '\n' ' ' < "$tmp/du-runs")" "500 500 200 "
rm "$tmp/bin/du"; hash -r

[ "$fails" -eq 0 ] && echo "All disk worktree tests passed." || { echo "$fails failed"; exit 1; }
