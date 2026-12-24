#!/bin/bash
# Tests for `deploys repos` (lib/repos.sh): made-up repos and one bare origin in a temp folder, gh faked. No network.
# Run: tests/repos-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_REPOS_NO_LSOF=1 DEPLOYS_STRANDED_NO_AGENTS=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_GLOBAL="$tmp/gitconfig"; printf '[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/root" "$tmp/bin"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
printf '{"roots":["%s"]}' "$tmp/root" > "$DEPLOYS_CONFIG/repos.json"
# gh: one merged pull request, for branch "pr-done", whose head is the commit in $tmp/pr-head.
cat > "$tmp/bin/gh" <<EOF
#!/bin/bash
[ -f "$tmp/pr-head" ] && printf 'pr-done\t%s\n' "\$(cat "$tmp/pr-head")"
exit 0
EOF
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
cli() { env DEPLOYS_JOURNAL="$tmp/journal.jsonl" bash ./deploys "$@"; }
old() { find "$1" "$(git -C "$1" rev-parse --absolute-git-dir)" -maxdepth 3 -exec touch -t 202001010000 {} + 2>/dev/null; }
g() { git -C "$@"; }

# origin with main, a seed clone that pushes
git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/seed" 2>/dev/null
printf '.env\nnode_modules/\n' > "$tmp/seed/.gitignore"; echo a > "$tmp/seed/a.txt"
g "$tmp/seed" add -A; g "$tmp/seed" commit -qm init; g "$tmp/seed" push -q origin main 2>/dev/null
push() { echo "$1" > "$tmp/seed/$1"; g "$tmp/seed" add -A; g "$tmp/seed" commit -qm "$1"; g "$tmp/seed" push -q origin main 2>/dev/null; }
clone() { git clone -q "$tmp/origin.git" "$tmp/root/$1" 2>/dev/null; }

clone behind                                          # clean main, behind: fast-forward
clone squash; g "$tmp/root/squash" switch -qc feat    # a branch whose change went in as a squash
echo s > "$tmp/root/squash/s.txt"; g "$tmp/root/squash" add -A; g "$tmp/root/squash" commit -qm s
cp "$tmp/root/squash/s.txt" "$tmp/seed/s.txt"; g "$tmp/seed" add -A; g "$tmp/seed" commit -qm "squash s"; g "$tmp/seed" push -q origin main 2>/dev/null
clone open; g "$tmp/root/open" switch -qc wip         # a branch with work of its own
echo w > "$tmp/root/open/w.txt"; g "$tmp/root/open" add -A; g "$tmp/root/open" commit -qm w
clone dirty; g "$tmp/root/dirty" switch -qc d         # uncommitted change
echo x >> "$tmp/root/dirty/a.txt"
clone untracked; echo u > "$tmp/root/untracked/new.txt"
clone conflict; g "$tmp/root/conflict" switch -qc c   # a merge stopped on a conflict
echo c1 > "$tmp/root/conflict/a.txt"; g "$tmp/root/conflict" commit -qam c1
g "$tmp/root/conflict" switch -q main; echo c2 > "$tmp/root/conflict/a.txt"; g "$tmp/root/conflict" commit -qam c2
g "$tmp/root/conflict" switch -q c; g "$tmp/root/conflict" merge -q main >/dev/null 2>&1
clone ahead; echo m > "$tmp/root/ahead/m.txt"; g "$tmp/root/ahead" add -A; g "$tmp/root/ahead" commit -qm m   # local main ahead
clone prdone; g "$tmp/root/prdone" switch -qc pr-done # gh says merged, head matches
echo p > "$tmp/root/prdone/p.txt"; g "$tmp/root/prdone" add -A; g "$tmp/root/prdone" commit -qm p
g "$tmp/root/prdone" rev-parse HEAD > "$tmp/pr-head"
clone prmoved; g "$tmp/root/prmoved" switch -qc pr-done   # gh's head is another commit: stays
echo q > "$tmp/root/prmoved/q.txt"; g "$tmp/root/prmoved" add -A; g "$tmp/root/prmoved" commit -qm q
clone mainahead; g "$tmp/root/mainahead" switch -qc feat2       # branch merged, but local main has own commits
echo o > "$tmp/root/mainahead/o.txt"; g "$tmp/root/mainahead" switch -q main; g "$tmp/root/mainahead" add -A; g "$tmp/root/mainahead" commit -qm own
g "$tmp/root/mainahead" switch -q feat2
echo z > "$tmp/root/mainahead/z.txt"; g "$tmp/root/mainahead" add -A; g "$tmp/root/mainahead" commit -qm z; g "$tmp/root/mainahead" revert --no-edit HEAD >/dev/null
clone envfile; echo secret > "$tmp/root/envfile/.env"; echo n > "$tmp/root/envfile/.env.local"; echo .env.local >> "$tmp/root/envfile/.git/info/exclude"           # an ignored .env that the new main tracks
clone hooked; mkdir -p "$tmp/root/hooked/.git/hooks"; printf '#!/bin/sh\ntouch "%s"\n' "$tmp/hook-ran" > "$tmp/root/hooked/.git/hooks/post-merge"; chmod +x "$tmp/root/hooked/.git/hooks/post-merge"
clone offline
clone fresh; g "$tmp/root/fresh" switch -qc tmp origin/main; g "$tmp/root/fresh" branch -m new   # a new branch without a commit, renamed
g "$tmp/seed" push -q origin main:refs/heads/rb 2>/dev/null    # a checkout of origin's merged branch is not new
clone remoteco; g "$tmp/root/remoteco" switch -q rb
mkdir -p "$HOME/.claude/sessions"                              # two done branches, a running session in or beside them
for r in insession wtsession; do
  clone "$r"; g "$tmp/root/$r" switch -qc done-b
  echo t > "$tmp/root/$r/t.txt"; g "$tmp/root/$r" add -A; g "$tmp/root/$r" commit -qm t; g "$tmp/root/$r" revert --no-edit HEAD >/dev/null
