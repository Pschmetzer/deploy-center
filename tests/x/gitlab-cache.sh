#!/bin/bash
# gitlab_cached (lib/githost.sh): answers are kept like `gh api --cache 5m`, failures are not.
. "$(dirname "$0")/lib.sh"
set +e
run() { ( DEPLOYS_LIB=1 . ./deploys; gitlab_api() { echo x >> "$tmp/calls"; [ -z "${DOWN:-}" ] || { echo "gitlab: HTTP 500" >&2; return 1; }; echo "{\"n\":$(wc -l < "$tmp/calls" | tr -d ' ')}"; }; gitlab_cached gitlab.com "$1" ) 2>/dev/null; }
p='projects/1/repository/compare?from=a&to=main'
expect "first: asked" "$(run "$p" | jq .n)" 1
expect "again: from the cache" "$(run "$p" | jq .n)" 1
expect "another path: asked" "$(run 'projects/1/repository/compare?from=b&to=main' | jq .n)" 2
expect "DEPLOYS_GITLAB_CACHE_SECS=0: asked" "$(DEPLOYS_GITLAB_CACHE_SECS=0 run "$p" | jq .n)" 3
o="$(DOWN=1 run projects/1/merge_requests)"; expect "a failure: exit 1" "$?" 1
expect "a failure is not kept" "$(run projects/1/merge_requests | jq .n)" 5
expect "only this user reads the cache" "$(find "$DEPLOYS_CONFIG/cache/gitlab-api" -type f -perm -0044 | wc -l | tr -d ' ')" 0
[ "$fails" = 0 ] && echo "gitlab-cache: all ok"; exit "$fails"
