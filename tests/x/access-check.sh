#!/bin/bash
# deploys access-check (lib/x-access-check.sh): unnamed links, buttons and fields, zoom, headings, with a stand-in curl
# and a stand-in project list (all_json). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin" "$tmp/pages"
cat > "$tmp/pages/shop.html" <<'H'
<html lang="en"><head><meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1"></head><body>
<a href="/">Home</a>
<a href="/cart"><svg viewBox="0 0 1 1"><path d="M0"/></svg></a>
<a href="/search" aria-label="Search"><svg></svg></a>
<a href="/profile"><img src="/me.png" alt="Profile"></a>
<a name="anchor"></a>
<button type="button"><svg></svg></button>
<button>Buy</button>
<button><svg><title>Close</title></svg></button>
<h1>Shop</h1><h2>New</h2><h4>Deals</h4><h1>Again</h1>
<form>
<label for="email">Email</label><input id="email" name="email" type="email">
<input name="q" placeholder="Search">
<label>Name <input name="name"></label>
<input type="hidden" name="csrf"><input type="submit" value="Go">
<select name="size"><option>S</option></select>
<textarea aria-label="Note"></textarea>
</form>
<iframe src="/map"></iframe><iframe src="/v" title="Video"></iframe>
</body></html>
H
cat > "$tmp/pages/docs.html" <<'H'
<html><head><meta name="viewport" content="width=device-width, initial-scale=1"></head><body>
<h1>Docs</h1><h2>Start</h2><h3>Install</h3>
<a href="/guide">Guide</a><button aria-label="Menu"><svg></svg></button>
<label for="s">Search</label><input id="s" type="search">
</body></html>
H
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -w|-A|--max-time) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
host="${u#https://}"; host="${host%%/*}"
case "$host" in
  shop.example.com) cat "$PAGES/shop.html" > "$o"; printf '200' ;;
  docs.example.com) cat "$PAGES/docs.html" > "$o"; printf '200' ;;
  err.example.com) printf '503' ;;
  *) printf '000'; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log" PAGES="$tmp/pages"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"docs\",\"domain\":\"docs.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":null,\"url\":\"http://shop.example.com/\"},
      {\"platform\":\"netlify\",\"name\":\"down\",\"domain\":\"down.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_access_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
shop() { jq -c ".sites[] | select(.project == \"vercel:shop\") | $1" <<<"$j"; }
expect "counts" "$(shop '[.scan.links, .scan.buttons, .scan.fields]')" '[4,3,5]'
expect "a link with only an icon" "$(shop '.scan.unnamedLinks')" '["/cart"]'
expect "a button with only an icon" "$(shop '.scan.unnamedButtons')" '1'
expect "fields without a label (a placeholder is none)" "$(shop '.scan.unlabelled')" '["input q","select size"]'
expect "the problems" "$(shop '.problems')" '["1 link without text (e.g. /cart)","1 button without text","2 form fields without a label (input q, select size)","the viewport blocks zooming"]'
expect "the notes" "$(shop '.notes')" '["2 <h1> headings","heading levels skip: h2 → h4","1 iframe without a title"]'
expect "a page in order" "$(jq -c '.sites[] | select(.project == "vercel:docs") | [.problems, .notes]' <<<"$j")" '[[],[]]'
expect "order and total" "$(jq -c '[[.sites[].project], .problems]' <<<"$j")" '[["vercel:shop","vercel:docs","netlify:down"],4]'
expect "no answer" "$(jq -c '.sites[] | select(.project == "netlify:down") | [.reached, .problems]' <<<"$j")" '[false,[]]'
expect "http:// is asked over https" "$(grep -c '^https://shop.example.com/$' "$CURL_LOG")" "1"
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "a named project" "$(run 1 docs | jq -c '[.sites[].project, .problems]')" '["vercel:docs",0]'
expect "no problem: exit 0" "$(run 1 docs >/dev/null; echo $?)" "0"
expect "an unknown project" "$(run 1 nope 2>&1 >/dev/null; echo $?)" "$(printf 'Error: No production address for nope. The projects: deploys list\n1')"
expect "no viewport zoom flag" "$(printf '<meta name="viewport" content="width=device-width, maximum-scale=5">' | DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; a11y_scan' | jq .zoomBlocked)" "false"
expect "user-scalable=no" "$(printf '<meta content="width=device-width, user-scalable=no" name="viewport">' | DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; a11y_scan' | jq .zoomBlocked)" "true"
o="$(run 0 --exit-zero)"
has "text: counts" "$o" "vercel:shop  4 links, 3 buttons, 5 form fields"
has "text: problem" "$o" "PROBLEM  1 link without text (e.g. /cart)"
has "text: note" "$o" "note     heading levels skip: h2 → h4"
has "text: down" "$o" "netlify:down  https://down.example.com  no answer"
has "text: advice" "$o" "Give icon links and buttons an aria-label"
expect "an unknown option" "$(run 0 --nope 2>&1 >/dev/null; echo $?)" "$(printf 'Error: Unknown option --nope. Usage: deploys access-check [<project>...] [--exit-zero] [--json]\n2')"
run2() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"err\",\"domain\":\"err.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_access_check_main "$@"' _ "$@"
}
has "text: status code" "$(run2 0 --exit-zero)" "https://err.example.com  answers 503"
o="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; r="$1"; j="$(a11y_from "$r")"; a11y_print "$j"' _ '[{"platform":"vercel","name":"x","url":"https://x.example.com","reached":true,"status":200,"scan":null}]')"
has "text: unread page" "$o" "could not be read: not checked"
exit "$fails"
