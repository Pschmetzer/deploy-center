#!/bin/bash
# deploys check reads GitHub and GitLab repos (lib/githost.sh): which names it takes, how it clones, where the token goes.
# Made-up repos; git and gh are fakes, no network.
. "$(dirname "$0")/lib.sh"
set +e
par_fn() { :; }
. ./lib/githost.sh
with_timeout() { shift; "$@"; }
for r in acme/web gitlab.com/acme/team/web; do githost_checkable "$r"; expect "readable: $r" "$?" "0"; done
for r in acme web/ a/b/c codeberg.org/acme/web -x/y acme/../web "gitlab.com/acme/we b" 'gitlab.com/a/$(id)'; do githost_checkable "$r"; expect "refused: $r" "$?" "1"; done

git() { echo "git $*" >> "$tmp/calls"; [ -z "${GIT_FAIL:-}" ]; }
gh() { echo "gh $*" >> "$tmp/calls"; [ -z "${GH_FAIL:-}" ]; }
githost_clone acme/web "$tmp/c"; expect "GitHub: gh clones" "$(cat "$tmp/calls")" "gh repo clone acme/web $tmp/c -- -q --filter=blob:none"
: > "$tmp/calls"; GH_FAIL=1 githost_clone acme/web "$tmp/c"
has "GitHub: gh fails, plain git takes over" "$(cat "$tmp/calls")" "git clone -q --filter=blob:none https://github.com/acme/web.git $tmp/c"
: > "$tmp/calls"; githost_clone gitlab.com/acme/team/web "$tmp/c"
expect "GitLab: git only" "$(cat "$tmp/calls")" "git clone -q --filter=blob:none https://gitlab.com/acme/team/web.git $tmp/c"
GIT_FAIL=1 GH_FAIL=1 githost_clone acme/web "$tmp/c"; expect "both fail" "$?" "1"
unset -f git gh

export GITLAB_TOKEN=made-up-token
env_out="$(githost_git_env gitlab.com/acme/web)"
has "token: a header for that host only" "$env_out" "http.https://gitlab.com/.extraHeader"
expect "token: basic auth of oauth2" "$(printf '%s\n' "$env_out" | sed -n 's/.*Basic //p' | base64 -d)" "oauth2:made-up-token"
expect "token: not for GitHub" "$(githost_git_env acme/web)" ""
expect "token: not for another GitLab host" "$(DEPLOYS_GITLAB_HOSTS=git.example.com githost_git_env git.example.com/acme/web)" ""
expect "git reads it from the environment" "$(while IFS= read -r kv; do export "$kv"; done <<<"$env_out"; command git config --get http.https://gitlab.com/.extraHeader | cut -c1-20)" "Authorization: Basic"

cli check start codeberg.org/acme/web >/dev/null 2>"$tmp/e"; expect "check start: an unknown host is refused" "$?" "1"
has "and says which hosts" "$(cat "$tmp/e")" "not a GitHub, GitLab or Bitbucket repo"
cli scan start gitlab.com/acme/web main >/dev/null 2>"$tmp/e"; has "scan stays GitHub only" "$(cat "$tmp/e")" "not a GitHub repo"
[ "$fails" = 0 ] || exit 1
