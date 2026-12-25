#!/bin/bash
# Tests for Bitbucket Cloud (lib/bitbucket.sh). No network: `curl` is a stand-in. Run: tests/bitbucket-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails + 1)); }
expect() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1" "got [$2], wanted [$3]"; fi; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" API="$tmp/api" CALLS="$tmp/calls"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG" "$API" "$tmp/out"; : > "$CALLS"
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
url="${*: -1}"; cat >> "$CALLS"; echo "argv $*" >> "$CALLS"
p="${url#https://api.bitbucket.org/2.0/repositories/acme/app}"
case "$p" in
  /refs/branches/main) f=head ;;
  /commits*include=main\&exclude=aaaa) f=ahead ;;
  /commits*include=aaaa\&exclude=main) f=behind ;;
  /commits*exclude=gone) f=none ;;
  /commit/aaaa) f=live ;;
  /pullrequests*) f=prs ;;
  "") f=repo ;;
  *) f=none ;;
esac
if [ -f "$API/$f" ]; then cat "$API/$f"; printf '\n200'; else printf '{}\n404'; fi
CURL
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH"
echo '{"target":{"hash":"cccc","date":"2026-11-03T10:00:00+00:00","message":"top\nmore"}}' > "$API/head"
echo '{"values":[{"hash":"cccc","date":"2026-11-03T10:00:00+00:00","message":"Merged in f (pull request #7)","parents":[{"hash":"aaaa"},{"hash":"bbbb"}]},{"hash":"bbbb","date":"2026-11-01T10:00:00+00:00","message":"work","parents":[{"hash":"aaaa"}]}]}' > "$API/ahead"
echo '{"values":[]}' > "$API/behind"
echo '{"date":"2026-11-02T10:00:00+00:00"}' > "$API/live"
echo '{"values":[{"draft":true,"author":{"display_name":"Ann"}},{"author":{"display_name":"renovate bot","type":"app_user"}}]}' > "$API/prs"
echo '{"mainbranch":{"name":"main"}}' > "$API/repo"

export DEPLOYS_LIB=1
# shellcheck source=../deploys
. ./deploys; set +e
R=bitbucket.org/acme/app
expect "without a token a Bitbucket repo stays unsupported" "$(unset BITBUCKET_TOKEN; githost_of "$R")" "unknown"
export BITBUCKET_TOKEN=bbt-SECRET
expect "with a token it is read" "$(githost_of "$R"):$(githost_of https://bitbucket.org/acme/app.git)" "bitbucket:bitbucket"
expect "a Vercel link to Bitbucket names the repo" "$(echo '{"type":"bitbucket","owner":"acme","slug":"app"}' | jq -r "$GITHOST_VERCEL_LINK_JQ")" "$R"

rec() { jq -c "$1" "$tmp/out/$2.json"; }
githost_head_of "$R" main "$tmp/out"
expect "branch head" "$(rec '.value | [.sha, .msg, .at > 0]' "$(githost_cache_name "$R@main")")" '["cccc","top",true]'
githost_pending_of "$R" aaaa main "$tmp/out"
expect "waiting commits, PRs, status and since when (the merge, not the older branch commit)" \
  "$(rec '.value | [.commits, .prs, .status, .behindBy, .risk, (.oldestAt | todate)]' "$(githost_cache_name "$R@aaaa@main")")" \
  '[2,1,"ahead",0,null,"2026-11-03T10:00:00Z"]'
githost_pending_of "$R" gone main "$tmp/out"
expect "a live commit that is gone is a rewritten branch" "$(rec '.value.rewritten' "$(githost_cache_name "$R@gone@main")")" "true"
githost_open_prs_of "$R" "$tmp/out"
expect "open PRs, drafts and bots" "$(rec '.value | [.all, .drafts, .bots, .partial]' "$(githost_cache_name "$R")")" '[2,1,1,false]'
expect "default branch" "$(default_branch_of "$R")" "main"
expect "CI is not read, and says so at once" "$(ci_of "$R" cccc | jq -c '[.state, .final]')" '["unknown",true]'
out="$( (bitbucket_api https://evil.example/2.0/x) 2>&1)"; rc=$?
expect "the token goes nowhere else" "$rc:$(echo "$out" | grep -c refusing)" "1:1"
expect "the token is never in argv" "$(grep '^argv ' "$CALLS" | grep -c SECRET)" "0"

# A whole list, read in parallel (the functions must reach the xargs shells).
out="$(with_heads '[{"name":"bb","repo":"'"$R"'","ref":"main","deployable":true,"lastSha":"aaaa","phase":"ready"}]' 2>&1 | jq -c '.[0] | [.changed, .pendingCommits, .openPRs, .noRepo]')"
expect "with_heads reads a Bitbucket project" "$out" '[true,2,2,null]'

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
