#!/bin/bash
# deploys claude-quality (lib/x-claude-quality.sh): Claude pull requests by model and kind of task, with a made-up gh (it
# applies --jq as gh does), a made-up journal and Autofix state.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21T14:13:20Z
mkdir -p "$tmp/bin" "$tmp/gh"
co() { printf 'Co-Authored-By: Claude %s <noreply@anthropic.com>' "$1"; }
jq -n --arg o "$(co 'Opus 5.5')" --arg s "$(co 'Sonnet 5.5')" '[
 {number: 1, title: "Fix the cart total", html_url: "u1", head: {ref: "claude/cart"}, created_at: "2026-09-10T10:00:00Z", merged_at: "2026-09-10T12:00:00Z", closed_at: "2026-09-10T12:00:00Z", merge_commit_sha: "aaaaaaa1111", body: ""},
 {number: 2, title: "Add dark mode", html_url: "u2", head: {ref: "claude/dark"}, created_at: "2026-09-11T10:00:00Z", merged_at: "2026-09-11T12:00:00Z", closed_at: "2026-09-11T12:00:00Z", merge_commit_sha: "bbbbbbb2222", body: ""},
 {number: 3, title: "docs: explain setup", html_url: "u3", head: {ref: "claude/docs"}, created_at: "2026-09-12T10:00:00Z", merged_at: null, closed_at: "2026-09-12T12:00:00Z", merge_commit_sha: null, body: ""},
 {number: 4, title: "Refactor the router", html_url: "u4", head: {ref: "claude/router"}, created_at: "2026-09-13T10:00:00Z", merged_at: null, closed_at: null, merge_commit_sha: null, body: ""},
 {number: 5, title: "Revert \"Add dark mode\"", html_url: "u5", head: {ref: "revert-2"}, created_at: "2026-09-14T10:00:00Z", merged_at: "2026-09-14T10:05:00Z", closed_at: "2026-09-14T10:05:00Z", merge_commit_sha: "eeeeeee5555", body: "Reverts acme/web#2"},
 {number: 6, title: "Fix login", html_url: "u6", head: {ref: "claude/login"}, created_at: "2026-09-15T10:00:00Z", merged_at: "2026-09-15T11:00:00Z", closed_at: "2026-09-15T11:00:00Z", merge_commit_sha: "fffffff6666", body: ""},
 {number: 7, title: "Fix the old thing", html_url: "u7", head: {ref: "claude/old"}, created_at: "2026-07-01T10:00:00Z", merged_at: "2026-07-01T11:00:00Z", closed_at: "2026-07-01T11:00:00Z", merge_commit_sha: "9999999", body: ""}]' > "$tmp/gh/pulls.json"
jq -n --arg m "Fix the cart total

$(co 'Opus 5.5')" '[{commit: {message: $m, committer: {date: "2026-09-10T09:59:00Z"}}}]' > "$tmp/gh/c1.json"
jq -n --arg m "Add dark mode

$(co 'Sonnet 5.5')" '[{commit: {message: $m, committer: {date: "2026-09-11T09:59:00Z"}}}, {commit: {message: ("Fix the build\n\n" + "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"), committer: {date: "2026-09-11T11:00:00Z"}}}]' > "$tmp/gh/c2.json"
jq -n --arg m "Explain setup

