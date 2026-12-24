#!/bin/bash
# deploys stale-branches (lib/x-stale-branches.sh): merged and long untouched branches, with a stand-in gh and a
# stand-in project list (all_json). Never a real account; nothing is deleted.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
args="$*"; u=""
for a; do case "$a" in repos/*) u="$a" ;; esac; done
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop) echo main ;;
  repos/acme/shop/branches*) echo '[{"name":"main","commit":{"sha":"m1"},"protected":true},{"name":"release","commit":{"sha":"r1"},"protected":true},
     {"name":"feat/done","commit":{"sha":"d1"}},{"name":"feat/old","commit":{"sha":"o1"}},{"name":"feat/new","commit":{"sha":"n1"}},
     {"name":"feat/open","commit":{"sha":"p1"}},{"name":"fix/a b","commit":{"sha":"s1"}},{"name":"gh-readonly-queue/main/pr-7-abc","commit":{"sha":"q1"}}]' ;;
  repos/acme/shop/pulls\?state=closed*) if [ -n "${SQUASHED:-}" ]; then echo '[{"merged_at":"2026-09-02T00:00:00Z","head":{"sha":"o1"}},{"merged_at":null,"head":{"sha":"n1"}}]'; else echo '[]'; fi ;;
  # the head repo and branch a line, as the --jq @tsv prints; a fork's pull request does not hide feat/old
  repos/acme/shop/pulls*) printf 'acme/shop\tfeat/open\nsomeone/shop\tfeat/old\n' ;;
  repos/acme/shop/compare/main...feat%2Fdone) echo '{"ahead":0,"behind":12,"date":"2026-09-01T10:00:00Z"}' ;;
  repos/acme/shop/compare/main...feat%2Fold) echo '{"ahead":3,"behind":40,"date":"2026-06-01T10:00:00Z"}' ;;
  repos/acme/shop/compare/main...feat%2Fnew) echo '{"ahead":2,"behind":1,"date":"2026-11-25T10:00:00Z"}' ;;
  repos/acme/shop/compare/main...fix%2Fa%20b) echo '{"ahead":0,"behind":2,"date":"2026-11-28T10:00:00Z"}' ;;
  repos/acme/api) echo trunk ;;
  repos/acme/api/branches*) echo '[{"name":"trunk","commit":{"sha":"t1"}},{"name":"wip","commit":{"sha":"w1"}}]' ;;
  repos/acme/api/pulls*) ;;
  repos/acme/api/compare/trunk...wip) echo '{"ahead":1,"behind":0,"date":"2026-11-27T10:00:00Z"}' ;;
  *) echo '{"message":"Not Found"}' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"vercel\",\"name\":\"gone\",\"repo\":\"acme/gone\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_stale_branches_main "$@"' _ "$@"
}
j="$(run 1)"
expect "merged first, then the oldest" "$(jq -c '.repos[0].branches | map([.name, .state, .ageDays])' <<<"$j")" '[["feat/done","merged",89],["fix/a b","merged",1],["feat/old","stale",181]]'
expect "default, protected, open PR and recent are left out" "$(jq -c '[.repos[].branches[].name] | map(select(. == "main" or . == "release" or . == "feat/open" or . == "feat/new" or . == "wip"))' <<<"$j")" '[]'
expect "a repo with nothing to clean is not listed" "$(jq -c '[.repos[].repo]' <<<"$j")" '["acme/shop"]'
expect "totals" "$(jq -c '[.merged, .stale]' <<<"$j")" '[2,1]'
expect "unreadable" "$(jq -c .unreadable <<<"$j")" '["acme/gone"]'
expect "the branch name is escaped in the compare" "$(grep -c 'compare/main...fix%2Fa%20b' "$GH_LOG")" "1"
: > "$GH_LOG"; run 1 >/dev/null
expect "a comparison is kept while the branch stays" "$(grep -c compare "$GH_LOG")" "0"
expect "the cache holds only branches still there" "$(jq -c 'keys' "$DEPLOYS_CONFIG/stale-branches-cache.json")" '["acme/api@w1@t1","acme/shop@d1@m1","acme/shop@n1@m1","acme/shop@o1@m1","acme/shop@s1@m1"]'
expect "--days 1: the api branch is stale too" "$(run 1 --days 1 | jq -c '[.repos[].repo]')" '["acme/shop","acme/api"]'
expect "--repo instead of the projects" "$(run 1 --repo acme/api --days 1 | jq -c '[.repos[].repo, .unreadable]')" '["acme/api",[]]'
o="$(run 0)"
has "text: merged" "$o" "feat/done  merged, last commit 89 days ago"
has "text: stale" "$o" "feat/old  3 commits not merged, last commit 181 days ago"
has "text: the GitHub page" "$o" "https://github.com/acme/shop/branches/stale"
has "text: nothing deleted" "$o" "Nothing was deleted"
has "markdown" "$(run 0 --markdown)" '| acme/shop | `feat/old` | 3 ahead | 181 days ago |'
has "markdown: a repo not read is named" "$(run 0 --markdown)" 'Not readable: acme/gone'
run 1 --days x >/dev/null 2>&1; expect "a bad --days" "$?" "2"
run 1 --repo x >/dev/null 2>&1; expect "a bad --repo" "$?" "2"
expect "no deleting call was made" "$(grep -ci 'delete\|refs' "$GH_LOG")" "0"
grep -q 'compare/main...gh-readonly-queue' "$GH_LOG" && fail "merge queue branches are left out" "compared" || ok "merge queue branches are left out"
expect "a squash-merged branch is merged" "$(SQUASHED=1 run 1 --repo acme/shop | jq -c '[.repos[0].branches[] | select(.name == "feat/old") | .state]')" '["merged"]'
exit "$fails"
