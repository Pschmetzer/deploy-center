#!/bin/bash
# deploys overview keeps the last known fix pull requests when GitHub does not answer (lib/x-overview.sh).
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 FAKE_DIR="$tmp"
mkdir -p "$tmp/bin"
printf '{"checks":[{"repo":"acme/app","id":"1","status":"done","at":"2026-01-01T00:00:00Z"}]}' > "$DEPLOYS_CONFIG/scan.json"
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
case "$*" in *graphql*viewerPermission*) cat "$FAKE_DIR/gh-says" 2>/dev/null ;; esac
[ -s "$FAKE_DIR/gh-says" ]
SH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
look() { cli overview --json "$@" 2>/dev/null | jq -c '.repos[] | select(.repo == "acme/app") | [.merged, (.prs | length)]'; }
says() { jq -nc --argjson m "$1" '{data: {r0: {viewerPermission: "ADMIN", isPrivate: false}, m0: $m, p0: {nodes: [{number: 1, title: "t", state: "MERGED", url: "u", headRefName: "claude/codexfix-1", createdAt: "2026-01-01T00:00:00Z"}]}}}' > "$tmp/gh-says"; }

expect "never read: unknown, not zero" "$(look)" "[null,0]"
says '{"issueCount":7}'; expect "GitHub answers" "$(look)" "[7,1]"
: > "$tmp/gh-says"; expect "GitHub does not answer: the last look stays" "$(look)" "[7,1]"
expect "the output says GitHub was not read" "$(cli overview --json 2>&1 >/dev/null | grep -c 'GitHub not read for 1 of 1 repo(s)')" 1
expect "and it stays in the saved look" "$(look --cached)" "[7,1]"
expect "and without GitHub" "$(look --local)" "[7,1]"
says null; expect "half an answer does not count" "$(look)" "[7,1]"
says '{"issueCount":8}'; expect "a new answer replaces it" "$(look)" "[8,1]"
exit "$fails"
