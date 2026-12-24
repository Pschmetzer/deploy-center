#!/bin/bash
# deploys conflicts (lib/x-conflicts.sh): open pull requests that share files, with a made-up gh answer.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
if [ -n "${PARTIAL:-}" ]; then case "$*" in *after=*) echo 'HTTP 502' >&2; exit 1 ;; esac; exec > >(sed 's/"hasNextPage":false/"hasNextPage":true,"endCursor":"c"/'); fi
cat <<'J'
{"data":{"viewer":{"login":"x"},"search":{"issueCount":5,"pageInfo":{"hasNextPage":false},"nodes":[
 {"number":10,"title":"Big change","url":"u10","isDraft":false,"baseRefName":"main","createdAt":"2026-01-01T00:00:00Z","repository":{"nameWithOwner":"acme/web"},"files":{"totalCount":2,"nodes":[{"path":"app/a.swift","additions":300,"deletions":50},{"path":"app/b.swift","additions":1,"deletions":0}]}},
 {"number":11,"title":"Small fix","url":"u11","isDraft":false,"baseRefName":"main","createdAt":"2026-01-02T00:00:00Z","repository":{"nameWithOwner":"acme/web"},"files":{"totalCount":1,"nodes":[{"path":"app/a.swift","additions":2,"deletions":1}]}},
 {"number":12,"title":"Other base","url":"u12","isDraft":false,"baseRefName":"next","createdAt":"2026-01-02T00:00:00Z","repository":{"nameWithOwner":"acme/web"},"files":{"totalCount":1,"nodes":[{"path":"app/a.swift","additions":2,"deletions":1}]}},
 {"number":13,"title":"Alone","url":"u13","isDraft":true,"baseRefName":"main","createdAt":"2026-01-03T00:00:00Z","repository":{"nameWithOwner":"acme/web"},"files":{"totalCount":1,"nodes":[{"path":"docs/x.md","additions":5,"deletions":0}]}},
 {"number":3,"title":"Api one","url":"u3","isDraft":false,"baseRefName":"main","createdAt":"2026-01-01T00:00:00Z","repository":{"nameWithOwner":"acme/api"},"files":{"totalCount":150,"nodes":[{"path":"s.ts","additions":4,"deletions":0}]}},
 {"number":4,"title":"Api two","url":"u4","isDraft":false,"baseRefName":"main","createdAt":"2026-01-01T00:00:00Z","repository":{"nameWithOwner":"acme/api"},"files":{"totalCount":1,"nodes":[{"path":"s.ts","additions":4,"deletions":0}]}}]}}}
J
G
chmod +x "$tmp/bin/gh"
run() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; json="$1"; shift; x_conflicts_main "$@"' _ "$@"; }
j="$(run 1 2>/dev/null)"
expect "two repos with an overlap, sorted" "$(jq -c 'map(.repo)' <<<"$j")" '["acme/api","acme/web"]'
expect "smallest first, then oldest" "$(jq -c '.[1].order' <<<"$j")" '[11,10]'
expect "same size: the older, then the lower number" "$(jq -c '.[0].order' <<<"$j")" '[3,4]'
expect "another base branch and a lone PR are left out" "$(jq -c '.[1].prs | map(.number)' <<<"$j")" '[10,11]'
expect "shared files" "$(jq -c '.[1].prs[0].overlaps' <<<"$j")" '[{"number":11,"files":["app/a.swift"]}]'
expect "most touched" "$(jq -c '.[1].hotFiles' <<<"$j")" '[{"file":"app/a.swift","prs":2}]'
expect "more than 100 files is flagged" "$(jq -c '.[0].prs[0].partial' <<<"$j")" "true"
expect "--repo" "$(run 1 --repo ACME/api 2>/dev/null | jq -c 'map(.repo)')" '["acme/api"]'
o="$(run 0 2>/dev/null)"
has "text: heading" "$o" "acme/web: 2 open pull requests share files"
has "text: order" "$o" "Suggested merge order (smallest first, then oldest): #11, #10"
has "text: only a suggestion" "$o" "nothing is held back"
has "none" "$(run 0 --repo acme/none 2>/dev/null)" "No two of your open pull requests"
has "a list read only in part is said" "$(PARTIAL=1 run 0 2>&1)" "Only part of your pull requests was read"
run 0 --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
run 0 --repo nope >/dev/null 2>&1; expect "--repo needs owner/name" "$?" "2"
has "more lists it" "$(cli more)" "conflicts"
[ "$fails" = 0 ] && echo "conflicts: all ok"; exit "$fails"
