#!/bin/bash
# A forced group deploy journals each member by its own closed window or lock: what shuts one
# member is not written on the others. No network: `gh` and `vercel` are stand-ins.
# Run: tests/deploy-group-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_VERCEL_TEAM=tm1 NO_COLOR=1
export DEPLOYS_TESTING=1 DEPLOYS_NOW="tue 10:00 2026-11-10"
unset DEPLOYS_CALLER DEPLOYS_NO_JOURNAL
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG"
echo '{"version":1,"approvals":0,"groups":{"pair":["docs","web"]}}' > "$tmp/repo.json"
export REPO_FILE="$tmp/repo.json"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
[ "${1:-}" = api ] || exit 1
case "$*" in
  *contents/deploy-center.json*) a="$(jq -n --rawfile c "$REPO_FILE" '{sha:"f1x", content:($c | @base64)}')" ;;
  *" user"*) a='{"login":"dev-one"}' ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
jqx=""; while [ $# -gt 0 ]; do [ "$1" != --jq ] || jqx="$2"; shift; done
if [ -n "$jqx" ]; then jq -r "$jqx" <<<"$a"; else echo "$a"; fi
GH
cat > "$tmp/bin/vercel" <<'VC'
#!/bin/bash
[ "${1:-}" = api ] || exit 0
case "$*" in
  *"/v13/deployments/dpl_1"*) echo '{"id":"dpl_1","url":"x.vercel.app","readyState":"READY"}' ;;
  *"/v13/deployments"*) echo '{"id":"dpl_1","url":"x.vercel.app","readyState":"QUEUED"}' ;;
  *"/v9/projects/"*) echo '{"name":"x","id":"p1"}' ;;
  *) echo '{"error":{"message":"not found"}}'; exit 1 ;;
esac
VC
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
echo '{"web":{"org":"acme","repo":"shop","ref":"main"},"docs":{"org":"acme","repo":"shop","ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
# The lines one project got, as result|detail.
of() { jq -r --arg n "$1" 'select(.name == $n) | "\(.result)|\(.detail)"' "$DEPLOYS_JOURNAL" 2>/dev/null; }

for locked in docs web; do
  other=web; [ "$locked" = docs ] || other=docs
  rm -rf "$DEPLOYS_CONFIG"/*locks*
  bash ./deploys lock "$locked" "migration running" >/dev/null 2>&1
  : > "$DEPLOYS_JOURNAL"
  out="$(bash ./deploys deploy group:pair --force hotfix --yes 2>&1)"; expect "$locked locked: the forced group starts both" "$?:$(grep -c ' started ' <<<"$out")" "0:2"
  expect "$locked locked: $locked is journaled as forced, with its lock" "$(of "$locked" | grep -c '^forced|.*migration running.*hotfix')" "1"
  expect "$locked locked: $other is not journaled as forced" "$(of "$other" | grep -c '^forced|')" "0"
  expect "$locked locked: $other has its own start line, without that lock" "$(of "$other" | grep -c '^other|Started from the terminal'):$(of "$other" | grep -c 'migration running')" "1:0"
  bash ./deploys unlock "$locked" >/dev/null 2>&1
done

# A closed window shuts every member: each one is journaled as forced.
rm -rf "$DEPLOYS_CONFIG"/*locks*
: > "$DEPLOYS_JOURNAL"
echo '{"deny":[{"days":["tue"],"from":"00:00","to":"23:59","reason":"release week"}]}' > "$DEPLOYS_CONFIG/window.json"
bash ./deploys deploy group:pair --force hotfix --yes >/dev/null 2>&1
expect "closed window: both journaled as forced" "$(of docs | grep -c '^forced|.*release week'):$(of web | grep -c '^forced|.*release week')" "1:1"

echo
# --verify: once live, the site is asked (verify --no-rollback); a bad answer ends the deploy with 1 and rolls nothing back.
# Stand-ins: curl answers $SITE_CODE, the project's production domain is web.example.
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
out=""; while [ $# -gt 0 ]; do [ "$1" != -o ] || out="$2"; shift; done
[ -z "$out" ] || [ "$out" = /dev/null ] || : > "$out"
printf '%s' "${SITE_CODE:-200}"
CURL
chmod +x "$tmp/bin/curl"
cat > "$tmp/bin/vercel" <<'VC'
#!/bin/bash
[ "${1:-}" = api ] || exit 0
d='{"id":"dpl_1","uid":"dpl_1","url":"x.vercel.app","readyState":"READY","state":"READY","target":"production","created":1,"createdAt":1}'
case "$*" in
  *"/v13/deployments/dpl_1"*) echo "$d" ;;
  *"/v13/deployments"*) echo '{"id":"dpl_1","url":"x.vercel.app","readyState":"QUEUED"}' ;;
  *"/deployments"*) echo "{\"deployments\":[$d]}" ;;
  *"/v9/projects/"*) echo '{"name":"x","id":"p1","link":{"org":"acme","repo":"shop"},"targets":{"production":{"alias":["web.example"]}}}' ;;
  *) exit 1 ;;
esac
VC
rm -rf "$DEPLOYS_CONFIG"/*locks*; : > "$DEPLOYS_JOURNAL"
out="$(SITE_CODE=200 bash ./deploys deploy web --verify --yes --force t 2>&1)"; expect "--verify: a site that answers passes" "$?:$(grep -c 'web answers' <<<"$out")" "0:1"
rm -rf "$DEPLOYS_CONFIG"/*locks*
out="$(SITE_CODE=503 bash ./deploys deploy web --verify --yes --force t 2>&1)"; expect "--verify: a failing site ends with 1" "$?:$(grep -c 'Nothing was rolled back' <<<"$out")" "1:1"
rm -rf "$DEPLOYS_CONFIG"/*locks*
out="$(SITE_CODE=503 bash ./deploys deploy group:pair --verify --yes --force t 2>&1)"; expect "--verify: a group stops at the failing member" "$?:$(grep -c ' started ' <<<"$out"):$(grep -c 'the rest of the group was not started' <<<"$out")" "1:1:1"
bash ./deploys deploy web --verify --preview >/dev/null 2>&1; expect "--verify with --preview is refused" "$?" "2"

[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