$(co 'Opus 5.5')" '[{commit: {message: $m, committer: {date: "2026-09-12T09:59:00Z"}}}]' > "$tmp/gh/c3.json"
jq -n '[{commit: {message: "Refactor\n\nCo-Authored-By: Claude <noreply@anthropic.com>", committer: {date: "2026-09-13T09:59:00Z"}}}]' > "$tmp/gh/c4.json"
jq -n '[{commit: {message: "Fix login by hand", committer: {date: "2026-09-15T09:59:00Z"}}}]' > "$tmp/gh/c6.json"
echo '[{"commit":{"message":"Revert \"Fix the cart total\"\n\nThis reverts commit aaaaaaa1111."}}]' > "$tmp/gh/commits.json"
echo '{"check_runs":[{"conclusion":"failure"}]}' > "$tmp/gh/runs-red.json"
echo '{"check_runs":[{"conclusion":"success"}]}' > "$tmp/gh/runs-green.json"
echo '{"statuses":[]}' > "$tmp/gh/status.json"
echo '{"default_branch":"main"}' > "$tmp/gh/repo.json"
cat > "$tmp/bin/gh" <<G
#!/bin/bash
q="."; a=("\$@"); for ((i = 0; i < \${#a[@]}; i++)); do [ "\${a[i]}" = --jq ] && q="\${a[i+1]}"; done
echo "\$*" >> "$tmp/gh/calls"
pth="\$2"; [ "\$pth" != --paginate ] || pth="\$3"
case "\$pth" in
  repos/acme/web/pulls\?*page=1) f=pulls ;;
  repos/acme/web/pulls\?*) echo '[]'; exit 0 ;;
  repos/acme/web/pulls/[0-9]*/commits*) n="\${2#repos/acme/web/pulls/}"; f="c\${n%%/*}" ;;
  repos/acme/web/commits\?*) f=commits ;;
  repos/acme/web/commits/bbbbbbb2222/check-runs*) f=runs-red ;;
  repos/acme/web/commits/*/check-runs*) f=runs-green ;;
  repos/acme/web/commits/*/status) f=status ;;
  repos/acme/web) f=repo ;;
  *) exit 1 ;;
esac
[ -f "$tmp/gh/\$f.json" ] || { echo '[]'; exit 0; }
jq -r "\$q" "$tmp/gh/\$f.json"
G
chmod +x "$tmp/bin/gh"
echo '{"repos":["acme/web"],"prefix":"claude/"}' > "$DEPLOYS_CONFIG/sessions.json"
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-15T11:10:00Z","platform":"Vercel","name":"web","result":"other","detail":"Started","repo":"acme/web","sha":"fffffff6666","prs":[{"n":6,"title":"Fix login"}]}
{"at":"2026-09-15T11:14:00Z","platform":"Vercel","name":"web","result":"failed","seconds":240}
J
echo '{"fires":[{"deployId":"d1","project":"web","platform":"vercel","repo":"acme/web","sha":"fffffff6666","at":1789470000,"status":"fired"}]}' > "$DEPLOYS_CONFIG/autofix.json"
export DEPLOYS_AUTOFIX_STATE="$DEPLOYS_CONFIG/autofix.json"
run() { PATH="$tmp/bin:$PATH" bash ./deploys claude-quality "$@"; }
j="$(run --json 2>/dev/null)"
expect "five Claude PRs (another branch and an old one left out)" "$(jq -c '[.total.prs, .total.merged, .total.closed, .total.open]' <<<"$j")" "[5,3,1,1]"
expect "per pull request" "$(jq -c '[.prs[] | [.number, .model, .task, .state, .red, .reverted, .autofix, .fixups]]' <<<"$j")" \
  '[[6,"unknown","fix","merged",true,false,true,0],[4,"Claude","refactor","open",false,false,false,0],[3,"Opus 5.5","docs","closed",false,false,false,0],[2,"Sonnet 5.5","feature","merged",true,true,false,1],[1,"Opus 5.5","fix","merged",false,true,false,0]]'
expect "by model" "$(jq -c '[.models[] | [.model, .prs, .merged, .mergedShare, .red, .reverted]]' <<<"$j")" \
  '[["Opus 5.5",2,1,50,0,1],["Claude",1,0,null,0,0],["Sonnet 5.5",1,1,100,1,1],["unknown",1,1,100,1,0]]'
