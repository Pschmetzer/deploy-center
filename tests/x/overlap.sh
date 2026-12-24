#!/bin/bash
# deploys overlap (lib/x-overlap.sh): double work between pull requests, session branches and local sessions, with a
# made-up gh (it applies --jq as gh does) and made-up local sessions.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21T14:13:20Z
mkdir -p "$tmp/bin" "$tmp/gh"
cat > "$tmp/gh/graphql.json" <<'J'
{"data":{"viewer":{"login":"x"},"search":{"issueCount":3,"pageInfo":{"hasNextPage":false},"nodes":[
 {"number":10,"title":"Faster checkout page","url":"u10","headRefName":"claude/checkout","baseRefName":"main","repository":{"nameWithOwner":"acme/web"},"files":{"totalCount":2,"nodes":[{"path":"app/cart.ts"},{"path":"app/pay.ts"}]}},
 {"number":11,"title":"Checkout page faster loading","url":"u11","headRefName":"claude/speed","baseRefName":"main","repository":{"nameWithOwner":"acme/web"},"files":{"totalCount":1,"nodes":[{"path":"docs/a.md"}]}},
 {"number":12,"title":"Dark mode","url":"u12","headRefName":"claude/dark","baseRefName":"main","repository":{"nameWithOwner":"acme/web"},"files":{"totalCount":1,"nodes":[{"path":"app/theme.ts"}]}}]}}}
J
# branches <name=date>...: what the branch query of `deploys sessions` answers
branches() {
  local x
  for x in "$@"; do jq -cn --arg n "${x%%=*}" --arg d "${x#*=}" '{name: $n, target: {committedDate: $d}}'; done |
    jq -sc '{data: {repository: {defaultBranchRef: {name: "main"}, pullRequests: {nodes: []}, refs: {pageInfo: {hasNextPage: false}, nodes: .}}}}' > "$tmp/gh/branches.json"
}
branches checkout=2026-09-21T12:00:00Z old=2026-09-01T10:00:00Z tax=2026-09-21T10:00:00Z
echo '{"html_url":"c-tax","files":[{"filename":"app/pay.ts"}],"commits":[{"commit":{"message":"Tax rules\n\nbody"}}]}' > "$tmp/gh/tax.json"
cat > "$tmp/bin/gh" <<G
#!/bin/bash
q="."; a=("\$@"); for ((i = 0; i < \${#a[@]}; i++)); do [ "\${a[i]}" = --jq ] && q="\${a[i+1]}"; done
echo "\$*" >> "$tmp/gh/calls"
case "\$*" in
  *"-f owner="*) f=branches ;;
  *graphql*) f=graphql ;;
  *compare/main...claude/tax*) f=tax ;;
  *) exit 1 ;;
esac
jq -r "\$q" "$tmp/gh/\$f.json"
G
chmod +x "$tmp/bin/gh"
echo '{"repos":["acme/web"],"prefix":"claude/"}' > "$DEPLOYS_CONFIG/sessions.json"
cat > "$tmp/local.json" <<'J'
[{"pid":501,"title":"Tax rules for checkout","repo":"Acme/Web","branch":"claude/local-tax","files":["app/pay.ts","x.md"]},
 {"pid":502,"title":"Faster checkout page","repo":"acme/web","branch":"claude/checkout","files":["app/cart.ts"]},
 {"pid":503,"title":"Other repo","repo":"acme/api","branch":"main","files":["app/pay.ts"]}]
J
export DEPLOYS_OVERLAP_LOCAL="$tmp/local.json"
run() { PATH="$tmp/bin:$PATH" bash ./deploys overlap "$@"; }
j="$(run --json 2>/dev/null)"
expect "items: 3 PRs, 1 branch (a PR head and an old one left out), 3 local" "$(jq -c '[.items, .byKind.pr, .byKind.branch, .byKind.local]' <<<"$j")" "[7,3,1,3]"
expect "the pairs" "$(jq -c '[.pairs[] | "\(.a.label)~\(.b.label)~\(.why | join("+"))"] | sort' <<<"$j")" \
  '["#10~#11~title","#10~claude/tax~files","#10~session 501~files","#11~session 502~title","claude/tax~session 501~files+title"]'
