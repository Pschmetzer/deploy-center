#!/bin/bash
# deploys comment-next (lib/x-comment-next.sh), with a stand-in `changed` and gh.
. "$(dirname "$0")/lib.sh"
die() { echo "Error: $*" >&2; exit 1; }
die_usage() { echo "Error: $*" >&2; exit 2; }
require_write() { [ -z "${RO:-}" ] || die "Observer mode"; }
. lib/x-comment-next.sh
eval "$(sed -n '/^real_path() {/,/^}/p;/^atomic_write() {/,/^}/p' deploys)"
CONFIG_DIR="$DEPLOYS_CONFIG"
gh() { echo "gh $*" >> "$tmp/gh.log"; }
: > "$tmp/gh.log"
rows='[{"name":"shop","platform":"vercel","repo":"acme/shop","pendingList":[{"n":7,"title":"Add login"},{"n":9,"title":"Fix"}]},
 {"name":"two","platform":"vercel","repo":"acme/two","pendingList":[]},{"name":"two","platform":"render","repo":"acme/two","pendingList":[]},
 {"name":"lab","platform":"vercel","repo":"gitlab.com/acme/lab","pendingList":[{"n":1,"title":"x"}]}]'
SELF="$tmp/self"; printf '#!/bin/bash\ncat <<"J"\n%s\nJ\n' "$rows" > "$SELF"; chmod +x "$SELF"
run() { (x_comment_next_main "$@") 2>&1; }
has "without --yes: lists" "$(run shop)" "#7 Add login"
expect "without --yes: no GitHub call" "$(grep -c . "$tmp/gh.log")" "0"
has "observers are refused" "$(RO=1 run shop --yes)" "Observer mode"
expect "observers: no GitHub call" "$(grep -c . "$tmp/gh.log")" "0"
has "--yes comments" "$(run shop --yes)" "Commented on #9."
expect "one comment per pull request" "$(grep -c 'repos/acme/shop/issues/[79]/comments' "$tmp/gh.log")" "2"
has "a second run adds none" "$(run shop --yes)" "every waiting pull request has its comment"
expect "still two" "$(grep -c '^gh api -X POST' "$tmp/gh.log")" "2"
has "two platforms: asked to name one" "$(run two)" "<platform>:two"
has "platform:name picks one" "$(run render:two)" "no waiting pull request"
has "not GitHub" "$(run lab)" "GitHub repositories only"
has "unknown project" "$(run nope)" "no such project"
# A damaged memory file: refused, left as it is, no comment.
n0="$(grep -c '^gh api -X POST' "$tmp/gh.log")"
echo '{broken' > "$CONFIG_DIR/comment-next.json"
has "a damaged file is refused" "$(run shop --yes)" "could not be read"
expect "damaged file left as it is" "$(cat "$CONFIG_DIR/comment-next.json")" "{broken"
expect "damaged file: no comment" "$(grep -c '^gh api -X POST' "$tmp/gh.log")" "$n0"
rm -f "$CONFIG_DIR/comment-next.json"
gh() { case "$*" in *issues/9/*) return 1 ;; esac; }
out="$(run shop --yes)"; expect "a failed comment: exit 1" "$?" "1"
has "and it is counted and named" "$out" "1 of 2 comment(s) failed: #9."
expect "the one that went through is remembered" "$(jq -c 'keys' "$CONFIG_DIR/comment-next.json")" '["acme/shop#7:vercel/shop"]'
rm -f "$CONFIG_DIR/comment-next.json"
gh() { return 1; }
out="$(run shop --yes)"; expect "all failed: exit 1" "$?:$(grep -c '2 of 2 comment(s) failed' <<<"$out")" "1:1"
run >/dev/null; expect "a project is needed" "$?" "2"
exit "$fails"
