#!/bin/bash
# Tests for `deploys clean` (lib/clean.sh). No network: a made-up repo with worktrees in a temp folder.
# Run: tests/clean-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/root"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
cli() { env DEPLOYS_JOURNAL="$tmp/journal.jsonl" bash ./deploys "$@"; }
old() { find "$1" "$(git -C "$1" rev-parse --absolute-git-dir)" -maxdepth 3 -exec touch -t 202001010000 {} + 2>/dev/null; }

# origin (bare) and a clone "shop" with main
git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/root/shop" 2>/dev/null
r="$tmp/root/shop"
printf 'node_modules/\n.next/\n.env\n' > "$r/.gitignore"; echo a > "$r/a.txt"; mkdir -p "$r/build"; echo kept > "$r/build/tracked.txt"
git -C "$r" add -A && git -C "$r" commit -qm init && git -C "$r" push -q origin main 2>/dev/null

# merged: a branch whose change is in main (squash style: same content, other commit)
git -C "$r" worktree add -q -b merged "$tmp/root/shop-merged" main
echo b > "$tmp/root/shop-merged/b.txt"; git -C "$tmp/root/shop-merged" add -A; git -C "$tmp/root/shop-merged" commit -qm b
echo b > "$r/b.txt"; git -C "$r" add -A; git -C "$r" commit -qm "squash b"; git -C "$r" push -q origin main 2>/dev/null
mkdir -p "$tmp/root/shop-merged/node_modules/x"; echo 1 > "$tmp/root/shop-merged/node_modules/x/i.js"
echo SECRET=made-up > "$tmp/root/shop-merged/.env"   # ignored: git worktree remove would delete it
# open: not merged, with node_modules and a tracked build/ folder
git -C "$r" worktree add -q -b open "$tmp/root/shop-open" main
echo c > "$tmp/root/shop-open/c.txt"; git -C "$tmp/root/shop-open" add -A; git -C "$tmp/root/shop-open" commit -qm c
mkdir -p "$tmp/root/shop-open/node_modules/y" "$tmp/root/shop-open/.next"; echo 1 > "$tmp/root/shop-open/node_modules/y/i.js"
# dirty: merged but with an uncommitted change
git -C "$r" worktree add -q -b dirty "$tmp/root/shop-dirty" main
echo z >> "$tmp/root/shop-dirty/a.txt"; mkdir -p "$tmp/root/shop-dirty/node_modules"
# fresh: changed just now, with node_modules
git -C "$r" worktree add -q -b fresh "$tmp/root/shop-fresh" main
mkdir -p "$tmp/root/shop-fresh/node_modules"
# busy: old on the outside, but a file deep inside was saved just now (a session at work)
git -C "$r" worktree add -q -b busy "$tmp/root/shop-busy" main
mkdir -p "$tmp/root/shop-busy/src/deep" "$tmp/root/shop-busy/node_modules"
for w in merged open dirty busy; do old "$tmp/root/shop-$w"; done
echo now > "$tmp/root/shop-busy/src/deep/file.ts"; touch -t 202001010000 "$tmp/root/shop-busy/src"
git -C "$tmp/root/shop-dirty" status >/dev/null   # looking must not make a worktree "recent"

out="$(cli clean 2>&1)"; expect "no root: a hint" "$(echo "$out" | grep -c 'deploys clean --root')" 1

out="$(cli clean --root "$tmp/root" --json)"
expect "dry run deletes nothing" "$(echo "$out" | jq .deleted)" false
expect "dry run: node_modules still there" "$([ -d "$tmp/root/shop-open/node_modules" ] && echo yes)" yes
expect "build items: open node_modules, .next, merged node_modules, dirty node_modules" \
  "$(echo "$out" | jq -r '[.items[]|select(.kind=="build")|(.path|split("/")|last)+":"+.what]|sort|join(" ")')" \
  "shop-dirty:node_modules shop-merged:node_modules shop-open:.next shop-open:node_modules"
expect "tracked build/ is not listed" "$(echo "$out" | jq '[.items[]|select(.what=="build")]|length')" 0
expect "fresh worktree left alone" "$(echo "$out" | jq '[.items[]|select(.path|test("fresh"))]|length')" 0
expect "main checkout left alone" "$(echo "$out" | jq --arg r "$r" '[.items[]|select(.path==$r)]|length')" 0
expect "kept recent counted (fresh, busy)" "$(echo "$out" | jq .keptRecent)" 2
expect "busy worktree left alone" "$(echo "$out" | jq '[.items[]|select(.path|test("busy"))]|length')" 0

out="$(cli clean --root "$tmp/root" --worktrees --json)"
expect "--worktrees: merged worktree is a candidate" "$(echo "$out" | jq -r '[.items[]|select(.kind=="worktree")|.what]|join(" ")')" merged

