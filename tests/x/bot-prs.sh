#!/bin/bash
# deploys bot-prs (lib/x-bot-prs.sh): open bot pull requests per repo with their checks, with a stand-in gh (it prints
# what --jq would) and a stand-in project list (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
u="$2"; [ "$u" = --paginate ] && u="$3"
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop/pulls\?*) cat <<'J'
{"number":12,"title":"Bump lodash from 4.17.20 to 4.17.21","bot":"dependabot[bot]","created":"2026-10-01T10:00:00Z","draft":false,"url":"https://github.com/acme/shop/pull/12","sha":"aaaaaaa1"}
{"number":15,"title":"Update dependency next to v15","bot":"renovate[bot]","created":"2026-11-28T10:00:00Z","draft":false,"url":"https://github.com/acme/shop/pull/15","sha":"bbbbbbb2"}
{"number":16,"title":"Lock file maintenance","bot":"renovate[bot]","created":"2026-11-29T10:00:00Z","draft":true,"url":"https://github.com/acme/shop/pull/16","sha":"ccccccc3"}
J
  ;;
  repos/acme/api/pulls\?*) echo '{"number":3,"title":"Bump pillow","bot":"dependabot[bot]","created":"2026-11-25T00:00:00Z","draft":false,"url":"https://github.com/acme/api/pull/3","sha":"ddddddd4"}' ;;
  repos/acme/clean/pulls\?*) : ;;
  repos/acme/shop/commits/aaaaaaa1/*) printf 'success\nskipped\n' ;;
  repos/acme/shop/commits/bbbbbbb2/*) printf 'success\nfailure\n' ;;
  repos/acme/shop/commits/ccccccc3/*) printf 'in_progress\n' ;;
  repos/acme/api/commits/ddddddd4/check-runs*) : ;;
  repos/acme/api/commits/ddddddd4/status) [ -z "$BP_STATUS" ] || echo "$BP_STATUS" ;;
  *) echo 'Not Found' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"vercel\",\"name\":\"shop-staging\",\"repo\":\"acme/shop\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"netlify\",\"name\":\"clean\",\"repo\":\"acme/clean\"},
      {\"platform\":\"vercel\",\"name\":\"closed\",\"repo\":\"acme/closed\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_bot_prs_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "repos with bot pull requests, most first" "$(jq -c '[.repos[] | [.repo, .open]]' <<<"$j")" '[["acme/shop",3],["acme/api",1]]'
expect "oldest first, with checks and age" "$(jq -c '[.repos[0].prs[] | [.number, .ageDays, .ci, .stale]]' <<<"$j")" '[[12,59,"green",true],[15,1,"failing",false],[16,0,"pending",false]]'
expect "no check runs" "$(jq -r '.repos[1].prs[0].ci' <<<"$j")" "none"
expect "totals; a green draft is not counted green" "$(jq -c '[.open, .green, .failing, .stale]' <<<"$j")" "[4,1,1,1]"
expect "the projects on one repo" "$(jq -c '.repos[0].projects' <<<"$j")" '["vercel:shop","vercel:shop-staging"]'
expect "unreadable and without a repo" "$(jq -c '[.unreadable, .noRepo]' <<<"$j")" '[["acme/closed"],1]'
expect "always exit 0" "$rc" "0"
expect "each repo's pull requests read once" "$(grep -c '^repos/acme/shop/pulls' "$GH_LOG")" "1"
expect "a failing commit status counts" "$(BP_STATUS=error run 1 | jq -r '.repos[1].prs[0].ci')" "failing"
cp "$tmp/bin/gh" "$tmp/gh.ok"
sed 's|^  repos/acme/shop/commits/aaaaaaa1/\*).*|  repos/acme/shop/commits/aaaaaaa1/check-runs*) exit 1 ;;\
  repos/acme/shop/commits/aaaaaaa1/status) echo success ;;|' "$tmp/gh.ok" > "$tmp/bin/gh"
expect "check runs that cannot be read are not green" "$(run 1 | jq -r '.repos[0].prs[0].ci')" "pending"
cp "$tmp/gh.ok" "$tmp/bin/gh"
expect "--stale 0" "$(run 1 --stale 0 | jq .stale)" "3"
expect "bp_ci" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; bp_ci "$(printf "success\nneutral\n")"; bp_ci ""; bp_ci "$(printf "SUCCESS\ncancelled\n")"; bp_ci error' | tr '\n' ' ')" "green none failing failing "
o="$(run 0)"
has "text: heading" "$o" "Open bot pull requests: 4 (1 green, 1 failing, 1 older than 30 days)"
has "text: repo" "$o" "acme/shop  3 pull requests, oldest 59 days  (vercel:shop, vercel:shop-staging)"
has "text: a pull request" "$o" "#12  59d  green STALE  Bump lodash from 4.17.20 to 4.17.21  [dependabot]"
has "text: draft" "$o" "#16  0d  pending draft  Lock file maintenance  [renovate]"
has "text: unreadable" "$o" "Not readable (no access): acme/closed"
has "text: advice" "$o" "merge them in GitHub"
run 1 --stale x >/dev/null 2>&1; expect "--stale takes a number" "$?" "2"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
