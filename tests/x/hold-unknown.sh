#!/bin/bash
# A hold rule whose changed files or labels cannot be read holds (and says why); a deploy rule does not match then.
# Stand-ins for gh and the GitLab and Bitbucket calls: no network. Run: bash tests/x/hold-unknown.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir -p "$tmp/bin"; export PATH="$tmp/bin:$PATH"
# gh: $FILES says what the compare answers (a number of files, "fail", or "migrations"); labels always fail then too.
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  */compare/*)
    case "$FILES" in
      fail) echo '{"message":"Server Error"}'; exit 1 ;;
      migrations) echo '{"files":[{"filename":"migrations/1.sql"}]}' ;;
      *) jq -nc --argjson n "$FILES" '{files:[range($n) | {filename:"src/\(.).txt"}]}' ;;
    esac ;;
  */pulls*) [ "$FILES" != fail ] || exit 1; echo '[]' ;;
  *) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"
export CONFIG_DIR="$DEPLOYS_CONFIG"
die() { echo "Error: $*" >&2; exit 1; }
cat_all() { cat "$@" 2>/dev/null; }
par_fn() { :; }
. lib/githost.sh
. lib/rules.sh
# GitLab and Bitbucket answer from $GL and $BB; empty: the call fails.
gitlab_project() { echo "gitlab.com acme%2Fshop"; }
gitlab_api() { [ -n "${GL:-}" ] && printf '%s' "$GL"; }
bitbucket_pages() { [ -n "${BB:-}" ] && printf '%s' "$BB"; }

list() { jq -nc --arg r "${1:-acme/shop}" '[{platform:"vercel", name:"web", repo:$r, lastSha:"aaaaaaa", ref:"main", headSha:"bbbbbbb"}]'; }
rule() { printf '{"rules":[{"name":"r","when":%s,"then":"%s"}]}' "$1" "${2:-hold}" > "$CONFIG_DIR/rules.json"; }
got() { rules_check_json "$(list "${1:-}")" | jq -r '.[0] | "\(.matched):\(.reason // .unmet[0] // "")"'; }

rule '{"paths":["migrations/**"]}'
FILES=300; export FILES; expect "300 files: held, and says why" "$(got)" "true:changed files could not be read"
FILES=fail; expect "a failed query: held" "$(got)" "true:changed files could not be read"
FILES=2; expect "a known list without them: not held" "$(got)" "false:no changed file is in migrations/**"
FILES=migrations; expect "a known list with them: held, no extra reason" "$(got)" "true:"
FILES=300; expect "with_rules carries the reason" "$(with_rules "$(list)" | jq -c '.[0].rule | [.then, .reason]')" '["hold","changed files could not be read"]'
rule '{"paths":["migrations/**"],"onlyPaths":true}'; expect "onlyPaths too" "$(got)" "true:changed files could not be read"
rule '{"paths":["docs/**"]}' deploy; expect "a deploy rule stays unmatched" "$(got)" "false:the changed files are not known"
rule '{"paths":["docs/**"]}' notify; expect "a notify rule too" "$(got)" "false:the changed files are not known"
rule '{"paths":["migrations/**"],"projects":["render/*"]}'; expect "the other conditions still count" "$(got | cut -d: -f1)" "false"
rule '{"labels":["hold"]}'; FILES=fail; expect "labels not readable: held" "$(got)" "true:pull request labels could not be read"
FILES=2; expect "labels known and without it: not held" "$(got)" "false:no pull request has a label hold"

gl="gitlab.com/acme/shop"; bb="bitbucket.org/acme/shop"
rule '{"paths":["migrations/**"]}'
GL='{"diffs":[{"new_path":"src/a"}]}'; expect "GitLab: a known list" "$(got $gl | cut -d: -f1)" "false"
GL=''; expect "GitLab: a failed query holds" "$(got $gl)" "true:changed files could not be read"
BB='{"values":[{"new":{"path":"migrations/1.sql"}}],"partial":false}'; expect "Bitbucket: the file list is read" "$(got $bb)" "true:"
BB='{"values":[{"new":null,"old":{"path":"src/a"}}],"partial":false}'; expect "Bitbucket: a removed file" "$(got $bb | cut -d: -f1)" "false"
BB='{"values":[],"partial":true}'; expect "Bitbucket: more than was read holds" "$(got $bb)" "true:changed files could not be read"
BB=''; expect "Bitbucket: a failed query holds" "$(got $bb)" "true:changed files could not be read"
rule '{"labels":["hold"]}'
GL='[{"labels":["hold"]}]'; expect "GitLab: labels of the merge requests" "$(got $gl)" "true:"
GL='[{"labels":[]}]'; expect "GitLab: without the label" "$(got $gl | cut -d: -f1)" "false"
GL='{"message":"404"}'; expect "GitLab: labels not readable hold" "$(got $gl)" "true:pull request labels could not be read"
expect "Bitbucket: it has no labels, so it holds" "$(got $bb)" "true:pull request labels could not be read"

echo
[ "$fails" = 0 ] && echo "All tests of hold rules with unknown changes passed." || { echo "$fails failed."; exit 1; }