cli clean --root "$tmp/root" --worktrees --yes >/dev/null 2>&1
expect "merged worktree removed" "$([ -d "$tmp/root/shop-merged" ] && echo there || echo gone)" gone
expect "merged worktree: its .env backed up first" "$(cat "$DEPLOYS_CONFIG/disk/backup/shop-shop-merged/.env" 2>/dev/null)" SECRET=made-up
expect "its branch stays" "$(git -C "$r" rev-parse -q --verify refs/heads/merged >/dev/null && echo yes)" yes
expect "open: node_modules gone" "$([ -d "$tmp/root/shop-open/node_modules" ] && echo there || echo gone)" gone
expect "open: commits and files stay" "$(cat "$tmp/root/shop-open/c.txt")" c
expect "dirty: change kept" "$(git -C "$tmp/root/shop-dirty" status --porcelain | wc -l | tr -d ' ')" 1
expect "dirty worktree kept" "$([ -d "$tmp/root/shop-dirty" ] && echo there)" there
expect "fresh: node_modules kept" "$([ -d "$tmp/root/shop-fresh/node_modules" ] && echo there)" there
expect "tracked build/ kept" "$(cat "$r/build/tracked.txt")" kept
expect "journal line" "$(grep -c '"clean"' "$tmp/journal.jsonl" 2>/dev/null)" 1
expect "journal: housekeeping is no deploy" "$(jq -r 'select(.name == "clean") | .result' "$tmp/journal.jsonl")" other

out="$(cli clean --root "$tmp/root" --min-free 1 --json)"
expect "enough free space: skipped" "$(echo "$out" | jq .skipped)" true

# --docker: build cache and dangling images through a fake docker, never volumes or containers.
mkdir -p "$tmp/dbin"; cat > "$tmp/dbin/docker" <<'D'
#!/bin/bash
echo "$*" >> "$DOCKER_CALLS"
case "$1" in info) exit 0 ;; builder) echo "Total reclaimed space: 1.5GB" ;; image) echo "Total reclaimed space: 0B" ;; esac
D
chmod +x "$tmp/dbin/docker"; export DOCKER_CALLS="$tmp/docker.calls"; : > "$DOCKER_CALLS"
out="$(DEPLOYS_DOCKER_BIN="$tmp/dbin/docker" cli clean --root "$tmp/root" --docker --yes 2>&1)"
expect "docker: build cache pruned" "$(grep -c 'builder prune -f --filter until=72h' "$DOCKER_CALLS")" 1
expect "docker: dangling images pruned" "$(grep -c '^image prune -f$' "$DOCKER_CALLS")" 1
expect "docker: never volumes or system prune" "$(grep -cE 'volume|system' "$DOCKER_CALLS")" 0
expect "docker: reported" "$(echo "$out" | grep -c 'Docker build cache: Total reclaimed space: 1.5GB')" 1
: > "$DOCKER_CALLS"; DEPLOYS_DOCKER_BIN="$tmp/dbin/docker" cli clean --root "$tmp/root" --docker >/dev/null 2>&1
expect "docker: nothing without --yes" "$(wc -l < "$DOCKER_CALLS" | tr -d ' ')" 0
out="$(DEPLOYS_DOCKER_BIN="$tmp/nope" cli clean --root "$tmp/root" --docker --yes 2>&1)"
expect "docker missing: left alone" "$(echo "$out" | grep -c 'Docker does not run')" 1

# A merged worktree whose ignored files are too big to back up is not offered (it could not be removed).
printf 'blob/\n' >> "$r/.git/info/exclude"
git -C "$r" worktree add -q -b big "$tmp/root/shop-big" origin/main; mkdir -p "$tmp/root/shop-big/blob"
dd if=/dev/zero of="$tmp/root/shop-big/blob/db" bs=1024 count=52000 2>/dev/null; old "$tmp/root/shop-big"
expect "big ignored files: not a candidate" "$(cli clean --root "$tmp/root" --worktrees --json | jq '[.items[]|select(.path|test("shop-big"))|select(.kind=="worktree")]|length')" 0

