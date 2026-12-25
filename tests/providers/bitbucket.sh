#!/bin/bash
# Tests for lib/bitbucket.sh: head, comparison, pull requests, details, CI, and where the key goes.
# No network: curl and sleep are stand-ins. Run: bash tests/providers/bitbucket.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config" "$tmp/out"
export CALLS="$tmp/calls.log" STDIN_LOG="$tmp/stdin.log" CONFIG_DIR="$tmp/config"
# curl: the URL is the last argument; the -K - config on stdin goes to STDIN_LOG.
# FAIL_CODE=<n> answers every call with that status.
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
cat >> "$STDIN_LOG"
url="${@: -1}"; echo "$*" >> "$CALLS"
[ -z "${FAIL_CODE:-}" ] || { printf '{"error":{"message":"no"}}\n%s' "$FAIL_CODE"; exit 0; }
p="${url#https://api.bitbucket.org/2.0/repositories/acme/app}"
say() { printf '%s\n200' "$1"; }
c() { printf '{"hash":"%s","date":"%s","message":"%s","parents":[{"hash":"%s"}],"author":{"raw":"%s <a@example.com>"}}' "$@"; }
case "$p" in
  /refs/branches/main) say "{\"name\":\"main\",\"target\":$(c head1 2026-03-03T10:00:00.000000+00:00 'Merged in feature (pull request #7)' mid1 Ann)}" ;;
  /commit/live1) say "$(c live1 2026-03-01T10:00:00+00:00 old base0 Ann)" ;;
  "/commits?include=head1&exclude=live1&pagelen=100")
    say "{\"values\":[$(c head1 2026-03-03T10:00:00+00:00 'Merged in feature (pull request #7)' mid1 Ann)],\"next\":\"https://api.bitbucket.org/2.0/repositories/acme/app/commits?page=2\"}" ;;
  "/commits?page=2") say "{\"values\":[$(c mid1 2026-03-02T10:00:00+00:00 'bump deps' live1 'renovate[bot]')]}" ;;
  "/commits?include=live1&exclude=head1&pagelen=100") say '{"values":[]}' ;;
  "/diffstat/head1..live1?pagelen=100") say '{"values":[{"lines_added":3,"lines_removed":1,"new":{"path":"db/migrations/1.sql"}},{"lines_added":0,"lines_removed":2,"new":null,"old":{"path":"a.txt"}}]}' ;;
  "/pullrequests?state=OPEN&pagelen=50"|"/pullrequests?state=OPEN&sort=-updated_on&pagelen=50")
    say '{"values":[{"id":9,"title":"Draft","draft":true,"author":{"nickname":"ann"},"updated_on":"2026-03-03T10:00:00+00:00","links":{"html":{"href":"https://bitbucket.org/acme/app/pull-requests/9"}}},{"id":8,"title":"Deps","draft":false,"author":{"nickname":"renovate-bot"},"links":{"html":{"href":"x"}}}]}' ;;
  "/commit/head1/statuses?pagelen=100") say "{\"values\":[{\"state\":\"SUCCESSFUL\"},{\"state\":\"${STATUS2:-INPROGRESS}\"}]}" ;;
  "") say '{"mainbranch":{"name":"trunk"}}' ;;
  *) printf '{"error":{"message":"Not found"}}\n404' ;;
esac
CURL
printf '#!/bin/bash\n:\n' > "$tmp/bin/sleep"
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
unset BITBUCKET_TOKEN BITBUCKET_EMAIL
par_fn() { :; }   # deploys has it; alone it is not needed
# shellcheck source=../../lib/githost.sh
. ./lib/githost.sh
# shellcheck source=../../lib/risk.sh
. ./lib/risk.sh
reset() { : > "$CALLS"; : > "$STDIN_LOG"; }
R=bitbucket.org/acme/app
val() { jq -c "$2" "$tmp/out/$(githost_cache_name "$1").json" 2>/dev/null; }

expect "a bitbucket.org slug" "$(githost_of "$R"):$(githost_of git@bitbucket.org:acme/app.git)" "bitbucket:bitbucket"
expect "three parts are no Bitbucket repo" "$(githost_of bitbucket.org/a/b/c)" "unknown"

reset; githost_head_of "$R" main "$tmp/out"
expect "head of a branch" "$(val "$R@main" '.value|[.sha,.at,.msg]')" '["head1",1772532000,"Merged in feature (pull request #7)"]'
expect "a public repo is asked without a key" "$(cat "$STDIN_LOG")" ""
githost_head_of "$R" nope "$tmp/out"
expect "a missing branch leaves no sha" "$(val "$R@nope" '.value.sha')" ""

reset; githost_pending_of "$R" live1 main "$tmp/out"
expect "waiting commits, both pages, ahead" "$(val "$R@live1@main" '.value|[.commits,.status,.behindBy,.prs,.authors]')" '[2,"ahead",0,1,["Ann"]]'
expect "waiting since the oldest first-parent commit" "$(val "$R@live1@main" '.value.oldestAt')" "1772445600"
expect "the diff is read newest first" "$(grep -c 'diffstat/head1..live1' "$CALLS")" "1"
githost_pending_of "$R" gone main "$tmp/out"
expect "a live commit that is gone: rewritten" "$(val "$R@gone@main" '.value')" '{"rewritten":true}'

githost_open_prs_of "$R" "$tmp/out"
expect "open pull requests" "$(val "$R" '.value')" '{"all":2,"partial":false,"drafts":1,"bots":1}'

d="$(bitbucket_details "$R" live1 main)"
expect "details: commits, files, checks" "$(jq -c '[(.commits|length), .commits[0].pr, .files, .additions, .deletions, .checks.running, .compareError]' <<<"$d")" '[2,7,2,3,3,1,null]'
expect "details: the migration is named" "$(jq -c .risky <<<"$d")" '["db/migrations/1.sql"]'
expect "details: compare link" "$(jq -r .compareUrl <<<"$d")" "https://bitbucket.org/acme/app/branches/compare/head1%0Dlive1"

expect "ci: still running" "$(bitbucket_ci_of "$R" main | jq -r .state)" "pending"
expect "ci: a failed status is red" "$(STATUS2=FAILED bitbucket_ci_of "$R" main | jq -r .state)" "red"
expect "default branch" "$(bitbucket_default_branch "$R")" "trunk"

reset; BITBUCKET_TOKEN=tok-abc bitbucket_api user >/dev/null 2>&1
expect "an access token goes as Bearer on stdin" "$(cat "$STDIN_LOG"):$(grep -c tok-abc "$CALLS")" 'header = "Authorization: Bearer tok-abc":0'
reset; BITBUCKET_TOKEN=tok-abc BITBUCKET_EMAIL=me@example.com bitbucket_api user >/dev/null 2>&1
expect "with an email: Basic" "$(cat "$STDIN_LOG")" 'user = "me@example.com:tok-abc"'
reset; BITBUCKET_TOKEN=tok-abc bitbucket_api https://evil.example/x >/dev/null 2>&1; rc=$?
expect "another address is never asked" "$rc:$(wc -l < "$CALLS" | tr -d ' ')" "1:0"
reset; FAIL_CODE=429 bitbucket_api user >/dev/null 2>"$tmp/err"; rc=$?
expect "a 429 is asked three times, then said" "$rc:$(wc -l < "$CALLS" | tr -d ' '):$(grep -c 'HTTP 429' "$tmp/err")" "1:3:1"

[ "$fails" = 0 ] && echo "bitbucket: ok" || echo "bitbucket: $fails failed"
[ "$fails" = 0 ]
