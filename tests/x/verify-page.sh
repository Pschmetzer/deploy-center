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

[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