# Automatic worktree cleanup: the switch, open Claude sessions, locked worktrees, the perf agent's run.
for w in done1 open1 lock1; do git -C "$r" worktree add -q -b "$w" "$tmp/root/shop-$w" origin/main; old "$tmp/root/shop-$w"; done
git -C "$r" worktree lock "$tmp/root/shop-lock1"; old "$tmp/root/shop-lock1"
mkdir -p "$tmp/sessions"; printf '{"cwd":"%s","isArchived":false}' "$tmp/root/shop-open1" > "$tmp/sessions/local_a.json"
printf '{"roots":["%s"]}' "$tmp/root" > "$DEPLOYS_CONFIG/clean.json"
export DEPLOYS_CLAUDE_SESSIONS_DIR="$tmp/sessions"
printf '{"cwd":"%s","isArchived":false}' "$tmp/gone" > "$tmp/sessions/local_b.json"   # a session folder that is not there
cli clean --auto-worktrees --yes >/dev/null 2>&1
expect "switch off: the daily run keeps worktrees" "$([ -d "$tmp/root/shop-done1" ] && echo there)" there
cli clean schedule worktrees on >/dev/null 2>&1
expect "switch on: saved, roots kept" "$(jq -c '[.worktrees, (.roots|length)]' "$DEPLOYS_CONFIG/clean.json")" '[true,1]'
cli clean --only-worktrees --yes >/dev/null 2>&1
expect "merged worktree removed" "$([ -d "$tmp/root/shop-done1" ] && echo there || echo gone)" gone
expect "open Claude session: kept" "$([ -d "$tmp/root/shop-open1" ] && echo there)" there
expect "locked: kept" "$([ -d "$tmp/root/shop-lock1" ] && echo there)" there
expect "--only-worktrees leaves build folders" "$([ -d "$tmp/root/shop-fresh/node_modules" ] && echo there)" there

# The daily job carries PATH and the DEPLOYS_* settings: launchd's bare PATH has no docker, and a job that reads
# the default configuration runs against other settings. launchctl is a stand-in; nothing is loaded.
mkdir -p "$tmp/bin"; printf '#!/bin/bash\n[ "$1" != print ]\n' > "$tmp/bin/launchctl"; chmod +x "$tmp/bin/launchctl"
( export PATH="$tmp/bin:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/la"; cli clean schedule on --min-free 40 >/dev/null 2>&1 )
plist="$tmp/la/com.deploycenter.clean.plist"
expect "schedule on: PATH goes into the job" "$(grep -c '<key>PATH</key><string>[^<]*'"$tmp/bin" "$plist")" 1
expect "schedule on: DEPLOYS_CONFIG goes along" "$(grep -c "<key>DEPLOYS_CONFIG</key><string>$DEPLOYS_CONFIG</string>" "$plist")" 1
expect "schedule on: 04:30, with the minimum" "$(grep -c '<key>Hour</key><integer>4</integer><key>Minute</key><integer>30</integer>' "$plist") $(DEPLOYS_LAUNCH_DIR="$tmp/la" cli clean schedule status --json | jq -c '[.on, .minFreeGB]')" '1 [true,40]'

# --confirmed: only what the person saw goes, never more (a worktree merged since, a folder that is new).
git init -q --bare -b main "$tmp/origin2.git"
git clone -q "$tmp/origin2.git" "$tmp/root2/app" 2>/dev/null
printf 'node_modules/\n' > "$tmp/root2/app/.gitignore"; git -C "$tmp/root2/app" add -A; git -C "$tmp/root2/app" commit -qm init
git -C "$tmp/root2/app" push -q origin main 2>/dev/null
for w in since other; do git -C "$tmp/root2/app" worktree add -q -b "$w" "$tmp/root2/app-$w" main; mkdir -p "$tmp/root2/app-$w/node_modules"; old "$tmp/root2/app-$w"; done
printf '' | cli clean --root "$tmp/root2" --worktrees --yes --confirmed >/dev/null 2>&1
expect "--confirmed with nothing: nothing goes" "$(ls -d "$tmp"/root2/app-*/node_modules | wc -l | tr -d ' ')" 2
since="$(git -C "$tmp/root2/app-since" rev-parse --show-toplevel)"
out="$(printf 'build\t%s\tnode_modules\n' "$since" | cli clean --root "$tmp/root2" --worktrees --yes --json --confirmed)"
expect "--confirmed build output of a merged worktree: the worktree stays" "$([ -d "$since" ] && echo there)" there
expect "--confirmed: its build output goes" "$([ -d "$since/node_modules" ] && echo there || echo gone)" gone
expect "--confirmed: what was not listed stays" "$([ -d "$tmp/root2/app-other/node_modules" ] && echo there)" there
expect "--confirmed: the report names only that" "$(echo "$out" | jq -c '[.items[]|[.kind,.what]]')" '[["build","node_modules"]]'
printf 'worktree\t%s\tsince\n' "$since" | cli clean --root "$tmp/root2" --worktrees --yes --confirmed >/dev/null 2>&1
expect "--confirmed worktree: it goes" "$([ -d "$since" ] && echo there || echo gone)" gone

echo; [ "$fails" = 0 ] && echo "All clean tests passed." || { echo "$fails failed."; exit 1; }
