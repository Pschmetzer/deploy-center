#!/bin/bash
# deploys pr-lead (lib/x-pr-lead.sh): one pull request's way, with stand-ins for deploys and gh and a made-up journal.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'S'
#!/bin/bash
case "$1 ${2:-}" in
  "list --json") echo '[{"platform":"vercel","name":"shop","repo":"acme/shop"},{"platform":"netlify","name":"shop-docs","repo":"acme/shop"},{"platform":"render","name":"api","repo":"acme/shop"}]' ;;
esac
S
chmod +x "$tmp/self"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case "$*" in
  *acme/shop/pulls/42*) echo '{"title":"New cart","state":"closed","createdAt":"2026-12-08T09:05:00Z","mergedAt":"2026-12-10T09:05:00Z","author":"ana"}' ;;
  *acme/shop/pulls/44*) echo '{"title":"Still open","state":"open","createdAt":"2026-12-12T09:00:00Z","mergedAt":null,"author":"ben"}' ;;
  *other/repo/pulls/1*) echo '{"title":"Elsewhere","state":"closed","createdAt":"2026-12-01T09:00:00Z","mergedAt":"2026-12-01T10:00:00Z","author":null}' ;;
esac
G
chmod +x "$tmp/bin/gh"
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-12-10T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":42,"title":"New cart"}]}
{"at":"2026-12-10T10:05:00Z","platform":"Vercel","name":"shop","result":"live"}
{"at":"2026-12-10T11:00:00Z","platform":"Netlify","name":"shop-docs","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":42,"title":"New cart"}]}
{"at":"2026-12-10T11:02:00Z","platform":"Netlify","name":"shop-docs","result":"failed"}
{"at":"2026-12-11T09:00:00Z","platform":"Netlify","name":"shop-docs","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":42,"title":"New cart"},{"n":43,"title":"Docs"}]}
{"at":"2026-12-11T09:04:00Z","platform":"Netlify","name":"shop-docs","result":"live"}
J
run() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_pr_lead_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1 '#42')"
expect "opened, merged and the wait" "$(jq -c '[.title, .mergeWait]' <<<"$j")" '["New cart",172800]'
expect "per project, live first; a failed start does not count" "$(jq -c '.projects | map([.project, .liveWait])' <<<"$j")" '[["shop",3600],["shop-docs",86340],["api",null]]'
o="$(run 0 '#42')"
has "text: heading" "$o" "acme/shop#42  New cart  by ana"
has "text: merged" "$o" "merged  2026-12-10 09:05 UTC  (2.0d after opening)"
has "text: live" "$o" "live    shop (vercel) 2026-12-10 10:05 UTC  (1.0h after the merge)"
has "text: the second" "$o" "shop-docs (netlify) 2026-12-11 09:04 UTC  (24.0h after the merge)"
has "text: not live" "$o" "api (render): not live yet (by the journal)"
# A project of the same name on another platform does not take the live line of this one (round 63).
cat > "$tmp/self2" <<'S'
#!/bin/bash
[ "$1 ${2:-}" = "list --json" ] && echo '[{"platform":"vercel","name":"web","repo":"acme/shop"},{"platform":"netlify","name":"web","repo":"acme/shop"}]'
S
chmod +x "$tmp/self2"
printf '%s\n' '{"at":"2026-12-10T10:00:00Z","platform":"Vercel","name":"web","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":42}]}' '{"at":"2026-12-10T10:05:00Z","platform":"Vercel","name":"web","result":"live"}' >> "$DEPLOYS_JOURNAL"
j="$(PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=1; x_pr_lead_main "#42"' _ "$tmp/self2")"
expect "same name: only its own platform is live" "$(jq -c '.projects | map([.platform, (.liveAt != null)])' <<<"$j")" '[["vercel",true],["netlify",false]]'
has "not merged" "$(run 0 acme/shop#44)" "not merged yet"
expect "owner/name#n names the repo" "$(run 1 other/repo#1 | jq -c '[.repo, .projects]')" '["other/repo",[]]'
has "markdown" "$(run 0 '#42' --markdown)" "## acme/shop#42 New cart"
run 0 'shop' >/dev/null 2>&1; expect "not a pull request" "$?" "2"
run 0 >/dev/null 2>&1; expect "nothing asked" "$?" "2"
has "no answer" "$(run 0 '#7' 2>&1)" "GitHub did not answer for acme/shop#7"
has "more lists it" "$(cli more)" "pr-lead"
exit "$fails"