expect "an old branch is not even compared" "$(grep -c 'compare/main...claude/old' "$tmp/gh/calls")" "0"
expect "a local session on the PR's branch is the same work" "$(jq '[.pairs[] | select(.a.label == "#10" and .b.label == "session 502")] | length' <<<"$j")" "0"
expect "another repo is not compared" "$(jq '[.pairs[] | select(.a.label == "session 503" or .b.label == "session 503")] | length' <<<"$j")" "0"
expect "shared files" "$(jq -c '.pairs[] | select(.a.label == "claude/tax") | [.files, .sharedFiles, .similarity]' <<<"$j")" '[1,["app/pay.ts"],0.67]'
expect "--similar 0.9: no title pairs" "$(run --similar 0.9 --json 2>/dev/null | jq '[.pairs[] | select(.why == ["title"])] | length')" "0"
expect "--repo of another repo" "$(run --repo acme/api --json 2>/dev/null | jq -c '[.items, (.pairs | length)]')" "[1,0]"
o="$(run 2>/dev/null)"
has "text: heading" "$o" "Possible double work: 5 pairs (7 compared)"
has "text: a pair" "$o" "claude/tax and session 501: 1 shared file (app/pay.ts), similar title (67 %)"
has "text: only a display" "$o" "nothing is held back"
# --notify: each new pair once, through DEPLOYS_NOTIFY_CMD; no desktop notice in a test
export DEPLOYS_NOTIFY=0 DEPLOYS_NOTIFY_CMD="cat >> '$tmp/told'"
expect "--notify tells five" "$(run --notify --json 2>/dev/null | jq '.told | length')" "5"
expect "the notices" "$(grep -c 'Possible double work in acme/web' "$tmp/told")" "5"
expect "--notify again: nothing new" "$(run --notify --json 2>/dev/null | jq '.told | length')" "0"
echo '[]' > "$tmp/local.json"
run --notify --json >/dev/null 2>&1
expect "a pair that is gone drops out of the state" "$(jq '.told | length' "$DEPLOYS_CONFIG/overlap-state.json")" "2"
has "none" "$(run --repo acme/none 2>/dev/null)" "No double work found"
run --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
run --similar 2 >/dev/null 2>&1; expect "--similar over 1" "$?" "2"
run --repo nope >/dev/null 2>&1; expect "--repo needs owner/name" "$?" "2"
# many old branches ahead in the alphabet do not push out a new one; more than 30 recent ones are said
many=(); for i in $(seq 10 45); do many+=("a$i=2026-09-01T10:00:00Z"); done
branches "${many[@]}" tax=2026-09-21T10:00:00Z
expect "36 old branches: the new one is still compared" "$(run --json 2>/dev/null | jq -c '[.byKind.branch, .errors]')" '[1,[]]'
many=(); for i in $(seq 10 40); do many+=("a$i=2026-09-21T11:00:00Z"); done
branches "${many[@]}" tax=2026-09-21T10:00:00Z
has "what is cut is said" "$(run 2>/dev/null)" "Not read: 2 older branches of acme/web (30 a repo are compared)"
has "a branch that cannot be compared is said" "$(run 2>/dev/null)" "Not read: branch claude/a10 of acme/web"
has "more lists it" "$(cli more)" "overlap"
[ "$fails" = 0 ] && echo "overlap: all ok"; # Added files come from GitHub: the pull request query (lib/prs.sh) asks for each file's changeType.
expect "the pull request query asks which files are new" "$(grep -c 'path additions deletions changeType' "$tmp/gh/calls" | grep -vc '^0$')" "1"
# Migrations: the same number in the same folder, added by two pieces of work.
mig() {  # <ref> <added paths...>: one pull request as overlap_from takes it
  local r="$1"; shift
  printf '%s\n' "$@" | jq -Rsc --arg r "$r" 'split("\n") | map(select(. != "")) | {kind: "pr", repo: "a/b", ref: $r, title: "", url: "", branch: $r, files: ., added: .}'
}
pairs() { bash -c '. lib/x-overlap.sh; overlap_from "$1" 0.5' _ "$(printf '%s\n' "$@" | jq -sc .)" | jq -c '[.pairs[] | .migrations[]]'; }
expect "same number" "$(pairs "$(mig 1 db/migrations/0010_a.sql)" "$(mig 2 db/migrations/0010_b.sql)")" '["db/migrations 0010"]'
expect "Prisma folders" "$(pairs "$(mig 1 prisma/migrations/20260101120000_a/migration.sql)" "$(mig 2 prisma/migrations/20260101120000_b/migration.sql)")" '["prisma/migrations 20260101120000"]'
expect "another number, another folder" "$(pairs "$(mig 1 db/migrations/0010_a.sql api/migrations/0011_a.py)" "$(mig 2 db/migrations/0011_b.sql)")" '[]'
expect "dated names compare whole" "$(pairs "$(mig 1 database/migrations/2026_01_02_000000_a.php)" "$(mig 2 database/migrations/2026_03_04_000000_b.php)")" '[]'
expect "numbered files that are no migrations" "$(pairs "$(mig 1 docs/01_intro.md)" "$(mig 2 docs/01_setup.md)")" '[]'
expect "changed files raise nothing" "$(pairs "$(mig 1 db/migrations/0010_a.sql | jq -c '.added = []')" "$(mig 2 db/migrations/0010_b.sql)")" '[]'

exit "$fails"
