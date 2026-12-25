#!/bin/bash
# deploys unreleased (lib/x-unreleased.sh): commits since the last release or tag, with a stand-in gh and a stand-in
# project list (all_json). Never a real account; nothing is tagged.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
u=""; for a; do case "$a" in repos/*) u="$a" ;; esac; done
echo "$u" >> "$GH_LOG"
page() { jq -nc --argjson a "$1" --argjson b "$2" '{ahead: 320, base: null, commits: [range($a; $b + 1) | {sha: "s\(.)", title: "Change \(.) (#\(.))", date: "2026-11-02T00:00:00Z"}]}'; }
c() { printf '{"sha":"%s0000000","commit":{"message":"%s\\n\\nbody","committer":{"date":"%s"}}}' "$1" "$2" "$3"; }
case "$u" in
  repos/acme/shop) echo main ;;
  repos/acme/shop/releases/latest) printf 'v2.3.0\x1f2026-10-31T12:00:00Z\n' ;;
  repos/acme/shop/compare/v2.3.0...main) echo "{\"ahead\":3,\"base\":\"2026-10-30T00:00:00Z\",\"commits\":[{\"sha\":\"aaaaaaa\",\"title\":\"Faster checkout (#41)\",\"date\":\"2026-11-02T00:00:00Z\"},{\"sha\":\"bbbbbbb\",\"title\":\"Fix typo\",\"date\":\"2026-11-03T00:00:00Z\"},{\"sha\":\"ccccccc\",\"title\":\"New cart (#44)\",\"date\":\"2026-11-04T00:00:00Z\"}]}" ;;
  repos/acme/api) echo trunk ;;
  repos/acme/api/releases/latest) echo '{"message":"Not Found"}' >&2; exit 1 ;;
  repos/acme/api/tags*) echo 'api/1.0' ;;
  repos/acme/api/compare/api%2F1.0...trunk) echo '{"ahead":1,"base":"2026-11-20T00:00:00Z","commits":[{"sha":"ddddddd","title":"Bump","date":"2026-11-21T00:00:00Z"}]}' ;;
  repos/acme/big) echo main ;;
  repos/acme/big/releases/latest) printf 'v1\x1f2026-11-01T00:00:00Z\n' ;;
  # 320 commits: one answer has the oldest 250 only; the newest are on pages 3 and 4 of 100
  repos/acme/big/compare/v1...main) page 1 250 ;;
  "repos/acme/big/compare/v1...main?per_page=100&page=3") page 201 300 ;;
  "repos/acme/big/compare/v1...main?per_page=100&page=4") page 301 320 ;;
  repos/acme/done) echo main ;;
  repos/acme/done/releases/latest) printf 'v1\x1f2026-11-01T00:00:00Z\n' ;;
  repos/acme/done/compare/v1...main) echo '{"ahead":0,"base":null,"commits":[]}' ;;
  repos/acme/new) echo main ;;
  repos/acme/new/releases/latest) exit 1 ;;
  repos/acme/new/tags*) echo '' ;;
  *) echo '{"message":"Not Found"}' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"vercel\",\"name\":\"done\",\"repo\":\"acme/done\"},
      {\"platform\":\"vercel\",\"name\":\"new\",\"repo\":\"acme/new\"},
      {\"platform\":\"vercel\",\"name\":\"gone\",\"repo\":\"acme/gone\"}]"; }
    json="$1"; shift; x_unreleased_main "$@"' _ "$@"
}
j="$(run 1)"
expect "most commits first, never released last; at the release left out" "$(jq -c '[.repos[] | [.repo, .ahead, .release.tag, .release.kind]]' <<<"$j")" '[["acme/shop",3,"v2.3.0","release"],["acme/api",1,"api/1.0","tag"],["acme/new",null,null,null]]'
expect "days since the release" "$(jq -c '[.repos[0].releaseDays, .repos[1].releaseDays]' <<<"$j")" '[29,10]'
expect "pull requests among the commits" "$(jq -c '.repos[0].pullRequests' <<<"$j")" '[41,44]'
expect "the newest commit first" "$(jq -r '.repos[0].commits[0].title' <<<"$j")" "New cart (#44)"
expect "lists" "$(jq -c '[.unreleased, .neverReleased, .unreadable]' <<<"$j")" '[2,["acme/new"],["acme/gone"]]'
expect "--min 0 keeps the repo at its release" "$(run 1 --min 0 | jq -c '[.repos[] | select(.release != null) | .repo]')" '["acme/shop","acme/api","acme/done"]'
expect "--min 2" "$(run 1 --min 2 | jq -c '[.repos[] | select(.release != null) | .repo]')" '["acme/shop"]'
expect "a tag name is escaped" "$(grep -c 'compare/api%2F1.0...trunk' "$GH_LOG")" "3"
o="$(run 0)"
has "text: a repo" "$o" "acme/shop  3 commits on main since v2.3.0 (29 days ago), 2 pull requests"
has "text: a commit" "$o" "ccccccc  New cart (#44)"
has "text: never" "$o" "Never released (no release, no tag): acme/new"
has "markdown" "$(run 0 --markdown)" "| acme/shop | v2.3.0 (29 days) | 3 | #41, #44 |"
b="$(run 1 --repo acme/big)"
expect "over 250 commits: the newest first" "$(jq -c '[.repos[0].ahead, .repos[0].commits[0].title, .repos[0].commits[9].title]' <<<"$b")" '[320,"Change 320 (#320)","Change 311 (#311)"]'
expect "over 250: the pull requests are a minimum" "$(jq -c '[(.repos[0].pullRequests | length), .repos[0].pullRequests[0], .repos[0].pullRequestsAtLeast]' <<<"$b")" '[120,201,true]'
has "over 250: said in the text" "$(run 0 --repo acme/big)" "at least 120 pull requests"
has "over 250: and in markdown" "$(run 0 --repo acme/big --markdown)" "| 320 | at least: #201"
expect "below the limit nothing is a minimum" "$(jq -c '[.repos[] | select(.release != null) | .pullRequestsAtLeast]' <<<"$j")" "[false,false]"
run 1 --min x >/dev/null 2>&1; expect "a bad --min" "$?" "2"
run 1 --repo x >/dev/null 2>&1; expect "a bad --repo" "$?" "2"
exit "$fails"
