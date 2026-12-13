#!/bin/bash
# deploys pr-size (lib/x-pr-size.sh): pull request sizes behind the builds, from a made-up journal and a stand-in gh.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21T14:13:20Z
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$2" in
  repos/acme/shop/pulls/41) echo '{"additions":20,"deletions":5,"files":2,"merged":true}' ;;
  repos/acme/shop/pulls/42) echo '{"additions":900,"deletions":300,"files":40,"merged":true}' ;;
  repos/acme/shop/pulls/43) echo '{"additions":30,"deletions":0,"files":1,"merged":false}' ;;
  repos/acme/api/pulls/7) echo '{"additions":250,"deletions":50,"files":9,"merged":true}' ;;
  *) echo 'Not Found' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log" PATH="$tmp/bin:$PATH"
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-10T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":41,"title":"Tax fix"},{"n":42,"title":"New checkout"}]}
{"at":"2026-09-10T10:05:00Z","platform":"Vercel","name":"shop","result":"failed","seconds":240}
{"at":"2026-09-11T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":42,"title":"New checkout"}]}
{"at":"2026-09-11T10:03:00Z","platform":"Vercel","name":"shop","result":"failed","seconds":180}
{"at":"2026-09-11T12:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":42,"title":"New checkout"}]}
{"at":"2026-09-11T12:03:00Z","platform":"Vercel","name":"shop","result":"live","seconds":180}
{"at":"2026-09-12T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":41,"title":"Tax fix"},{"n":43,"title":"Typo"}]}
{"at":"2026-09-12T10:03:00Z","platform":"Vercel","name":"shop","result":"live","seconds":100}
{"at":"2026-09-13T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":43,"title":"Typo"}]}
{"at":"2026-09-13T10:03:00Z","platform":"Vercel","name":"shop","result":"live","seconds":100}
{"at":"2026-09-11T11:00:00Z","platform":"Render","name":"api","result":"other","detail":"Started","repo":"acme/api","prs":[{"n":7,"title":"Faster"},{"n":8,"title":"Gone"}]}
{"at":"2026-09-11T11:10:00Z","platform":"Render","name":"api","result":"live","seconds":600}
{"at":"2026-09-12T09:00:00Z","platform":"Vercel","name":"blog","result":"live","seconds":120}
{"at":"2026-01-01T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":1,"title":"Old"}]}
{"at":"2026-01-01T10:05:00Z","platform":"Vercel","name":"shop","result":"live","seconds":999}
J
j="$(cli pr-size --json)"
expect "pull requests, one GitHub does not know" "$(jq -c '[.pullRequests, .unknown]' <<<"$j")" "[5,1]"
expect "per size" "$(jq -c '[.sizes[] | [.size, .pullRequests, .builds, .failedBuilds, .failedPct]]' <<<"$j")" '[["S",2,4,1,25],["M",1,1,0,0],["L",0,0,0,null],["XL",1,3,2,67]]'
expect "the verdict" "$(jq -c .verdict <<<"$j")" '{"small":"S","big":"XL","smallPct":25,"bigPct":67}'
expect "median per repo" "$(jq -c '[.repos[] | [.repo, .pullRequests, .medianLines]]' <<<"$j")" '[["acme/shop",3,30],["acme/api",1,300]]'
expect "the biggest first" "$(jq -c '[.biggest[] | [.number, .lines, .files, .size]]' <<<"$j")" '[[42,1200,40,"XL"],[7,300,9,"M"],[43,30,1,"S"],[41,25,2,"S"]]'
expect "merged sizes are kept, an open one is not" "$(jq -c 'keys' "$DEPLOYS_CONFIG/pr-size-cache.json")" '["acme/api#7","acme/shop#41","acme/shop#42"]'
: > "$GH_LOG"; cli pr-size --json >/dev/null
expect "the second run asks only for the open and the unknown ones" "$(sort "$GH_LOG" | tr '\n' '|')" "api repos/acme/api/pulls/8 --jq {additions, deletions, files: .changed_files, merged}|api repos/acme/shop/pulls/43 --jq {additions, deletions, files: .changed_files, merged}|"
expect "--project" "$(cli pr-size --project api --json | jq -c '[.pullRequests, .verdict]')" "[2,null]"
expect "--top 1" "$(cli pr-size --top 1 --json | jq -c '.biggest | length')" "1"
o="$(cli pr-size)"; [ -n "${SHOW:-}" ] && echo "$o"
has "text: heading" "$o" "Pull requests behind the builds, last 30 days: 5 (1 whose size GitHub did not give)"
has "text: a size" "$o" "XL  1000 or more"
has "text: failed share" "$o" "1 PR, 3 builds, 67% failed"
has "text: verdict" "$o" "XL pull requests failed 67% of their builds, S ones 25%"
has "text: median" "$o" "acme/shop  30 lines over 3 PRs"
has "text: biggest" "$o" "acme/shop#42  1200 lines, 40 files  XL  2 of 3 builds failed  New checkout"
has "nothing" "$(cli pr-size --days 1)" "No build in the last 1 days names a pull request"
bash ./deploys pr-size --days 0 >/dev/null 2>&1; expect "--days 0 is refused" "$?" "2"
bash ./deploys pr-size --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
exit "$fails"
