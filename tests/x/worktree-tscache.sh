#!/bin/bash
# worktree-deps: *.tsbuildinfo of the main checkout for a new worktree (only noEmit, same config, near commit).
. "$(dirname "$0")/lib.sh"
set +e
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com DEPLOYS_WTDEPS_OS=Darwin
r="$tmp/app"; git init -q -b main "$r"; printf '*.tsbuildinfo\nnode_modules/\n' > "$r/.gitignore"
echo '{}' > "$r/package-lock.json"; echo '{"compilerOptions":{"noEmit": true}}' > "$r/tsconfig.json"; echo '{"compilerOptions":{"outDir":"d"}}' > "$r/tsconfig.build.json"
git -C "$r" add -A; git -C "$r" commit -qm init; echo cache > "$r/tsconfig.tsbuildinfo"; echo cache > "$r/tsconfig.build.tsbuildinfo"
git -C "$r" worktree add -q -b w "$tmp/wt"
: > "$tmp/probe.src"; cp -c "$tmp/probe.src" "$tmp/probe" 2>/dev/null || { echo "skip: no APFS clones here"; exit 0; }
cli worktree-deps "$tmp/wt" >/dev/null 2>&1
expect "noEmit cache cloned" "$(cat "$tmp/wt/tsconfig.tsbuildinfo" 2>/dev/null)" cache
expect "emitting config: not cloned" "$([ -e "$tmp/wt/tsconfig.build.tsbuildinfo" ] && echo yes || echo no)" no
rm "$tmp/wt/tsconfig.tsbuildinfo"; echo '{"compilerOptions":{"noEmit": true,"strict":true}}' > "$tmp/wt/tsconfig.json"
cli worktree-deps "$tmp/wt" >/dev/null 2>&1
expect "other tsconfig: not cloned" "$([ -e "$tmp/wt/tsconfig.tsbuildinfo" ] && echo yes || echo no)" no
exit "$fails"
