#!/bin/bash
# deploys suggest-checks, off-check and unsigned: made-up code and a stand-in for gh.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
d="$tmp/site"; mkdir -p "$d/src/app/(shop)/pricing" "$d/src/app/blog/[slug]" "$d/src/app/admin" "$d/src/app/api/health" "$d/src/app/api/orders" "$d/node_modules/x/pages" "$d/server"
printf 'export default () => <main><h1 className="t">\n  Fresh bread daily</h1></main>\n' > "$d/src/app/page.tsx"
printf '<h1>{title}</h1>' > "$d/src/app/(shop)/pricing/page.tsx"; echo x > "$d/src/app/blog/[slug]/page.tsx"; echo x > "$d/src/app/admin/page.tsx"
echo x > "$d/src/app/api/health/route.ts"; echo x > "$d/src/app/api/orders/route.ts"; echo x > "$d/node_modules/x/pages/a.js"
echo "app.get('/healthz', ok); app.get('/users', all)" > "$d/server/main.js"
o="$(cli suggest-checks "$d" --json)"
expect "routes: health first, no parameter, admin or other API route" "$(jq -c '[.checks[].path]' <<<"$o")" '["/healthz","/api/health","/","/pricing"]'
expect "the text of a plain h1, none from a variable" "$(jq -c '[.checks[2:][].text]' <<<"$o")" '["Fresh bread daily",null]'
has "the command to use" "$(cli suggest-checks "$d")" "deploys verify <project> --path /healthz"
echo '{"vercel:docs":"/ok"}' > "$DEPLOYS_CONFIG/health-paths.json"; cli suggest-checks "$d" --save render:shop-api >/dev/null
expect "--save keeps the others" "$(jq -cS . "$DEPLOYS_CONFIG/health-paths.json")" '{"render:shop-api":"/healthz","vercel:docs":"/ok"}'
mkdir -p "$tmp/kit/src/routes/about" "$tmp/kit/src/pages/api"; echo x > "$tmp/kit/src/routes/+page.svelte"; echo x > "$tmp/kit/src/routes/about/+page.svelte"; echo '<h1>Hello there</h1>' > "$tmp/kit/src/pages/index.astro"; echo x > "$tmp/kit/src/pages/_app.tsx"
expect "SvelteKit and pages" "$(cli suggest-checks "$tmp/kit" --json | jq -c '[.checks[].path]')" '["/","/about"]'
mkdir "$tmp/none"; has "nothing known" "$(cli suggest-checks "$tmp/none")" "No route that this knows"

export DEPLOYS_LIB=1; . ./deploys; set +e
default_branch_of() { [ "$1" = acme/gone ] || echo main; }
gh() { case "$*" in
  *acme/web/branches/main/protection*) printf 'Vercel – web\ntests\n' ;; *acme/web/rules*) echo '[]' >/dev/null ;;
  *acme/api/branches*) return 1 ;; *acme/api/rules*"--jq"*) echo lint ;; *acme/api/rules*) echo '[]' ;;
  *acme/secret*) return 1 ;; *) return 1 ;; esac; }
json=1; o="$(x_off_check_main --repo acme/web --repo acme/api --repo acme/secret)"; rc=$?
expect "off-check: the trap, a fine one and one that cannot be read" "$rc:$(jq -c '[.repos[] | [.repo, .traps, .unread != null]]' <<<"$o")" '1:[["acme/web",["Vercel – web"],false],["acme/api",[],false],["acme/secret",[],true]]'
x_off_check_main --repo acme/api >/dev/null; expect "off-check: exit 0 when no host's check is required" "$?" 0
json=0; has "off-check: says what would happen" "$(x_off_check_main --repo acme/web)" "no pull request can be merged"

twin_side() { printf 'shop\tacme/web\tabc\tmain\n'; }
cmp='{"total_commits":2,"commits":[{"sha":"1111111aa","commit":{"message":"Good","author":{"name":"Kim"},"verification":{"verified":true}}},{"sha":"2222222bb","commit":{"message":"Oops\n\nx","author":{"name":"Kim"},"verification":{"verified":false,"reason":"unsigned"}}}]}'
gh() { echo "$cmp"; }
o="$(x_unsigned_main shop)"; expect "unsigned: exit 1" "$?" 1; has "unsigned: named" "$o" "2222222  Oops  (Kim, unsigned)"
cmp='{"total_commits":300,"commits":[{"sha":"1","commit":{"verification":{"verified":true}}}]}'; x_unsigned_main shop >/dev/null; expect "unsigned: not all read" "$?" 3
cmp='{"total_commits":0,"commits":[]}'; x_unsigned_main shop >/dev/null; expect "unsigned: nothing waits" "$?" 0
[ "$fails" = 0 ]
