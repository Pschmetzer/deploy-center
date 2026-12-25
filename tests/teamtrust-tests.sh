#!/bin/bash
# Tests for lib/teamtrust.sh: a shared deploy-center.json that gets looser does not count until
# `deploys team accept`. No network: `gh` is a stand-in that serves $tmp/file.json. Run: tests/teamtrust-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails + 1)); }
expect() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1" "got [$2], wanted [$3]"; fi; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" FILE="$tmp/file.json" GH_USER=dev-one
export DEPLOYS_JOURNAL="$tmp/config/journal.jsonl"
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
[ "${1:-}" = api ] || exit 1; shift
path=""; jqx=""
while [ $# -gt 0 ]; do case "$1" in --jq) jqx="$2"; shift;; -H|--cache) shift;; -*) ;; *) path="$1";; esac; shift; done
answer() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
case "$path" in
  user) echo "{\"login\":\"$GH_USER\"}" | answer ;;
  repos/acme/shop) echo '{}' | answer ;;
  repos/acme/shop/contents/deploy-center.json)
    [ -f "$FILE" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    jq -n --rawfile c "$FILE" '{sha:"f1x", content:($c | @base64)}' | answer ;;
  repos/acme/shop/contents) echo '[]' | answer ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
D=(bash ./deploys)
echo acme/shop > "$DEPLOYS_CONFIG/team-repos"

strict='{"approvals":2,"observers":["dev-watch"],"ignored":["old"],"window":{"days":["mon","tue"],"from":"09:00","to":"17:00"},"projects":{"web":{"repo":"acme/shop","approvals":3}}}'
# read <file content or "" for no file>: the merged config after a fresh read.
read_as() { if [ -n "$1" ]; then echo "$1" > "$FILE"; else rm -f "$FILE"; fi; cfg="$("${D[@]}" config --refresh --json)"; }
q() { echo "$cfg" | jq -c "$1"; }
all() { q '[.projects.web.approvals.value, .projects.api.approvals.value, (.observers.value | join(",")), .projects.old.ignored.value, .projects.web.window.value.to]'; }

read_as "$strict"
expect "the first read is taken as it is" "$(q '[.projects.web.approvals.value, .sources[0].held]')" "[3,null]"
read_as '{"approvals":0,"projects":{"web":{"repo":"acme/shop","approvals":1},"api":{"repo":"acme/shop","approvals":0}}}'
expect "a looser file keeps the old rules" "$(all)" '[3,2,"dev-watch",true,"17:00"]'
expect "what is held is named" "$(q '.sources[0].held | length > 3')" "true"
out="$("${D[@]}" team refresh 2>&1)"
case "$out" in *"got looser"*"team accept acme/shop --yes"*) ok "team refresh says how to accept" ;; *) fail "team refresh says how to accept" "$out" ;; esac
read_as ""
expect "a removed file keeps the old rules too" "$(q '[.projects.web.approvals.value, (.observers.value | join(","))]')" '[3,"dev-watch"]'
read_as '{"approvals":2,"observers":["dev-watch","dev-two"],"ignored":["old"],"window":{"days":["mon"],"from":"10:00","to":"12:00"},"projects":{"web":{"repo":"acme/shop","approvals":4}}}'
expect "a stricter file counts at once, nothing held" "$(q '[.projects.web.approvals.value, .projects.web.window.value.to, .sources[0].held]')" '[4,"12:00",null]'
read_as "$strict"
expect "and is kept: back to the older file is looser now" "$(q '[.projects.web.approvals.value, .projects.web.window.value.to]')" '[4,"12:00"]'

echo '{"approvals":1,"projects":{"web":{"repo":"acme/shop"}}}' > "$FILE"
out="$("${D[@]}" team accept acme/shop 2>&1)"; rc=$?
expect "accept without --yes only shows" "$rc:$(echo "$out" | grep -c 'Nothing changed')" "0:1"
cfg="$("${D[@]}" config --refresh --json)"
expect "and nothing changed" "$(q '.projects.web.approvals.value')" "4"
out="$("${D[@]}" team accept acme/shop --yes 2>&1)"; rc=$?
expect "accept --yes" "$rc:$(echo "$out" | grep -c 'acme/shop: accepted')" "0:1"
cfg="$("${D[@]}" config --json)"
expect "the file counts as it is now" "$(q '[.projects.web.approvals.value, .observers.value, .sources[0].held]')" "[1,[],null]"
expect "accept is in the team journal" "$(jq -r 'select(.what == "team accept") | .kind' "$DEPLOYS_CONFIG/team-journal.jsonl" | head -n 1)" "rule"
out="$("${D[@]}" team accept acme/shop --yes 2>&1)"
expect "nothing to accept" "$(echo "$out" | grep -c 'nothing to accept')" "1"

read_as '{"observers":["dev-one"]}'
read_as '{"observers":[]}'
out="$("${D[@]}" team accept acme/shop --yes 2>&1)"; rc=$?
expect "an observer cannot accept their way out" "$rc:$(echo "$out" | grep -c 'Observer mode')" "1:1"
out="$("${D[@]}" team accept 2>&1)"; rc=$?
expect "accept without a repo is a usage line" "$rc:$(echo "$out" | grep -c 'team accept <owner/repo>')" "2:1"

echo
[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
