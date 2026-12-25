#!/bin/bash
# deploys stale-previews (lib/x-stale-previews.sh): previews of merged or closed PRs and old ones, with stand-ins
# for deploys (the host reads) and for gh (the PR states).
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000
cat > "$tmp/self" <<'S'
#!/bin/bash
case "$1 ${2:-} ${3:-}" in
  "list --json ") echo '[{"platform":"vercel","name":"shop","repo":"acme/shop"},{"platform":"cloudflare","name":"docs","repo":null},{"platform":"render","name":"api","repo":"acme/api"}]' ;;
  "vercel previews shop") echo '[{"id":"d1","pr":"42","branch":"feat-cart","url":"https://shop-feat-cart.example.dev","phase":"ready","at":1789990000},
    {"id":"d2","pr":"41","branch":"fix-tax","url":"https://shop-fix-tax.example.dev","phase":"ready","at":1789900000},
    {"id":"d3","pr":40,"branch":"old-idea","url":"https://shop-old-idea.example.dev","phase":"ready","at":1788000000},
    {"id":"d4","pr":"39","branch":"long-pr","url":"https://shop-long-pr.example.dev","phase":"ready","at":1780000000}]' ;;
  "cloudflare previews docs") echo '[{"id":"c1","branch":"next","url":"https://next.docs.example.dev","phase":"ready","at":1789000000},
    {"id":"c2","branch":"draft","url":"https://draft.docs.example.dev","phase":"ready","at":1780000000}]' ;;
esac
S
chmod +x "$tmp/self"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$*" in
  *pulls/42*) echo open ;;
  *pulls/41*) echo merged ;;
  *pulls/40*) echo closed ;;
  *pulls/39*) echo open ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_stale_previews_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1 2>/dev/null)"
expect "merged, closed and old ones, oldest first" "$(jq -c 'map([.project, .pr // .branch, .why])' <<<"$j")" '[["docs","draft","old"],["shop","40","closed"],["shop","41","merged"]]'
expect "an open PR is never stale, however old" "$(jq -c 'map(select(.pr == "39")) | length' <<<"$j")" "0"
expect "days" "$(jq -c 'map(.days)' <<<"$j")" "[115,23,1]"
expect "each PR asked once" "$(grep -c 'pulls/' "$GH_LOG")" "4"
: > "$GH_LOG"; run 1 >/dev/null 2>&1; run 1 >/dev/null 2>&1
expect "no gh call for a project without a repo" "$(grep -c docs "$GH_LOG")" "0"
expect "--days 10 adds the docs preview of 11 days" "$(run 1 --days 10 2>/dev/null | jq -c 'map(.pr // .branch)')" '["draft","40","next","41"]'
expect "--project" "$(run 1 --project docs 2>/dev/null | jq -c 'map(.project) | unique')" '["docs"]'
o="$(run 0 2>/dev/null)"
has "text: heading" "$o" "Previews to tidy up (3):"
has "text: merged" "$o" "shop (vercel)  fix-tax  PR #41 is merged"
has "text: old" "$o" "docs (cloudflare)  draft  untouched since 115d ago"
has "text: deletes nothing" "$o" "Nothing was deleted"
has "none" "$(run 0 --project nothing 2>/dev/null)" "No stale preview"
run 0 --days 0 >/dev/null 2>&1; expect "--days 0 is refused" "$?" "2"
run 0 --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
# gh without an answer (not logged in, offline): only the age counts. Never the real gh.
mkdir -p "$tmp/nogh"; printf '#!/bin/bash\nexit 4\n' > "$tmp/nogh/gh"; chmod +x "$tmp/nogh/gh"
expect "gh without an answer: an old PR preview is unknown, not removable" "$(PATH="$tmp/nogh:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=1; x_stale_previews_main' _ "$tmp/self" 2>/dev/null | jq -c 'map([.pr // .branch, .why])')" '[["39","unknown"],["draft","old"],["40","unknown"]]'
o="$(PATH="$tmp/nogh:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=0; x_stale_previews_main' _ "$tmp/self" 2>/dev/null)"
has "text: only the one without a PR can go" "$o" "Previews to tidy up (1):"
has "text: unknown apart" "$o" "State unknown (2):"
has "text: unknown names the PR" "$o" "PR #39, untouched since"
has "more lists it" "$(cli more)" "stale-previews"
exit "$fails"
