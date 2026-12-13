#!/bin/bash
# deploys cost-per-pr (lib/x-cost-per-pr.sh): build minutes and cost per pull request from a made-up journal.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21T14:13:20Z
unset DEPLOYS_VERCEL_USD_PER_MIN DEPLOYS_RENDER_USD_PER_MIN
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
o="$(cli cost-per-pr)"
has "text: heading" "$o" "Builds behind 3 pull requests, last 30 days: 17 min · \$0.27"
has "text: a pull request" "$o" "acme/shop#42  5 min · \$0.05  2 builds (1 failed)  Cart"
has "text: without" "$o" "builds that name no pull request: 1, 2 min"
has "nothing" "$(cli cost-per-pr --days 1)" "No build in the last 1 days names a pull request"
bash ./deploys cost-per-pr --days 0 >/dev/null 2>&1; expect "--days 0 is refused" "$?" "2"
bash ./deploys cost-per-pr --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
has "more lists it" "$(cli more)" "cost-per-pr"
exit "$fails"
