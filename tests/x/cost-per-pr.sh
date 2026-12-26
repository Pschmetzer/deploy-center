#!/bin/bash
# deploys cost-per-pr (lib/x-cost-per-pr.sh): build minutes and cost per pull request from a made-up journal.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21T14:13:20Z
unset DEPLOYS_VERCEL_USD_PER_MIN DEPLOYS_RENDER_USD_PER_MIN
export DEPLOYS_CLAUDE_PROJECTS="$tmp/transcripts" DEPLOYS_CLAUDE_USAGE_NOW="$DEPLOYS_NOW"   # none until the Claude part below
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-10T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":41,"title":"Tax fix"},{"n":42,"title":"Cart"}]}
{"at":"2026-09-10T10:05:00Z","platform":"Vercel","name":"shop","result":"live","seconds":240}
{"at":"2026-09-11T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":42,"title":"Cart"}]}
{"at":"2026-09-11T10:03:00Z","platform":"Vercel","name":"shop","result":"failed","seconds":180}
{"at":"2026-09-11T11:00:00Z","platform":"Render","name":"api","result":"other","detail":"Started","repo":"acme/api","prs":[{"n":7,"title":"Faster"}]}
{"at":"2026-09-11T11:10:00Z","platform":"Render","name":"api","result":"live","seconds":600}
{"at":"2026-09-12T09:00:00Z","platform":"Vercel","name":"blog","result":"live","seconds":120}
{"at":"2026-01-01T10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":999}
J
j="$(cli cost-per-pr --json)"
expect "pull requests and minutes" "$(jq -c '[.pullRequests, .minutes, .usd, .priced]' <<<"$j")" "[3,17,null,false]"
expect "the dearest first, by minutes without a price" "$(jq -c '.list | map(["\(.repo)#\(.number)", .minutes, .builds, .failedBuilds])' <<<"$j")" '[["acme/api#7",10,1,0],["acme/shop#42",5,2,1],["acme/shop#41",2,1,0]]'
expect "per pull request" "$(jq -c '.perPullRequest' <<<"$j")" '{"minutes":5.67,"usd":null}'
expect "builds without a pull request" "$(jq -c '.withoutPullRequest' <<<"$j")" '{"builds":1,"minutes":2}'
cli price set vercel 0.01 >/dev/null 2>&1
expect "only one platform priced: still by minutes" "$(cli cost-per-pr --top 1 --json | jq -r '.list[0].number')" "7"
cli price set render 0.02 >/dev/null 2>&1
j="$(cli cost-per-pr --json)"
expect "priced: dollars" "$(jq -c '[.priced, .usd, (.list | map(.usd))]' <<<"$j")" "[true,0.27,[0.2,0.05,0.02]]"
expect "the environment wins" "$(DEPLOYS_VERCEL_USD_PER_MIN=1 bash ./deploys cost-per-pr --json | jq -c '.list | map(.usd)')" "[5,2,0.2]"
expect "--project" "$(cli cost-per-pr --project api --json | jq -c '[.pullRequests, .withoutPullRequest.builds]')" "[1,0]"
expect "--top 1" "$(cli cost-per-pr --top 1 --json | jq -c '.list | length')" "1"
d="$(cli cost-per-pr --pr 42 --json)"
expect "--pr: only that one, its builds oldest first" "$(jq -c '[.pullRequests, (.list[0].detail | map([.project, .seconds, .sharedBy, .failed, .minutes]))]' <<<"$d")" '[1,[["shop",240,2,false,2],["shop",180,1,true,3]]]'
o="$(cli cost-per-pr --pr '#42')"
has "--pr: the head" "$o" "acme/shop#42  Cart"
has "--pr: a shared build" "$o" "shared by 2 pull requests: 2 min"
has "--pr: a failed one" "$o" "failed"
has "--pr: not found" "$(cli cost-per-pr --pr 999)" "names pull request #999"
cli cost-per-pr --pr x >/dev/null 2>&1; expect "--pr wants a number" "$?" "2"
o="$(cli cost-per-pr)"
has "text: heading" "$o" "Builds behind 3 pull requests, last 30 days: 17 min · \$0.27"
has "text: a pull request" "$o" "acme/shop#42  5 min · \$0.05  2 builds (1 failed)  Cart"
has "text: without" "$o" "builds that name no pull request: 1, 2 min"
has "nothing" "$(cli cost-per-pr --days 1)" "No build in the last day names a pull request"
bash ./deploys cost-per-pr --days 0 >/dev/null 2>&1; expect "--days 0 is refused" "$?" "2"
bash ./deploys cost-per-pr --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
# --by-author: GitHub (a stand-in) says who wrote each; #41 by a label, #42 by a co-author, api#7 by a person.
mkdir -p "$tmp/ghbin"; cat > "$tmp/ghbin/gh" <<'G'
#!/bin/bash
case "$*" in
  *acme/shop/pulls/41/commits*) echo '[{"author":{"login":"dana","type":"User"},"commit":{"message":"Tax fix"}}]' ;;
  *acme/shop/pulls/41) echo '{"user":{"login":"dana","type":"User"},"labels":[{"name":"Codex"}],"head":{"ref":"tax"}}' ;;
  *acme/shop/pulls/42/commits*) echo '[{"author":null,"commit":{"message":"Cart\n\nCo-Authored-By: Claude Opus 9 <noreply@anthropic.com>"}}]' ;;
  *acme/shop/pulls/42) echo '{"user":{"login":"dana","type":"User"},"labels":[],"head":{"ref":"cart"}}' ;;
  *acme/api/pulls/7/commits*) echo '[{"author":{"login":"devin-miller","type":"User"},"commit":{"message":"Faster\n\nCo-authored-by: Devin Miller <dm@example.com>"}}]' ;;
  *acme/api/pulls/7) [ -z "${GH_DOWN:-}" ] || exit 1; echo '{"user":{"login":"devin-miller","type":"User"},"labels":[{"name":"bug"}],"head":{"ref":"faster"}}' ;;
  *) exit 1 ;;
