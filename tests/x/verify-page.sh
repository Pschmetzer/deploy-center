#!/bin/bash
# deploys verify --blank-check, --console and --script (lib/verify-page.sh). Fake curl; no network.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_LIB=1
# shellcheck source=../../deploys
. ./deploys
set +e
mkdir -p "$tmp/bin"
resolve() { export PLAT=vercel PID=id-x PNAME=x; }
safe_arg() { :; }; team_on() { return 1; }; journal_add() { :; }; site_url_of() { echo "https://site.example.test"; }
SELF="$tmp/self"; printf '#!/bin/bash\nexit 0\n' > "$SELF"; chmod +x "$SELF"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=""; p=""; for a in "$@"; do [ "$p" = -o ] && o="$a"; p="$a"; done
[ -z "$o" ] || [ "$o" = /dev/null ] || cat "$PAGE" > "$o"
printf '%s' "${CODE:-200}"
C
chmod +x "$tmp/bin/curl"
PATH="$tmp/bin:$PATH"
vm() { ( verify_main verify x --tries 1 --no-rollback "$@" ) >"$tmp/out" 2>"$tmp/err"; echo "$?"; }

# The shape of a page: what a visitor reads, without scripts, styles and comments.
printf '<html><head><title> My\n Shop </title><style>p{a:b}</style></head><body><!-- <p>no</p> --><script>var a="<p>not read</p>";</script><p>Hello</p>\n<p>world&nbsp;!</p></body></html>' > "$tmp/small"
expect "title and visible text" "$(page_shape "$tmp/small" | jq -c '[.title, .text]')" '["My Shop",13]'
{ echo '<html><head><title>Shop</title></head><body>'; for i in $(seq 1 100); do echo "<p>product number $i, in stock</p>"; done; echo '</body></html>'; } > "$tmp/full"
echo '<html><head><title>Shop</title></head><body><div id="root"></div></body></html>' > "$tmp/white"

export PAGE="$tmp/full"
expect "the first run keeps the page" "$(vm --blank-check)" "0"
has "and says so" "$(cat "$tmp/err")" "first measure"
expect "the same page: nothing to say" "$(vm --blank-check)$(cat "$tmp/err" | grep -c Warning)" "00"
export PAGE="$tmp/white"
expect "an almost empty page does not fail the check" "$(vm --blank-check)" "0"
has "but is told" "$(cat "$tmp/err")" "almost empty"
has "with the figure" "$(cat "$tmp/err")" "characters, was"
json=1 vm --blank-check >/dev/null; expect "--json carries the reasons" "$(jq -c '[.healthy, .page.checked, (.page.blank | length > 0)]' "$tmp/out")" '[true,true,true]'
vm --blank-check >/dev/null; has "it stays told until accepted" "$(cat "$tmp/err")" "almost empty"
vm --blank-check --accept-page >/dev/null; vm --blank-check >/dev/null
expect "--accept-page takes the page as it is" "$(grep -c Warning "$tmp/err")" "0"
json=1 vm >/dev/null; expect "without the option no page key" "$(jq -c 'has("page")' "$tmp/out")" "false"
expect "a failing site is not looked at" "$(CODE=500 json=1 vm --blank-check) $(jq -c 'has("page")' "$tmp/out")" "2 false"

# --console: the browser is stood in for by a fake node that answers $ERRORS.
printf '#!/bin/bash\n[ -z "${NODE_FAILS:-}" ] || { echo "Error: no browser" >&2; exit 1; }\nprintf %%s "{\\"errors\\":$ERRORS}"\n' > "$tmp/bin/node"; chmod +x "$tmp/bin/node"
expect "--console without the browser driver checks nothing" "$(ERRORS='[]' vm --console)" "3"
has "and says how to get it" "$(cat "$tmp/err")" "site-walk setup"
mkdir -p "$DEPLOYS_CONFIG/site-walk/node_modules/playwright-core"
export PAGE="$tmp/full"
expect "the first look is kept, what is there now is not new" "$(ERRORS='["old"]' vm --console)$(grep -c Warning "$tmp/err")" "00"
expect "a new error does not fail the check" "$(ERRORS='["old","TypeError: x is undefined"]' vm --console)" "0"
has "but is told" "$(cat "$tmp/err")" "TypeError: x is undefined"
ERRORS='["old","new one"]' json=1 vm --console >/dev/null; expect "--json names only the new ones" "$(jq -c '.console.new' "$tmp/out")" '["new one"]'
ERRORS='["new one"]' vm --console --accept-page >/dev/null; ERRORS='["new one"]' vm --console >/dev/null
expect "--accept-page takes them" "$(grep -c Warning "$tmp/err")" "0"
expect "a browser that fails does not fail the check" "$(NODE_FAILS=1 ERRORS='[]' vm --console)" "0"
has "and is said" "$(cat "$tmp/err")" "could not be looked at"
rm "$tmp/bin/node"; hash -r

