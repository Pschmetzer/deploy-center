#!/bin/bash
# deploys hooks install --global (lib/hooks.sh): git's init.templateDir, never a global core.hooksPath.
. "$(dirname "$0")/lib.sh"
set +e
export GIT_CONFIG_NOSYSTEM=1
unset GIT_CONFIG_GLOBAL XDG_CONFIG_HOME
o="$(cli hooks install --global 2>&1)"; rc=$?
expect "without --yes: nothing changes" "$rc:$(git config --global --get init.templateDir)" "1:"
has "without --yes: says what it would do" "$o" "Add --yes"
o="$(cli hooks install --global --yes 2>&1)"; rc=$?
expect "install: done" "$rc" 0
expect "install: init.templateDir is ours" "$(git config --global --get init.templateDir)" "$DEPLOYS_CONFIG/git-template"
git init -q "$tmp/new"
expect "a new repo has the hook" "$([ -x "$tmp/new/.git/hooks/pre-push" ] && [ -x "$tmp/new/.git/hooks/pre-push.deploys" ] && echo yes)" yes
expect "status" "$(cli hooks status --global --json | jq .installed)" true
cli hooks uninstall --global >/dev/null 2>&1
expect "uninstall: our setting is gone" "$(git config --global --get init.templateDir)" ""
git init -q "$tmp/after"
expect "uninstall: new repos have no hook" "$([ -e "$tmp/after/.git/hooks/pre-push" ] && echo there || echo gone)" gone
# a template folder of your own: your hook is kept and put back
mkdir -p "$tmp/mine/hooks"; printf '#!/bin/sh\nexit 0\n' > "$tmp/mine/hooks/pre-push"; chmod +x "$tmp/mine/hooks/pre-push"
git config --global init.templateDir "$tmp/mine"
cli hooks install --global --yes >/dev/null 2>&1
expect "your template: your hook runs first" "$(cat "$tmp/mine/hooks/pre-push.local" | head -2 | tail -1)" "exit 0"
cli hooks uninstall --global >/dev/null 2>&1
expect "your template: your hook is back, your setting stays" "$(sed -n 2p "$tmp/mine/hooks/pre-push"):$(git config --global --get init.templateDir)" "exit 0:$tmp/mine"
# a global core.hooksPath: refused, git would ignore the template
git config --global core.hooksPath "$tmp/shared"
o="$(cli hooks install --global --yes 2>&1)"; rc=$?
expect "global core.hooksPath: refused" "$rc:$([ -e "$tmp/shared" ] && echo made || echo none)" "1:none"
cli hooks install --global "$tmp/new" >/dev/null 2>&1; expect "--global with a folder is refused" "$?" 2
[ "$fails" = 0 ] && echo "hooks-global: all ok"; exit "$fails"