esac
G
chmod +x "$tmp/ghbin/gh"
by() { PATH="$tmp/ghbin:$PATH" cli cost-per-pr --by-author "$@"; }
j="$(by --top 1 --json)"
expect "--by-author: agents and people apart, over every pull request" "$(jq -c '[.byAuthor[] | [.author, .pullRequests, .minutes, .share, .usd]]' <<<"$j")" '[["agent",2,7,41,0.07],["human",1,10,59,0.2]]'
expect "--by-author: --top still cuts the list, each row names its author" "$(jq -c '[.list[] | [.number, .author]]' <<<"$j")" '[[7,"human"]]'
expect "--by-author: a pull request GitHub does not show is unknown" "$(GH_DOWN=1 by --json | jq -c '[.byAuthor[].author]')" '["agent","unknown"]'
# More than one page: gh prints one list after the other. An agent on page two counts; missing commits mean unknown.
sed -e "s#^  \*acme/api/pulls/7/commits.*#  *--paginate*acme/api/pulls/7/commits*) echo '[{\"commit\":{\"message\":\"a\"}}]'; echo '[{\"commit\":{\"message\":\"b\"},\"author\":{\"type\":\"Bot\"}}]' ;;#" "$tmp/ghbin/gh" > "$tmp/gh2"
sed -e 's#"labels":\[{"name":"bug"}\]#"labels":[],"commits":251#' "$tmp/ghbin/gh" > "$tmp/gh3"
for k in 2 3; do mkdir -p "$tmp/ghbin$k"; mv "$tmp/gh$k" "$tmp/ghbin$k/gh"; chmod +x "$tmp/ghbin$k/gh"; done
seven() { PATH="$1:$PATH" cli cost-per-pr --by-author --json | jq -r '.list[] | select(.number == 7) | .author'; }
expect "--by-author: every page of commits is read" "$(seven "$tmp/ghbin2")" agent
expect "--by-author: commits GitHub does not list make it unknown, not human" "$(seven "$tmp/ghbin3")" unknown
printf '#!/bin/bash\nexec sleep 30\n' > "$tmp/ghbin3/gh"; t=$SECONDS
expect "--by-author: a gh that hangs is stopped" "$(DEPLOYS_CLI_TIMEOUT=1 seven "$tmp/ghbin3"):$((SECONDS - t < 20))" "unknown:1"
has "--by-author: text" "$(by)" "by agents: 2 pull requests, 7 min (41%) · \$0.07"
expect "without --by-author nothing is asked" "$(cli cost-per-pr --json | jq -c 'has("byAuthor")')" "false"
expect "the agent lists are those of integrations/digest/classify.sh" "$(grep -o "^CPP_AGENT_[A-Z]*='.*" lib/x-cost-per-pr.sh | sed 's/^CPP_//')" "$(grep -o "^DEFAULT_AGENT_[A-Z]*='.*" integrations/digest/classify.sh | sed 's/^DEFAULT_//')"
# Claude: two sessions on this Mac; s1 ($10 of output tokens) linked #41 and #42, s2 ($1) linked #42 alone.
mkdir -p "$DEPLOYS_CLAUDE_PROJECTS/w"
tx() {  # tx <session> <output tokens> <pr number>...
  local s="$1" o="$2" n; shift 2
  printf '{"type":"assistant","sessionId":"%s","timestamp":"2026-09-10T09:00:00Z","cwd":"/w/shop","message":{"id":"m-%s","model":"claude-sonnet-5-5","usage":{"input_tokens":0,"output_tokens":%s}}}\n' "$s" "$s" "$o"
  for n in "$@"; do printf '{"type":"pr-link","sessionId":"%s","prRepository":"Acme/Shop","prNumber":%s,"timestamp":"2026-09-10T09:30:00Z"}\n' "$s" "$n"; done
}
tx s1 1000000 41 42 > "$DEPLOYS_CLAUDE_PROJECTS/w/s1.jsonl"; tx s2 100000 42 > "$DEPLOYS_CLAUDE_PROJECTS/w/s2.jsonl"
j="$(cli cost-per-pr --top 0 --json)"
expect "Claude: split over the pull requests a session linked" "$(jq -c '[.list[] | [.number, .claude.usd, .claude.sessions]]' <<<"$j")" '[[7,null,null],[42,6,2],[41,5,1]]'
expect "Claude: the sum" "$(jq -c '[.claude.pullRequests, .claude.usd]' <<<"$j")" '[2,11]'
has "Claude: the sentence in plain words" "$(cli cost-per-pr --pr 42)" "This change cost about \$6.00 of Claude (2 sessions) and \$0.05 of builds."
o="$(cli cost-per-pr)"
has "Claude: on the list" "$o" "Cart · Claude about \$6"
has "Claude: the sum in words" "$o" "about \$11 for 2 of them"
has "more lists it" "$(cli more)" "cost-per-pr"
exit "$fails"
