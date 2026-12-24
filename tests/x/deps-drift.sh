#!/bin/bash
# deploys deps-drift (lib/x-deps-drift.sh): npm packages on different majors across repos, with a stand-in gh and a
# stand-in project list (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
for a; do u="$a"; done
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop/contents/package.json) echo '{"dependencies":{"react":"^19.0.0","next":"15.1.0","zod":"^3.23.0","left-pad":"0.14.2"},"devDependencies":{"typescript":"~5.6.0"}}' ;;
  repos/acme/docs/contents/package.json) echo '{"dependencies":{"react":"^18.3.1","next":"^14.2.0","zod":"3.22.4","ui":"workspace:*","left-pad":"^0.13.0"},"devDependencies":{"typescript":"^4.9.5"}}' ;;
  repos/acme/blog/contents/package.json) echo '{"dependencies":{"react":"18.2.0","odd":"github:acme/odd","any":"*","@acme/kit":"^2.1.0"}}' ;;
  repos/acme/admin/contents/package.json) echo '{"dependencies":{"@acme/kit":"^3.0.0","react":">=19"}}' ;;
  repos/acme/neterr/contents/package.json) echo 'gh: error connecting to api.github.com' >&2; exit 1 ;;
  *) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"vercel\",\"name\":\"shop-staging\",\"repo\":\"acme/shop\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"repo\":\"acme/docs\"},
      {\"platform\":\"vercel\",\"name\":\"blog\",\"repo\":\"acme/blog\"},
      {\"platform\":\"vercel\",\"name\":\"admin\",\"repo\":\"acme/admin\"},
      {\"platform\":\"render\",\"name\":\"py\",\"repo\":\"acme/py\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_deps_drift_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "drifting packages, widest first" "$(jq -c '[.packages[] | [.package, .newest, (.majors | length), .behind]]' <<<"$j")" \
  '[["react","19",2,["acme/blog","acme/docs"]],["@acme/kit","3",2,["acme/blog"]],["left-pad","0.14",2,["acme/docs"]],["next","15",2,["acme/docs"]]]'
expect "react: repos and specs per major" "$(jq -c '.packages[0].majors' <<<"$j")" \
  '[{"major":"19","repos":["acme/admin","acme/shop"],"specs":[">=19","^19.0.0"]},{"major":"18","repos":["acme/blog","acme/docs"],"specs":["18.2.0","^18.3.1"]}]'
expect "zod on one major is not drift" "$(jq '[.packages[] | select(.package == "zod")] | length' <<<"$j")" "0"
expect "devDependencies only with --dev" "$(jq '[.packages[] | select(.package == "typescript")] | length' <<<"$j")" "0"
expect "--dev adds typescript" "$(run 1 --dev | jq -c '.packages[] | select(.package == "typescript") | [.newest, .behind]')" '["5",["acme/docs"]]'
expect "a shared repo is read once" "$(grep -c 'acme/shop/' "$GH_LOG")" "1"
expect "exit 0" "$rc" "0"
: > "$GH_LOG"; run 1 >/dev/null
expect "kept a day" "$(wc -l < "$GH_LOG" | tr -d ' ')" "0"
run 1 --refresh >/dev/null
expect "--refresh asks again, each repo once" "$(grep -c 'contents/package.json' "$GH_LOG")" "5"
expect "--package: one package on one major too" "$(run 1 --package zod | jq -c '.packages | map([.package, (.majors | length)])')" '[["zod",1]]'
o="$(run 0)"
has "text: package" "$o" "react  newest 19"
has "text: behind" "$o" "18  acme/blog, acme/docs  (18.2.0, ^18.3.1)"
m="$(run 0 --markdown)"
has "markdown: header" "$m" "| Package | Newest | Behind |"
has "markdown: a row" "$m" '| `next` | 15 | 14: acme/docs |'
run 1 --package 'Bad Name' >/dev/null 2>&1; expect "a bad package name" "$?" "2"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo '{"dependencies":{"react":"^19.0.0"}}'
G
has "no drift" "$(run 0 --refresh)" "No drift"
# A read that fails (network, rate limit, login) is not kept for a day and is no all-clear; a 404 is a real answer and is kept.
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
for a; do u="$a"; done
echo "$u" >> "$GH_LOG"
echo 'gh: error connecting to api.github.com' >&2; exit 1
G
cf="$(PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; echo "$CONFIG_DIR/deps-cache.json"')"; rm -f "$cf"
o="$(run 0)"; has "all reads failed: no all-clear" "$o" "no all-clear"; has "all reads failed: repos listed" "$o" "Could not read package.json of: acme/"
expect "failed reads are not cached" "$(jq -c 'keys' "$cf" 2>/dev/null || echo none)" "[]"
expect "failed reads: --json lists them" "$(run 1 | jq '.unreadable | length')" "5"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo 'gh: Not Found (HTTP 404)' >&2; exit 1
G
rm -f "$cf"; run 1 >/dev/null
expect "a 404 is a real answer and cached" "$(jq 'length' "$cf")" "5"
expect "a 404 is not unreadable" "$(run 1 | jq '.unreadable | length')" "0"
exit "$fails"
