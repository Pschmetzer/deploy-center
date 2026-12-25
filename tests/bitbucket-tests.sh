#!/bin/bash
# lib/bitbucket.sh: what waits, open pull requests, details, CI and risk of a Bitbucket repo.
# No network: a stand-in curl answers from the files written below. Made-up names only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fx/bb" "$tmp/out" "$tmp/config"
cp tests/lib/fake-curl.sh "$tmp/bin/curl"
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" FIXTURES="$tmp/fx" CALLS="$tmp/calls" CONFIG_DIR="$tmp/config" BITBUCKET_TOKEN=fixture-token
: > "$CALLS"
echo api.bitbucket.org > "$tmp/fx/bb/HOST"
fx() {  # fx <path> <body> [<status>]
  local k; k="$(printf '%s' "2.0/repositories/example/alpha$1" | sed 's/[^A-Za-z0-9.-]/_/g; s/_*$//')"
  printf '%s\n%s\n' "$2" "${3:-200}" > "$tmp/fx/bb/GET_$k.json"
}
new=1111111111111111111111111111111111111111; old=2222222222222222222222222222222222222222; live=3333333333333333333333333333333333333333
c() { printf '{"hash":"%s","date":"%s","message":"%s","author":{"raw":"%s"},"parents":[{"hash":"%s"}],"links":{"html":{"href":"https://bitbucket.org/example/alpha/commits/%s"}}}' "$1" "$2" "$3" "$4" "$5" "$1"; }
two="{\"values\":[$(c $new 2026-12-02T10:00:00+00:00 'Bump lodash' 'renovate[bot] <bot@example.com>' $old),$(c $old 2026-12-01T10:00:00+00:00 'Merged in f (pull request #7)' 'Sam Example <sam@example.com>' $live)]}"
fx "/commits?include=main&pagelen=1" "{\"values\":[$(c $new 2026-12-02T10:00:00+00:00 'Bump lodash' 'x <x@example.com>' $old)]}"
fx "/commits?include=$live&pagelen=1" "{\"values\":[$(c $live 2026-11-30T10:00:00+00:00 'Live' 'x <x@example.com>' 4)]}"
fx "/commits?include=main&exclude=$live&pagelen=100" "$two"
fx "/commits?include=$live&exclude=main&pagelen=100" '{"values":[]}'
fx "/diffstat/$new..$live?pagelen=500" '{"values":[{"new":{"path":"db/migrations/1.sql"},"lines_added":3,"lines_removed":0}]}'
fx "/pullrequests?state=OPEN&pagelen=50" '{"values":[{"id":8,"title":"Draft","draft":true,"author":{"display_name":"Sam Example"},"links":{"html":{"href":"https://bitbucket.org/example/alpha/pull-requests/8"}}},{"id":9,"title":"Deps","draft":false,"author":{"display_name":"dependabot"},"links":{"html":{"href":"https://bitbucket.org/example/alpha/pull-requests/9"}}}]}'
fx "/commit/$new/statuses?pagelen=100" '{"values":[{"state":"SUCCESSFUL"},{"state":"FAILED"}]}'
fx "" '{"mainbranch":{"name":"main"}}'

table() { cat; }
par_fn() { :; }
head_why() { echo "the repo or branch is not on $2, or this login cannot see it"; }
# shellcheck source=../lib/risk.sh
. ./lib/risk.sh
# shellcheck source=../lib/githost.sh
. ./lib/githost.sh
repo=bitbucket.org/example/alpha

expect "githost_of" "$(githost_of "$repo"):$(githost_of https://bitbucket.org/example/alpha.git):$(githost_of bitbucket.org/a/b/c)" bitbucket:bitbucket:unknown
githost_head_of "$repo" main "$tmp/out"
expect "head: sha and time of the branch" "$(cat "$tmp"/out/*main.json | jq -r '"\(.value.sha) \(.value.at)"')" "$new 1796205600"
rm "$tmp"/out/*; githost_pending_of "$repo" "$live" main "$tmp/out"
rec="$(cat "$tmp"/out/*.json)"
expect "pending: commits, status, pull requests" "$(jq -c '.value | [.commits, .status, .behindBy, .prs]' <<<"$rec")" '[2,"ahead",0,1]'
expect "pending: authors without bots" "$(jq -c .value.authors <<<"$rec")" '["Sam Example"]'
expect "pending: waiting since the oldest" "$(jq -r .value.oldestAt <<<"$rec")" 1796119200
expect "pending: a migration is a risk" "$(jq -r '.value.risk.level' <<<"$rec")" "$(jq -nr "$RISK_DEF"'{files:[{filename:"db/migrations/1.sql",additions:3,deletions:0}]} | risk.level')"
rm "$tmp"/out/*; githost_open_prs_of "$repo" "$tmp/out"
expect "open pull requests: all, drafts, bots" "$(cat "$tmp"/out/*.json | jq -c '.value | [.all, .drafts, .bots]')" '[2,1,1]'
d="$(bitbucket_details "$repo" "$live" main)"
expect "details" "$(jq -c '[(.commits | length), .files, .checks.failed, (.open | length), .compareError]' <<<"$d")" '[2,1,1,2,null]'
expect "ci: a failed status is red" "$(bitbucket_ci_of "$repo" main | jq -r .state)" red
expect "default branch" "$(bitbucket_default_branch "$repo")" main
expect "a next page elsewhere is not asked" "$(bitbucket_get https://evil.example.com/2.0/x 2>/dev/null; echo $?)" 1
rm "$tmp"/out/* 2>/dev/null
githost_head_of bitbucket.org/example/gone main "$tmp/out"
expect "a repo that cannot be read says why" "$(cat "$tmp"/out/*.json | jq -r '.value.error | test("not on Bitbucket")')" true
case "$(cat "$CALLS")" in *fixture-token*) fail "the token is never an argument" "in the calls" ;; *) ok "the token is never an argument" ;; esac

echo
[ "$fails" = 0 ] && echo "All Bitbucket tests passed." || { echo "$fails failed."; exit 1; }
