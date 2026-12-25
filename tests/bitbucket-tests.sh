#!/bin/bash
# lib/bitbucket.sh: branch head, comparison, pull requests and details; curl is a stand-in, no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config" "$tmp/out"
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
cat >> "$CALLS.stdin"; url="${*: -1}"; echo "$url" >> "$CALLS"
r() { printf '%s\n%s' "$1" "${2:-200}"; }
case "$url" in
  *gone*"/commits?"*) r '{}' 404 ;;
  */refs/branches/main) r '{"name":"main","target":{"hash":"bbbbbbbbbbbb","date":"2026-11-02T10:00:00.000000+00:00","message":"Add page (pull request #4)\nmore"}}' ;;
  *"commits?include=main&exclude=aaa"*) r '{"values":[{"hash":"bbbbbbbbbbbb","date":"2026-11-02T10:00:00+00:00","message":"Merged (pull request #4)","author":{"raw":"Sam <sam@example.test>"}},{"hash":"cccccccccccc","date":"2026-11-01T10:00:00+00:00","message":"Fix","author":{"raw":"Sam"}}]}' ;;
  *"commits?include=aaa"*) r '{"values":[]}' ;;
  */diffstat/main..aaa*) r '{"values":[{"new":{"path":"package-lock.json"},"lines_added":3,"lines_removed":1}]}' ;;
  */pullrequests*) r '{"values":[{"id":4,"title":"Page","draft":true,"author":{"display_name":"Sam"},"updated_on":"2026-11-02T10:00:00+00:00","links":{"html":{"href":"https://bitbucket.org/acme/shop/pull-requests/4"}}},{"id":5,"title":"Bump","author":{"display_name":"renovate"},"links":{"html":{"href":"x"}}}]}' ;;
  *) r '{"error":"no"}' 404 ;;
esac
SH
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"; printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export CALLS="$tmp/calls"
lib() { PATH="$tmp/bin:$PATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 DEPLOYS_LIB=1 BITBUCKET_TOKEN="${T-made-up-token}" bash -c '. ./deploys; set +e; '"$1" 2>"$tmp/err" </dev/null; }
r=bitbucket.org/acme/shop

expect "a bitbucket.org address is Bitbucket" "$(lib "githost_of https://bitbucket.org/acme/shop.git; githost_of git@bitbucket.org:acme/shop.git" | tr '\n' ' ')" "bitbucket bitbucket "
expect "a Vercel link to Bitbucket names the repo" "$(lib 'echo "{\"type\":\"bitbucket\",\"owner\":\"acme\",\"slug\":\"shop\"}" | jq -r "$GITHOST_VERCEL_LINK_JQ"')" "$r"
lib "githost_head_of $r main $tmp/out"
expect "head" "$(jq -c '[.key, .value.sha, .value.msg, .value.at]' "$tmp"/out/*.json)" "[\"$r@main\",\"bbbbbbbbbbbb\",\"Add page (pull request #4)\",1793613600]"
expect "the token goes on stdin, not in the address" "$(grep -c 'made-up-token' "$CALLS"):$(grep -c 'Bearer made-up-token' "$CALLS.stdin")" "0:1"
rm -f "$tmp"/out/*; lib "githost_pending_of $r aaa main $tmp/out"
expect "compare" "$(jq -c '.value | [.commits, .behindBy, .status, .prs, .partial, .risk.level != null]' "$tmp"/out/*.json)" '[2,0,"ahead",1,false,true]'
rm -f "$tmp"/out/*; lib "githost_pending_of bitbucket.org/acme/gone aaa main $tmp/out"
expect "compare: an unknown live commit on a readable branch is rewritten history" "$(cat "$tmp"/out/*.json 2>/dev/null | jq -c .value)" "{\"rewritten\":true}"
rm -f "$tmp"/out/*; lib "githost_open_prs_of $r $tmp/out"
expect "pull requests: all, drafts, bots" "$(jq -c '.value | [.all, .drafts, .bots]' "$tmp"/out/*.json)" '[2,1,1]'
expect "details" "$(lib "bitbucket_details $r aaa main" | jq -c '[(.commits | length), .files, .additions, (.open | length), .compareError, .risky]')" '[2,1,3,2,null,["package-lock.json"]]'
expect "details: a comparison that fails says so" "$(lib "bitbucket_details $r zzz main" | jq -r .compareError)" "Bitbucket could not compare zzz with main"
expect "a next page outside the API is refused" "$(lib 'bitbucket_api https://evil.example.test/x; echo $?')" 1
expect "CI of a Bitbucket repo is unknown and final" "$(lib "ci_of $r main" | jq -c '[.state, .final]')" '["unknown",true]'
[ "$fails" = 0 ] && echo "All Bitbucket tests passed." || { echo "$fails failed."; exit 1; }
