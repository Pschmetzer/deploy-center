#!/bin/bash
# deploys is-live (lib/x-is-live.sh): commits and pull requests against what is live, with stand-ins for deploys and gh.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'S'
#!/bin/bash
if [ -n "${LIST_FAILS:-}" ]; then echo "Error: could not read vercel: token expired" >&2; [ "$LIST_FAILS" = all ] && { echo '[]'; exit 1; }; fi
case "$1 ${2:-}" in
  "list --json") echo '[{"platform":"vercel","name":"shop","repo":"acme/shop","lastSha":"bbbbbbbbbbbbbbbb"},{"platform":"netlify","name":"shop-docs","repo":"acme/shop","lastSha":"aaaaaaaaaaaaaaaa"},{"platform":"vercel","name":"blog","repo":"me/blog","lastSha":"cccccccccccccccc"},{"platform":"render","name":"api","repo":"acme/shop","lastSha":null},{"platform":"vercel","name":"norepo","repo":null}]' ;;
esac
[ -z "${LIST_FAILS:-}" ] || exit 1
S
chmod +x "$tmp/self"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$*" in
  *"acme/shop/compare/1234567abc...bbbbbbbbbbbbbbbb"*) echo '{"status":"ahead","behind_by":0,"base_commit":{"commit":{"committer":{"date":"2026-12-10T10:00:00Z"}}}}' ;;
  *"acme/shop/compare/1234567abc...aaaaaaaaaaaaaaaa"*) echo '{"status":"behind","behind_by":3,"base_commit":{"commit":{"committer":{"date":"2026-12-10T10:00:00Z"}}}}' ;;
  *"me/blog/compare/1234567abc"*) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  *"acme/shop/pulls/42"*) echo 'true 1234567abc' ;;
  *"acme/shop/pulls/43"*) echo 'false ' ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-12-09T09:00:00Z","platform":"Vercel","name":"shop","result":"live"}
{"at":"2026-12-10T11:30:00Z","platform":"Vercel","name":"shop","result":"failed"}
{"at":"2026-12-10T12:05:00Z","platform":"Vercel","name":"shop","result":"live"}
{"at":"2026-12-11T08:00:00Z","platform":"Vercel","name":"shop","result":"live"}
J
run() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_is_live_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1 1234567ABC)"; rc=$?
expect "per project that holds it" "$(jq -c '.projects | map([.project, .state])' <<<"$j")" '[["shop","live"],["shop-docs","waiting"],["api","unknown"]]'
expect "live since: the first deploy after the commit, from the journal" "$(jq -r '.projects[0].liveSince' <<<"$j")" "2026-12-10 12:05 UTC"
expect "behind by" "$(jq -r '.projects[1].behindBy' <<<"$j")" "3"
expect "another repo's commit is left out" "$(jq -c '.projects | map(.repo) | unique' <<<"$j")" '["acme/shop"]'
expect "exit 1 while one is not live" "$rc" "1"
expect "--project shop: live, exit 0" "$(run 1 1234567abc --project shop | jq -r '.projects[0].state'; echo "rc=${PIPESTATUS[0]}")" "live
rc=0"
o="$(run 0 1234567abc)"
has "text: live" "$o" "shop (vercel)  LIVE since 2026-12-10 12:05 UTC"
has "text: waiting names the command" "$o" "shop-docs (netlify)  not live yet — waits: deploys deploy netlify:shop-docs"
has "text: unknown" "$o" "api (render)  unknown"
j="$(run 1 '#42' --repo acme/shop)"
expect "a PR: its merge commit" "$(jq -c '[.pr, .commit, (.projects | length)]' <<<"$j")" '["42","1234567abc",3]'
has "a PR not merged" "$(run 0 --pr 43 --repo acme/shop)" "acme/shop#43 is not merged"
run 0 '#42' >/dev/null 2>&1; expect "a PR without a repo while there are two" "$?" "2"
expect "a PR with --project picks the repo" "$(run 1 '#42' --project blog 2>/dev/null | jq -r .repo)" "me/blog"
run 0 xyz >/dev/null 2>&1; expect "not a commit" "$?" "2"
run 0 >/dev/null 2>&1; expect "nothing asked" "$?" "2"
run 0 --repo nope >/dev/null 2>&1; expect "a bad repo" "$?" "2"
has "no project in that repo" "$(run 0 1234567abc --repo x/y 2>&1)" "No project with a GitHub repo"
run 1 1234567abc --exit-zero >/dev/null; expect "--exit-zero" "$?" "0"
has "more lists it" "$(cli more)" "is-live"
# live since: a project of the same name on another platform does not count (round 61).
printf '%s\n' '{"at":"2026-12-10T11:00:00Z","platform":"Netlify","name":"shop","result":"live"}' >> "$DEPLOYS_JOURNAL"
expect "live since: only lines of its platform" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; islive_since shop 2026-12-10T10:00:00Z vercel')" "2026-12-10 12:05 UTC"
expect "live since: the other platform" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; islive_since shop 2026-12-10T10:00:00Z netlify')" "2026-12-10 11:00 UTC"
o="$(LIST_FAILS=all run 0 1234567abc 2>&1)"; rc=$?
expect "list failed: exit 1" "$rc" "1"
has "list failed: said apart from no project" "$o" "Could not read the projects (deploys list): could not read vercel: token expired. Check: deploys doctor"
o="$(LIST_FAILS=part run 0 1234567abc --project shop 2>&1)"
has "a part of the list failed: still answered" "$o" "LIVE"
has "a part of the list failed: warned" "$o" "Not all projects could be read"
exit "$fails"
