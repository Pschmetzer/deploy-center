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
echo '{"default_branch":"main"}' > "$tmp/gh/repo.json"
echo '[{"ref":"refs/heads/claude/checkout"},{"ref":"refs/heads/claude/tax"},{"ref":"refs/heads/claude/old"}]' > "$tmp/gh/refs.json"
echo '{"html_url":"c-tax","files":[{"filename":"app/pay.ts"}],"commits":[{"commit":{"message":"Tax rules\n\nbody","committer":{"date":"2026-09-21T10:00:00Z"}}}]}' > "$tmp/gh/tax.json"
echo '{"html_url":"c-old","files":[{"filename":"app/pay.ts"}],"commits":[{"commit":{"message":"Old work","committer":{"date":"2026-09-01T10:00:00Z"}}}]}' > "$tmp/gh/old.json"
cat > "$tmp/bin/gh" <<G
#!/bin/bash
q="."; a=("\$@"); for ((i = 0; i < \${#a[@]}; i++)); do [ "\${a[i]}" = --jq ] && q="\${a[i+1]}"; done
echo "\$*" >> "$tmp/gh/calls"
case "\$*" in
  *graphql*) f=graphql ;;
  *matching-refs/heads/claude/*) f=refs ;;
  *compare/main...claude/tax*) f=tax ;;
  *compare/main...claude/old*) f=old ;;
  *"repos/acme/web "*|*"repos/acme/web") f=repo ;;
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
has "more lists it" "$(cli more)" "overlap"
[ "$fails" = 0 ] && echo "overlap: all ok"; exit "$fails"