# The real script against a page of our own, where Node, Playwright and a browser are at hand.
core="$(node -e 'const p=require("path");console.log(p.dirname(require.resolve("playwright-core/package.json",{paths:[p.dirname(require.resolve("playwright/package.json"))]})))' 2>/dev/null)" || core=""
browser="${CHROME_PATH:-}"; [ -n "$browser" ] || { [ ! -x /opt/pw-browsers/chromium ] || browser=/opt/pw-browsers/chromium; }
if [ -n "$core" ] && [ -n "$browser" ]; then
  mkdir -p "$tmp/pw/node_modules" "$tmp/www"; ln -s "$core" "$tmp/pw/node_modules/playwright-core"
  echo '<html><body><script>console.error("order 4711 lost for a@b.example");fetch("/x",{method:"POST"});throw new TypeError("boom")</script></body></html>' > "$tmp/www/index.html"
  python3 -u -m http.server 0 --bind 127.0.0.1 --directory "$tmp/www" > "$tmp/server" 2>&1 & server=$!
  for _ in $(seq 1 50); do port="$(sed -n 's/.* port \([0-9]*\).*/\1/p' "$tmp/server")"; [ -z "$port" ] || break; sleep 0.1; done
  got="$(CHROME_PATH="$browser" node lib/verify-console.mjs "$tmp/pw" "http://127.0.0.1:$port/" 2>&1)"
  kill "$server"
  expect "real browser: page and console errors, numbers and addresses taken out" \
    "$(jq -c '[.errors[] | select(test("boom|order"))]' <<<"$got")" '["TypeError: boom","order N lost for <mail>"]'
else echo "skip: real browser (needs Node, Playwright and Chrome)"; fi

# --script: a click path of your own.
printf '#!/bin/bash\necho "clicked $DEPLOYS_PROJECT $DEPLOYS_URL"; exit "${PATH_RC:-0}"\n' > "$tmp/path.sh"; chmod +x "$tmp/path.sh"
expect "a click path that passes" "$(vm --script "$tmp/path.sh")" "0"
has "gets the project and the address" "$(cat "$tmp/err")" "clicked x https://site.example.test"
expect "one that fails fails the check" "$(PATH_RC=1 vm --script "$tmp/path.sh")" "2"
has "and is named" "$(cat "$tmp/out")" "the click path path.sh failed (exit 1)"
PATH_RC=1 json=1 vm --script "$tmp/path.sh" >/dev/null; expect "--json" "$(jq -c '[.healthy, .rolledBack, .script]' "$tmp/out")" '[false,false,{"healthy":false,"exit":1}]'
expect "a script that cannot run is not a failed site" "$(PATH_RC=127 json=1 vm --script "$tmp/path.sh") $(jq -r .reason "$tmp/out")" "3 script"
printf '#!/bin/bash\necho "Error: Cannot find module x"; exit 1\n' > "$tmp/nomod.sh"; chmod +x "$tmp/nomod.sh"
expect "nor one with a missing module" "$(vm --script "$tmp/nomod.sh")" "3"
expect "a missing file is said before anything is waited for" "$(vm --script "$tmp/none.sh")" "3"
expect "not run against a site that is down" "$(CODE=500 vm --script "$tmp/path.sh")$(grep -c clicked "$tmp/err")" "20"

[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
