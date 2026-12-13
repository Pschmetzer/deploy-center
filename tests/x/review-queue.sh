#!/bin/bash
# deploys review-queue (lib/x-review-queue.sh): open PRs with a ready preview, with stand-ins for deploys and gh.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/self" <<'S'
#!/bin/bash
case "$1 ${2:-} ${3:-}" in
  "list --json ") echo '[{"platform":"vercel","name":"shop","repo":"acme/shop"},{"platform":"netlify","name":"shop-docs","repo":"acme/shop"},{"platform":"vercel","name":"blog","repo":"me/blog"},{"platform":"cloudflare","name":"wiki","repo":null}]' ;;
  "vercel previews shop") echo '[{"id":"d1","pr":"42","branch":"feat-cart","url":"https://shop-feat-cart.example.dev","phase":"ready","at":20},
    {"id":"d0","pr":"42","branch":"feat-cart","url":"https://shop-feat-cart-old.example.dev","phase":"ready","at":10},
    {"id":"d2","pr":"43","branch":"wip","url":"https://shop-wip.example.dev","phase":"building","at":30},
    {"id":"d3","pr":"41","branch":"merged","url":"https://shop-merged.example.dev","phase":"ready","at":5}]' ;;
  "netlify previews shop-docs") echo '[{"id":"n1","pr":42,"branch":"feat-cart","url":"https://deploy-preview-42--shop-docs.example.app","phase":"ready","at":21}]' ;;
  "vercel previews blog") echo '[{"id":"b1","pr":"7","branch":"draft-post","url":"https://blog-draft-post.example.dev","phase":"ready","at":9}]' ;;
  "cloudflare previews wiki") echo '[]' ;;
esac
S
chmod +x "$tmp/self"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$*" in
  *acme/shop/pulls*) echo '[{"number":42,"title":"New cart","user":{"login":"ana"},"draft":false,"updated_at":"2026-12-10T10:00:00Z","html_url":"https://github.com/acme/shop/pull/42"},
    {"number":43,"title":"Work in progress","user":{"login":"ben"},"draft":true,"updated_at":"2026-12-12T10:00:00Z","html_url":"https://github.com/acme/shop/pull/43"}]' ;;
  *me/blog/pulls*) echo '[{"number":7,"title":"A draft post","user":{"login":"me"},"draft":true,"updated_at":"2026-12-11T10:00:00Z","html_url":"https://github.com/me/blog/pull/7"}]' ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_review_queue_main "$@"' _ "$tmp/self" "$@"; }
j="$(run 1 2>/dev/null)"
expect "open PRs with a ready preview, newest first" "$(jq -c 'map("\(.repo)#\(.number)")' <<<"$j")" '["me/blog#7","acme/shop#42"]'
expect "every project's newest preview of the PR" "$(jq -c '.[1].previews | map([.project, .url])' <<<"$j")" '[["shop-docs","https://deploy-preview-42--shop-docs.example.app"],["shop","https://shop-feat-cart.example.dev"]]'
expect "title, author, draft" "$(jq -c '.[0] | [.title, .author, .draft]' <<<"$j")" '["A draft post","me",true]'
expect "each repo asked once" "$(grep -c 'acme/shop/pulls' "$GH_LOG")" "1"
expect "--all: also the PR still building" "$(run 1 --all 2>/dev/null | jq -c 'map(.number)')" '["43","7","42"]'
expect "--all: no preview yet" "$(run 1 --all 2>/dev/null | jq -c '.[0].previews')" "[]"
expect "--no-drafts" "$(run 1 --no-drafts 2>/dev/null | jq -c 'map(.number)')" '["42"]'
expect "--project" "$(run 1 --project blog 2>/dev/null | jq -c 'map(.repo)')" '["me/blog"]'
o="$(run 0 2>/dev/null)"
has "text: heading" "$o" "Review queue (2):"
has "text: the PR" "$o" "acme/shop#42  New cart  by ana"
has "text: a preview" "$o" "    shop (vercel)  https://shop-feat-cart.example.dev"
has "text: draft" "$o" "[draft]"
m="$(run 0 --markdown 2>/dev/null)"
has "markdown: the PR as a link" "$m" "- [acme/shop#42](https://github.com/acme/shop/pull/42) New cart — @ana"
has "markdown: a preview" "$m" "  - shop-docs: https://deploy-preview-42--shop-docs.example.app"
has "markdown: no preview yet with --all" "$(run 0 --all --markdown 2>/dev/null)" "  - no preview yet"
has "nothing" "$(run 0 --project wiki 2>/dev/null)" "Nothing to review"
run 0 --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
mkdir -p "$tmp/nogh"; printf '#!/bin/bash\nexit 4\n' > "$tmp/nogh/gh"; chmod +x "$tmp/nogh/gh"
expect "gh without an answer: nothing" "$(PATH="$tmp/nogh:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=1; x_review_queue_main' _ "$tmp/self" 2>/dev/null)" "[]"
has "more lists it" "$(cli more)" "review-queue"
exit "$fails"
