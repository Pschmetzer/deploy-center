#!/bin/bash
# deploys preview-links (lib/x-preview-links.sh): preview addresses across projects, with a stand-in deploys for the reads.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000
cat > "$tmp/self" <<'S'
#!/bin/bash
case "$1 ${2:-} ${3:-}" in
  "list --json ") echo '[{"platform":"Vercel","name":"shop"},{"platform":"vercel","name":"blog"},{"platform":"render","name":"api"},{"platform":"vercel","name":"broken"},{"platform":"fly","name":"worker"}]' ;;
  "vercel previews shop") echo '[{"id":"d3","pr":"42","branch":"feat-cart","url":"https://shop-feat-cart.example.dev","phase":"ready","at":1789996400},
    {"id":"d2","pr":"41","branch":"fix-tax","url":"https://shop-fix-tax.example.dev","phase":"failed","at":1789999000},
    {"id":"d1","pr":"40","branch":"old","url":"https://shop-old.example.dev","phase":"ready","at":1789000000}]' ;;
  "vercel previews blog") echo '[{"id":"b1","pr":42,"branch":"feat-cart","url":"https://blog-feat-cart.example.dev","phase":"building","at":1789999800}]' ;;
  "vercel previews broken") echo 'not json' ;;
  "render previews api") echo '[]' ;;
  "fly previews worker") : > "${0%/*}/asked-fly"; exit 9 ;;   # Fly has no previews: must not be asked
esac
S
chmod +x "$tmp/self"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_preview_links_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1 2>/dev/null)"
expect "default: the newest ready preview per project" "$(jq -c 'map([.project, .pr, .url])' <<<"$j")" '[["shop","42","https://shop-feat-cart.example.dev"]]'
expect "--pr: that pull request everywhere, newest first" "$(run 1 --pr 42 2>/dev/null | jq -c 'map([.project, .phase])')" '[["blog","building"],["shop","ready"]]'
expect "--pr takes #42 too" "$(run 1 --pr '#42' 2>/dev/null | jq length)" "2"
expect "--branch" "$(run 1 --branch fix-tax 2>/dev/null | jq -c 'map(.project + " " + .phase)')" '["shop failed"]'
expect "--all: every ready one" "$(run 1 --all 2>/dev/null | jq -c 'map(.url)')" '["https://shop-feat-cart.example.dev","https://shop-old.example.dev"]'
expect "--project" "$(run 1 --project vercel:blog --pr 42 2>/dev/null | jq -c 'map(.project)')" '["blog"]'
has "--count-unreadable counts it for the app" "$(run 1 --count-unreadable 2>/dev/null)" '"unreadable":1'
has "an unreadable answer is said" "$(run 1 2>&1 >/dev/null)" "Could not read the previews of vercel:broken"
# A file, not a message: preview-links throws the stand-in's stderr away.
if [ -e "$tmp/asked-fly" ]; then fail "a host without previews was asked"; else ok "a host without previews was not asked"; fi
o="$(run 0 --pr 42 2>/dev/null)"
has "text: heading" "$o" "Previews of PR #42 (2):"
has "text: phase and age" "$o" "blog (vercel)  PR #42  feat-cart  [building]  3m ago"
has "text: the address" "$o" "    https://shop-feat-cart.example.dev"
m="$(run 0 --pr 42 --markdown 2>/dev/null)"
has "markdown: a list to paste" "$m" "- **shop** (vercel): https://shop-feat-cart.example.dev — PR #42"
has "markdown: not ready says so" "$m" "(building)"
has "nothing found" "$(run 0 --pr 7 2>/dev/null)" "No preview of PR #7."
# a number is per repo: two repos with a #42 are not mixed
sed 's/{"platform":"Vercel","name":"shop"}/{"platform":"Vercel","name":"shop","repo":"acme\/shop"}/; s/{"platform":"vercel","name":"blog"}/{"platform":"vercel","name":"blog","repo":"acme\/blog"}/' "$tmp/self" > "$tmp/two"; chmod +x "$tmp/two"
two() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json=1; x_preview_links_main "$@"' _ "$tmp/two" "$@"; }
o="$(two --pr 42 2>&1)"; rc=$?
expect "two repos: nothing listed, exit 2" "$rc" "2"
has "two repos: they are named" "$o" "several repos (acme/blog, acme/shop)"
expect "--repo takes one" "$(two --pr 42 --repo Acme/Shop 2>/dev/null | jq -c 'map([.project, .repo])')" '[["shop","acme/shop"]]'
expect "owner/name#42 does too" "$(two --pr 'acme/blog#42' 2>/dev/null | jq -c 'map(.project)')" '["blog"]'
expect "without --pr every repo is listed" "$(two 2>/dev/null | jq -c 'map(.project)')" '["shop"]'
two --repo nope >/dev/null 2>&1; expect "--repo takes owner/name" "$?" "2"
run 0 --pr abc >/dev/null 2>&1; expect "--pr takes a number" "$?" "2"
run 0 --pr 1 --branch x >/dev/null 2>&1; expect "--pr and --branch together are refused" "$?" "2"
run 0 --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
# plinks_from: Firebase channels named pr<n>-<branch> count as that pull request; previews without an address are left out
rows='[{"platform":"firebase","name":"docs","previews":[{"id":"pr42-feat-cart","pr":null,"branch":null,"url":"https://docs--pr42.example.app","phase":"ready","at":5},{"id":"x","pr":null,"branch":"y","url":null,"phase":"ready","at":9}]}]'
pf() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; plinks_from "$@"' _ "$@"; }
expect "firebase channel as PR" "$(pf "$rows" 42 "" 0 | jq -c 'map([.project, .pr])')" '[["docs","42"]]'
expect "no address, not listed" "$(pf "$rows" "" "" 1 | jq length)" "1"
expect "ago" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; plinks_ago 1789990000 1790000000; plinks_ago 1789000000 1790000000'| tr '\n' ' ')" "2h ago 11d ago "
o="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; plinks_print "$1" 0 ready' _ '[{"project":"docs","platform":"cloudflare","pr":null,"branch":"next","url":"https://next.docs.example.dev","phase":"ready","at":0}]')"
has "text: a preview without a PR keeps its columns" "$o" "docs (cloudflare)  next"
has "text: and its address" "$o" "    https://next.docs.example.dev"
has "more lists it" "$(cli more)" "preview-links"
exit "$fails"
