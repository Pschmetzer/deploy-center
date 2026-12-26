#!/bin/bash
# deploys shot-diff (lib/x-shot-diff.sh): pictures of two pages and how much differs, with a stand-in browser and a
# local stand-in server. Needs perl and sips (macOS); no real browser, no real site.
. "$(dirname "$0")/lib.sh"
set +e
command -v sips >/dev/null 2>&1 || { echo "  skipped: needs sips (macOS)"; exit 0; }
mkdir -p "$tmp/site" "$tmp/bin"
cat > "$tmp/server.py" <<'P'
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        p = self.path.split("?")[0]
        code, type_, body, loc = 200, "text/html", b"<h1>page</h1>", None
        if p == "/gone": code = 404
        if p == "/locked": code = 401
        if p == "/start": code, loc = 302, "/login"
        if p == "/away": code, loc = 302, "http://localhost:%d/" % self.server.server_port
        if p == "/json": type_, body = "application/json", b"{}"
        if p == "/empty": body = b""
        self.send_response(code)
        if loc: self.send_header("Location", loc)
        self.send_header("Content-Type", type_); self.end_headers(); self.wfile.write(body)
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(s.server_port))
s.serve_forever()
P
python3 -I "$tmp/server.py" "$tmp/port" & srv=$!
trap 'kill $srv 2>/dev/null; wait $srv 2>/dev/null; rm -rf "$tmp"' EXIT
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
u="http://127.0.0.1:$(cat "$tmp/port")"
# Pictures: 4x4, white with a dark pixel; "changed" has two; "blank" is one colour; "wide" is 8x4.
python3 -I - "$tmp/site" <<'P'
import struct, sys
def bmp(name, w, h, dark):
    row = lambda y: b"".join(b"\0\0\0" if (x, y) in dark else b"\xff\xff\xff" for x in range(w))
    pad = b"\0" * ((4 - w * 3 % 4) % 4)
    data = b"".join(row(y) + pad for y in range(h))
    open("%s/%s.bmp" % (sys.argv[1], name), "wb").write(
        b"BM" + struct.pack("<IHHIIiiHHIIiiII", 54 + len(data), 0, 0, 54, 40, w, -h, 1, 24, 0, len(data), 0, 0, 0, 0) + data)
bmp("one", 4, 4, {(0, 0)}); bmp("changed", 4, 4, {(0, 0), (1, 1)}); bmp("blank", 4, 4, set()); bmp("wide", 8, 4, {(0, 0)})
P
for n in one changed blank wide; do sips -s format png "$tmp/site/$n.bmp" --out "$tmp/site/$n.png" >/dev/null 2>&1; done
# The stand-in browser: ?pic=<name> in the address chooses the picture, ?dom=password a sign-in form.
cat > "$tmp/bin/chrome" <<'C'
#!/bin/bash
printf '%s\n' "$@" > "$PROFILE_LOG.args"
for a in "$@"; do case "$a" in --screenshot=*) out="${a#*=}" ;; --user-data-dir=*) prof="${a#*=}" ;; http*) url="$a" ;; esac; done
echo "$prof" >> "$PROFILE_LOG"
cat "$prof/Default/Preferences" 2>/dev/null >> "$PROFILE_LOG.args"
pic="$(cat "$SITE/live" 2>/dev/null || echo one)"; case "$url" in *pic=*) pic="${url##*pic=}"; pic="${pic%%&*}" ;; esac
case "$url" in
  *dom=password*) echo '<form><input name=p type="password"></form>' ;;
  *dom=script*) echo '<script>x = "<input type=password>"</script><h1>page</h1>' ;;
  *) echo '<h1>page</h1>' ;;
esac
cp "$SITE/$pic.png" "$out"
C
chmod +x "$tmp/bin/chrome"
export SITE="$tmp/site" PROFILE_LOG="$tmp/profiles" CHROME_PATH="$tmp/bin/chrome"
contains() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: \"$3\" not in: $2"; fails=1 ;; esac; }
run() { ./deploys shot-diff "$@" 2>&1; }
dir="$DEPLOYS_CONFIG/shots/127.0.0.1-$(cat "$tmp/port")-"