done
printf '{"pid":%s,"cwd":"%s"}' "$$" "$(cd "$tmp/root/insession" && pwd -P)" > "$HOME/.claude/sessions/1.json"
printf '{"pid":%s,"cwd":"%s/.claude/worktrees/w"}' "$$" "$(cd "$tmp/root/wtsession" && pwd -P)" > "$HOME/.claude/sessions/2.json"
# worktrees of "behind": one merged and clean (goes), one with a change (stays), one fresh (stays)
g "$tmp/root/behind" worktree add -q -b wt-done "$tmp/wt-done" origin/main 2>/dev/null
g "$tmp/root/behind" worktree add -q -b wt-dirty "$tmp/wt-dirty" origin/main 2>/dev/null; echo y >> "$tmp/wt-dirty/a.txt"
g "$tmp/root/behind" worktree add -q -b wt-fresh "$tmp/wt-fresh" origin/main 2>/dev/null
old "$tmp/wt-done"; old "$tmp/wt-dirty"
for r in "$tmp"/root/*; do old "$r"; done

# gone: a pushed branch, deleted on origin later, whose line main changes too (no squash match, no pull request)
clone gone; g "$tmp/root/gone" switch -qc gone-b; echo mine > "$tmp/root/gone/a.txt"; g "$tmp/root/gone" commit -qam mine
g "$tmp/root/gone" push -q -u origin gone-b 2>/dev/null
# a worktree of the conflicted checkout that would otherwise go: the whole checkout is hands off
g "$tmp/root/conflict" worktree add -q -b wt-conf "$tmp/wt-conf" origin/main 2>/dev/null; old "$tmp/wt-conf"
for r in "$tmp"/root/*; do old "$r"; done

# origin moves on; the .env becomes tracked upstream (git add -f)
push later1; push later2
echo committed > "$tmp/seed/.env"; g "$tmp/seed" add -f .env; g "$tmp/seed" commit -qm env; g "$tmp/seed" push -q origin main 2>/dev/null
g "$tmp/root/envfile" fetch -q; old "$tmp/root/envfile"
g "$tmp/root/offline" remote set-url origin "$tmp/nowhere.git"
echo theirs > "$tmp/seed/a.txt"; g "$tmp/seed" commit -qam theirs; g "$tmp/seed" push -q origin main 2>/dev/null
git --git-dir="$tmp/origin.git" branch -q -D gone-b

st() { jq -r --arg n "$1" '.repos[] | select(.name==$n) | .state' "$tmp/out.json"; }

# status: a report only
cli repos status --json > "$tmp/out.json" 2>"$tmp/err" || fail "status runs" "$(cat "$tmp/err")"
expect "status: behind main would fast-forward" "$(st behind)" "behind"
expect "status: squash-merged branch would switch" "$(st squash)" "merged"
expect "status: nothing changed" "$(g "$tmp/root/squash" branch --show-current):$(g "$tmp/root/behind" rev-list --count HEAD..origin/main)" "feat:5"
expect "status: gone and fully pushed would switch" "$(st gone)" "merged"
expect "status: worktree not removed" "$([ -d "$tmp/wt-done" ] && echo there)" "there"
cli repos sync --json > "$tmp/out.json" 2>/dev/null
expect "gone: still seen after a second look (status does not prune)" "$(st gone)" "merged"
mkdir -p "$DEPLOYS_CONFIG/locks/repos.lock"
expect "a run while another holds the lock: the last result, busy" "$(cli repos sync --yes --json 2>/dev/null | jq -r '.busy')" "true"
rmdir "$DEPLOYS_CONFIG/locks/repos.lock"
expect "sync without --yes changes nothing" "$(jq -r .applied "$tmp/out.json"):$(g "$tmp/root/squash" branch --show-current)" "false:feat"

# sync --yes
cli repos sync --yes --json > "$tmp/out.json" 2>"$tmp/err" || fail "sync runs" "$(cat "$tmp/err")"
expect "behind: fast-forwarded" "$(st behind):$(g "$tmp/root/behind" rev-list --count HEAD..origin/main)" "updated:0"
expect "squash: on main, branch deleted" "$(st squash):$(g "$tmp/root/squash" branch --show-current):$(g "$tmp/root/squash" branch --list feat | wc -l | tr -d ' ')" "switched:main:0"
expect "squash: the old commit is in the note" "$(jq -r '.repos[]|select(.name=="squash")|.note' "$tmp/out.json" | grep -c 'git branch feat')" "1"
expect "open branch: untouched" "$(st open):$(g "$tmp/root/open" branch --show-current)" "unmerged:wip"
expect "dirty: untouched" "$(st dirty):$(g "$tmp/root/dirty" branch --show-current):$(g "$tmp/root/dirty" status --porcelain | wc -l | tr -d ' ')" "needs-hand:d:1"
expect "untracked file: untouched" "$(st untracked):$(g "$tmp/root/untracked" rev-list --count HEAD..origin/main)" "needs-hand:4"
expect "merge conflict: untouched" "$(st conflict):$([ -f "$tmp/root/conflict/.git/MERGE_HEAD" ] && echo merging)" "needs-hand:merging"
expect "local main ahead: diverged, untouched" "$(st ahead):$(g "$tmp/root/ahead" rev-list --count origin/main..HEAD)" "diverged:1"
expect "gh merged, same head: switched" "$(st prdone):$(g "$tmp/root/prdone" branch --show-current)" "switched:main"
expect "gh merged, other head: stays" "$(st prmoved):$(g "$tmp/root/prmoved" branch --show-current)" "unmerged:pr-done"
expect "local main with own commits: not switched" "$(st mainahead):$(g "$tmp/root/mainahead" branch --show-current)" "needs-hand:feat2"
expect "ignored .env tracked upstream: not overwritten" "$(st envfile):$(cat "$tmp/root/envfile/.env")" "needs-hand:secret"
expect "hooks do not run" "$(st hooked):$([ -e "$tmp/hook-ran" ] && echo ran || echo no)" "updated:no"
expect "failed fetch: nothing done" "$(st offline):$(g "$tmp/root/offline" rev-list --count HEAD..origin/main)" "error:0"
expect "worktrees: merged clean one removed, dirty and fresh kept" "$([ -d "$tmp/wt-done" ] && echo y || echo n)$([ -d "$tmp/wt-dirty" ] && echo y)$([ -d "$tmp/wt-fresh" ] && echo y)" "nyy"
expect "worktree branch deleted" "$(g "$tmp/root/behind" branch --list wt-done | wc -l | tr -d ' ')" "0"
expect "gone: back on main, the branch kept" "$(st gone):$(g "$tmp/root/gone" branch --show-current):$(g "$tmp/root/gone" branch --list gone-b | wc -l | tr -d ' ')" "switched:main:1"
expect "conflicted checkout: its worktree is left too" "$([ -d "$tmp/wt-conf" ] && echo there):$(g "$tmp/root/conflict" branch --list wt-conf | wc -l | tr -d ' ')" "there:1"
expect "every repo has a row" "$(jq -r '.summary.repos' "$tmp/out.json")" "$(ls -d "$tmp"/root/*/.git | wc -l | tr -d ' ')"
expect "summary counts" "$(jq -r '.summary | "\(.updated)/\(.worktrees)"' "$tmp/out.json")" "7/1"
expect "last: the same result, no git" "$(cli repos last --json | jq -r .ranAt)" "$(jq -r .ranAt "$tmp/out.json")"
expect "journal has the upkeep line" "$(grep -c 'Repo upkeep' "$tmp/journal.jsonl")" "1"
expect "text output" "$(cli repos status --no-fetch | tail -n 1 | grep -c 'need you')" "1"