expect "by task" "$(jq -c '[.tasks[] | [.task, .prs, .fixupsPerPR]]' <<<"$j")" '[["fix",2,0],["docs",1,0],["feature",1,1],["refactor",1,0]]'
expect "the cache keeps closed ones" "$(jq -c 'keys' "$DEPLOYS_CONFIG/claude-quality-cache.json")" '["acme/web#1","acme/web#2","acme/web#3","acme/web#6"]'
: > "$tmp/gh/calls"
j2="$(run --json 2>/dev/null)"
expect "a second run: the same answer" "$(jq -c '.models' <<<"$j2")" "$(jq -c '.models' <<<"$j")"
expect "a second run reads commits only of the open one" "$(grep -c '/commits?per_page' "$tmp/gh/calls")" "1"
has "the revert search reads every page of commits" "$(grep 'web/commits?since' "$tmp/gh/calls" | head -n 1)" "--paginate"
# --sessions: by the Claude-Session line, with live and rolled back from the journal and the build time per delivered change
cp "$DEPLOYS_JOURNAL" "$tmp/journal.keep"
cat >> "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-10T12:10:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/web","sha":"aaaaaaa1111","prs":[{"n":1,"title":"Fix the cart total"}]}
{"at":"2026-09-10T12:14:00Z","platform":"Vercel","name":"shop","result":"live","seconds":120}
{"at":"2026-09-11T12:10:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/web","sha":"bbbbbbb2222","prs":[{"n":2,"title":"Add dark mode"}]}
{"at":"2026-09-11T12:14:00Z","platform":"Vercel","name":"shop","result":"live","seconds":180}
{"at":"2026-09-11T13:00:00Z","platform":"Vercel","name":"shop","result":"rollback","detail":"Rolled back from the terminal"}
J
for n in 1 2; do jq '.[0].commit.message += "\nClaude-Session: https://claude.ai/code/session_A"' "$tmp/gh/c$n.json" > "$tmp/c" && mv "$tmp/c" "$tmp/gh/c$n.json"; done
rm -f "$DEPLOYS_CONFIG/claude-quality-cache.json"
j3="$(run --sessions --json 2>/dev/null)"
expect "sessions: merged, live, rolled back, delivered" "$(jq -c '.sessions[] | select(.session != null) | [.session, .prs, .merged, .live, .rolledBack, .delivered]' <<<"$j3")" \
  '["https://claude.ai/code/session_A",2,2,2,1,0]'
expect "sessions: the rest together, the build time counted" "$(jq -c '.sessions[] | select(.session == null) | [.prs, .delivered, .minutes, .minutesPerDelivered]' <<<"$j3")" '[3,1,4,4]'
o3="$(run --sessions 2>/dev/null)"
has "sessions: text" "$o3" "per delivered change 4 min"
has "sessions: nothing delivered" "$o3" "builds 5 min · nothing delivered"
cp "$tmp/journal.keep" "$DEPLOYS_JOURNAL"; rm -f "$DEPLOYS_CONFIG/claude-quality-cache.json"

o="$(run --prs 2>/dev/null)"
has "text: heading" "$o" "Claude pull requests, last 30 days (acme/web): 5, 3 merged, 1 closed, 1 open"
has "text: model line" "$o" "Sonnet 5.5"
has "text: a pull request" "$o" "acme/web#2  merged"
has "text: flags" "$o" "[red after, reverted, 1 follow-up]"
has "--days 1: none" "$(run --days 1 2>/dev/null)" "No pull request from a Claude branch in the last 1 days"
rm -f "$DEPLOYS_CONFIG/sessions.json"
has "no repo" "$(PATH="$tmp/bin:$PATH" bash ./deploys claude-quality 2>&1)" "No repo to read"
expect "--repo without a watched repo" "$(run --repo acme/web --json 2>/dev/null | jq .total.prs)" "5"
run --days 0 >/dev/null 2>&1; expect "--days 0 is refused" "$?" "2"
run --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
has "more lists it" "$(cli more)" "claude-quality"
[ -z "${SHOW:-}" ] || echo "$o"
[ "$fails" = 0 ] && echo "claude-quality: all ok"; exit "$fails"