j="$(run "$u/" --json)"
expect "the first run saves a picture" "$(jq -c '[.state, .comparedWith, .saved]' <<<"$j")" '["first",null,true]'
expect "the same page again" "$(run "$u/" --json | jq -c '[.state, .comparedWith, .differentPixels, .percent]')" '["same","saved",0,0]'
echo changed > "$tmp/site/live"
j="$(run "$u/" --json --no-save)"
expect "one changed pixel of 16" "$(jq -c '[.state, .differentPixels, .pixels, .percent, .size]' <<<"$j")" '["different",1,16,6.25,{"width":4,"height":4}]'
contains "in words, with both paths" "$(run "$u/")" "6.25% of the pixels differ"
expect "the replaced picture is kept as previous.png" "$(run "$u/" --json | jq -r '[.state, (.other.picture | sub(".*/"; ""))] | join(" ")')" "same previous.png"
rm "$tmp/site/live"
expect "against a second address" "$(run "$u/" "$u/?pic=changed&token=s3cret" --json | jq -c '[.comparedWith, .differentPixels, .other.url]')" "[\"preview\",1,\"$u/\"]"
contains "a password field in a script is not a form" "$(run "$u/" "$u/?dom=script")" "no difference"
contains "different sizes" "$(run "$u/" "$u/?pic=wide")" "different sizes (4x4 and 8x4)"
contains "a blank picture" "$(run "$u/" "$u/?pic=blank")" "other picture is blank"
for c in "gone:answered HTTP 404" "locked:asks for a sign-in (HTTP 401)" "start:leads to a sign-in page" "away:leads to another site" "json:is not a web page (application/json)" "empty:sent an empty answer" "?dom=password:shows a sign-in form"; do
  out="$(run "$u/" "$u/${c%%:*}")"; rc=$?
  contains "not compared: ${c#*:}" "$out" "${c#*:}"
  expect "${c%%:*}: exit 1, never 'no difference'" "$rc $(grep -c 'no difference' <<<"$out")" "1 0"
done
contains "a closed port" "$(run http://127.0.0.1:1/)" "live did not load"
expect "as JSON" "$(run http://127.0.0.1:1/ --json | jq -r .state)" "not-compared"
contains "no browser" "$(CHROME_PATH="$tmp/none" run "$u/")" "no browser found"
expect "a throwaway profile each time, removed afterwards" "$(sort "$PROFILE_LOG" | while read -r p; do [ -e "$p" ] && echo left; done | head -1)" ""

# A project by name, and its newest ready preview.
cat > "$tmp/bin/self" <<S
#!/bin/bash
echo '[{"phase":"ready","url":"$u/?pic=blank","at":1},{"phase":"ready","url":"$u/?pic=changed","at":5},{"phase":"building","url":"$u/gone","at":9}]'
S
chmod +x "$tmp/bin/self"
proj() {
  DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; U="$2"; shift 2
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"url\":\"$U\",\"domain\":null}]"; }
    json=1; x_shot_diff_main "$@"' _ "$tmp/bin/self" "$u" "$@" 2>&1
}
expect "--preview takes the newest ready one" "$(proj shop --preview | jq -c '[.project, .comparedWith, .differentPixels]')" '["vercel:shop","preview",1]'
contains "an unknown project" "$(proj nope)" "No production address for nope"
# --mobile: a phone's user agent, a zoom that makes 390 points, pictures of their own
j="$(run "$u/" --mobile --json)"
expect "--mobile has a first picture of its own" "$(jq -c '[.state, (.project | endswith(" (phone)")), (.live.picture | test("/mobile/live.png$"))]' <<<"$j")" '["first",true,true]'
contains "--mobile: the narrowest window Chrome makes" "$(cat "$PROFILE_LOG.args")" "--window-size=500,1082"
contains "--mobile: zoomed to 390" "$(cat "$PROFILE_LOG.args")" '"default_zoom_level":{"x":1.3626}'
contains "--mobile: the phone's user agent" "$(cat "$PROFILE_LOG.args")" "--user-agent=Mozilla/5.0 (iPhone"
run "$u/" >/dev/null
contains "without it the desktop window" "$(cat "$PROFILE_LOG.args")" "--window-size=1280,1600"
exit "$fails"