br() { g "$tmp/root/$1" branch --show-current; }
expect "a new branch without a commit: stays" "$(st fresh):$(br fresh)" "unmerged:new"
expect "origin's merged branch checked out: switched" "$(st remoteco):$(br remoteco)" "switched:main"
expect "a session in the checkout: the switch waits" "$(st insession):$(br insession)" "merged:done-b"
expect "a session in its .claude/worktrees: no obstacle" "$(st wtsession):$(br wtsession)" "switched:main"

# a second run changes nothing more
cli repos sync --yes --json > "$tmp/out.json" 2>/dev/null
expect "second run: up to date" "$(st behind):$(st squash):$(st gone)" "current:current:current"

# schedule writes a background job that also runs at login (no real launchd: a stand-in and a test folder, also on Linux)
plist="$tmp/la/com.deploycenter.repos.plist"
mkdir -p "$tmp/lbin"; printf '#!/bin/sh\ncase "$1" in print) exit 1;; esac\nexit 0\n' > "$tmp/lbin/launchctl"; chmod +x "$tmp/lbin/launchctl"
( export DEPLOYS_LAUNCH_DIR="$tmp/la" PATH="$tmp/lbin:$PATH"; cli repos schedule on >/dev/null 2>&1 || true )
expect "schedule: the job file is written" "$([ -f "$plist" ] && echo yes || echo no)" yes
expect "schedule: RunAtLoad, 30 minutes, sync --yes" "$(grep -c RunAtLoad "$plist" 2>/dev/null):$(grep -c '<integer>1800</integer>' "$plist" 2>/dev/null):$(grep -c '<string>--yes</string>' "$plist" 2>/dev/null)" "1:1:1"

