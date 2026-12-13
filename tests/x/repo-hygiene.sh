#!/bin/bash
# deploys repo-hygiene (lib/x-repo-hygiene.sh): the files every repo should have, with a stand-in gh (it prints what
# --jq would) and a stand-in project list (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
u="$2"
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop) echo '{"private":false,"archived":false}' ;;
  repos/acme/shop/contents/) echo '["README.md","LICENSE","package.json",".gitignore","src"]' ;;
  repos/acme/shop/contents/.github) echo '["dependabot.yml","workflows"]' ;;
  repos/acme/shop/contents/docs) echo 'Not Found' >&2; exit 1 ;;
  repos/acme/api) echo '{"private":true,"archived":false}' ;;
  repos/acme/api/contents/) echo '["readme.rst","renovate.json"]' ;;
  repos/acme/api/contents/.github) echo 'Not Found' >&2; exit 1 ;;
  repos/acme/api/contents/docs) echo '["CODEOWNERS"]' ;;
  repos/acme/full) echo '{"private":false,"archived":false}' ;;
  repos/acme/full/contents/) echo '["README.md","LICENSE.txt",".gitignore"]' ;;
  repos/acme/full/contents/.github) echo '["SECURITY.md","CODEOWNERS","dependabot.yaml"]' ;;
  repos/acme/full/contents/docs) echo 'Not Found' >&2; exit 1 ;;
  repos/acme/old) echo '{"private":false,"archived":true}' ;;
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
      {\"platform\":\"netlify\",\"name\":\"full\",\"repo\":\"acme/full\"},
      {\"platform\":\"netlify\",\"name\":\"old\",\"repo\":\"acme/old\"},
      {\"platform\":\"vercel\",\"name\":\"closed\",\"repo\":\"acme/closed\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_repo_hygiene_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
rp() { jq -c --arg r "$1" '.repos[] | select(.repo == $r) | [.checked, [.missing[].key]]' <<<"$j"; }
expect "a public repo missing two" "$(rp acme/shop)" '[6,["security","codeowners"]]'
expect "a private repo is not asked for LICENSE or SECURITY.md; docs/ counts" "$(rp acme/api)" '[4,["gitignore"]]'
expect "complete, .github and other spellings" "$(rp acme/full)" '[6,[]]'
expect "the most missing first" "$(jq -c '[.repos[].repo]' <<<"$j")" '["acme/shop","acme/api","acme/full"]'
expect "archived, unreadable, no repo" "$(jq -c '[.archived, .unreadable, .noRepo, .complete]' <<<"$j")" '[["acme/old"],["acme/closed"],1,1]'
expect "an archived repo's files are not read" "$(grep -c '^repos/acme/old/contents' "$GH_LOG")" "0"
expect "exit 0" "$rc" "0"
: > "$GH_LOG"
expect "--repo" "$(run 1 --repo acme/full | jq -c '[.repos[].repo, .noRepo]')" '["acme/full",0]'
expect "--repo reads only that repo" "$(grep -vc '^repos/acme/full' "$GH_LOG")" "0"
o="$(run 0)"
has "text: heading" "$o" "Repo hygiene, the repos missing most first (1 of 3 complete):"
has "text: missing" "$o" "acme/shop  4/6  missing: SECURITY.md, CODEOWNERS"
has "text: private" "$o" "acme/api (private)  3/4  missing: .gitignore"
has "text: complete" "$o" "acme/full  6/6  complete"
has "text: archived" "$o" "Archived, skipped: acme/old"
has "text: unreadable" "$o" "Not readable (no access): acme/closed"
run 1 --repo nope >/dev/null 2>&1; expect "--repo takes owner/name" "$?" "2"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
