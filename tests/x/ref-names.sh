#!/bin/bash
# Branch names in paths of GitHub's API (ref_enc in deploys), the changed files of a GitLab project for rules with "paths"
# (lib/rules.sh), and onlyDocs of `deploys details` (only_docs in lib/risk.sh). Stand-ins for gh and gitlab_api.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
expect "an ordinary branch stays as it is" "$(ref_enc feature/log-in_v1.2)" "feature/log-in_v1.2"
expect "what means something in a URL is written out" "$(ref_enc 'fix/#12+50%&more')" "fix/%2312%2B50%25%26more"

asked="$tmp/asked"; mkdir -p "$tmp/out"
gh_etag() { echo "$1" >> "$asked"; echo '{"sha":"abc"}'; }
gh() { printf '%s\n' "$*" >> "$asked"; return 1; }
head_of acme/web 'fix/#12' "$tmp/out"; pending_of acme/web 1111111 'fix/#12' "$tmp/out"
expect "the head of a branch with #" "$(grep -c '^repos/acme/web/commits/fix/%2312$' "$asked")" "1"
expect "what waits on it" "$(grep -c 'repos/acme/web/compare/1111111...fix/%2312$' "$asked")" "1"

gitlab_api() { echo "$1 $2" >> "$asked"; printf '%s\n' "$GL"; }
list='[{"platform":"vercel","name":"web","repo":"gitlab.com/acme/web","lastSha":"aaa","ref":"main","headSha":"bbb"}]'
rl='[{"name":"docs","when":{"paths":["docs/**"]},"then":"hold"}]'
files() { GL="$1"; rules_facts "$list" "$rl" | jq -c '.[0].files'; }
expect "GitLab: the changed files" "$(files '{"diffs":[{"new_path":"docs/a.md"},{"new_path":"src/b.ts"}]}')" '["docs/a.md","src/b.ts"]'
expect "GitLab: asked with both commits" "$(grep -c '^gitlab.com projects/acme%2Fweb/repository/compare?from=aaa&to=bbb$' "$asked")" "1"
expect "GitLab: a compare that was cut short is not known" "$(files '{"compare_timeout":true,"diffs":[{"new_path":"docs/a.md"}]}')" "null"
expect "GitLab: no answer is not known" "$(files '')" "null"

docs() { jq -nc --argjson f "$1" "$RISK_DEF"' {files: $f} | only_docs'; }
expect "only texts" "$(docs '[{"filename":"README.md"},{"filename":"docs/img/a.png"}]')" "true"
expect "a source file among them" "$(docs '[{"filename":"README.md"},{"filename":"src/a.ts"}]')" "false"
expect "code moved into docs" "$(docs '[{"filename":"docs/a.ts","previous_filename":"src/a.ts"}]')" "false"
expect "nothing changed is not docs" "$(docs '[]')" "false"
exit "$fails"