# unpushed: branches with commits on no remote (read-only)
out="$(cli repos unpushed --json)"
expect "unpushed: the branch with work of its own" "$(echo "$out" | jq -r '.branches[] | select(.name=="open") | "\(.branch):\(.commits)"')" "wip:1"
expect "unpushed: nothing for a repo that is all on origin" "$(echo "$out" | jq -r '[.branches[] | select(.name=="behind")] | length')" "0"
expect "unpushed: text" "$(cli repos unpushed | tail -n 1 | grep -c 'only on this computer')" "1"

d="$(echo "$out" | jq -r '.branches[] | select(.name=="open") | .path')"
( cd "$d" && echo keep > stashed-file && git add stashed-file && git -c user.name=t -c user.email=t@example.com stash push -q && git worktree add -q --detach "$tmp/det" HEAD \
  && cd "$tmp/det" && git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m loose )
out="$(cli repos unpushed --json)"
expect "unpushed: a stash is work only here" "$(echo "$out" | jq -r '[.branches[] | select(.name=="open" and .branch=="(stash)")][0].commits')" "1"
expect "unpushed: a commit on a detached checkout too" "$(echo "$out" | jq -r '[.branches[] | select(.branch=="(detached)")][0].commits')" "1"
( cd "$d" && git stash drop -q && git worktree remove --force "$tmp/det" )

# --only and --name narrow the report; a run over one repo is not "the last result"
before="$(cli repos last --json)"
expect "--name: that repo only" "$(cli repos status --no-fetch --name open --json | jq -r '[.repos[].name] | join(",")')" "open"
expect "--name: the last result stays" "$(cli repos last --json)" "$before"
expect "--name: unknown is an error" "$(cli repos status --name nope 2>&1 | grep -c 'No repo named nope')" "1"
expect "--only needs-hand: only those that need you" "$(cli repos status --no-fetch --only needs-hand --json | jq '[.repos[] | select(.needsHand | not)] | length')" "0"
expect "--only: an unknown state is refused" "$(cli repos status --only nonsense 2>&1 | grep -c -- '--only takes a state')" "1"

# skip patterns and "depth"
mkdir -p "$tmp/deep/org"; git clone -q "$tmp/origin.git" "$tmp/deep/org/nested" 2>/dev/null
git clone -q "$tmp/origin.git" "$tmp/deep/archive-old" 2>/dev/null; git clone -q "$tmp/origin.git" "$tmp/deep/tab	name" 2>/dev/null
printf '{"roots":["%s"],"depth":2,"skip":["archive-*"]}' "$tmp/deep" > "$DEPLOYS_CONFIG/repos.json"
out="$(cli repos status --no-fetch --json)"
expect "depth 2 finds the nested repo, the pattern skips the archive, a tab in a name stays in its field" \
  "$(echo "$out" | jq -r '[.repos[] | "\(.name)=\(.state)"] | sort | join("|")')" "$(printf 'nested=current|tab\tname=current')"
printf '{"roots":["%s"]}' "$tmp/root" > "$DEPLOYS_CONFIG/repos.json"

# a merged pull request older than the newest 200 is asked for by its branch
mkdir -p "$tmp/gh200"; cat > "$tmp/gh200/gh" <<'GH'
#!/bin/bash
case "$*" in
  *"--head old-b"*) echo abc123 ;;
  *"--head "*) ;;
  *) for ((i = 0; i < 200; i++)); do printf 'b%s\tsha%s\n' "$i" "$i"; done ;;
esac
GH
chmod +x "$tmp/gh200/gh"
(
  export PATH="$tmp/gh200:$PATH"; . ./lib/repos.sh; REPOS_PR_CACHE="$(mktemp -d)"
  expect "merged: beyond the newest 200, by branch and commit" "$(repos_pr_merged "$tmp" old-b abc123 && echo yes)$(repos_pr_merged "$tmp" old-b other || echo no)" "yesno"
  for i in $(seq 1 30); do repos_pr_merged "$tmp" "x$i" y; done
  expect "merged: at most 20 such questions per repo" "$(grep -c . "$REPOS_PR_CACHE/asked")" "20"
  rm -rf "$REPOS_PR_CACHE"; exit "$fails"
); fails=$?

[ -n "${KEEP:-}" ] && { cp -R "$tmp" "$KEEP"; }
echo; [ "$fails" = 0 ] && echo "repos: all passed" || echo "repos: $fails failed"
exit "$fails"
