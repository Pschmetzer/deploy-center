#!/bin/bash
# The page checks against a local stand-in server: a home page that redirects (to a sub-path, to another host),
# relative addresses on it, and a home page that answers with an error.
. "$(dirname "$0")/lib.sh"
set +e
cat > "$tmp/server.py" <<'P'
import http.server, sys
PAGE = b'<a href="about.html">a</a><a href="?p=2">q</a><img src="logo.png" alt="x"><script src="app.js"></script><link rel="stylesheet" href="/en/app.css">'
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_HEAD(self): self.do_GET(head=True)
    def do_GET(self, head=False):
        p, host = self.path.split("?")[0], self.headers.get("Host", "")
        port = self.server.server_port
        code, type_, body, loc = 404, "text/html", b"<h1>no such page</h1>" * 50, None
        if p == "/" and host.startswith("127."):
            code, loc = 301, "http://localhost:%d/en/start.html" % port if "moved" in self.server.mode() else "/en/start.html"
        elif p == "/en/start.html": code, body = 200, PAGE
        elif p == "/en/about.html": code, body = 200, b"about"
        elif p == "/en/logo.png": code, type_, body = 200, "image/png", b"x" * 100
        elif p == "/en/app.js": code, type_, body = 200, "text/javascript", b"j" * 1000
        elif p == "/en/app.css": code, type_, body = 200, "text/css", b"c" * 500
        if "broken" in self.server.mode() and p in ("/", "/en/start.html"): code, body, loc = 500, b"e" * 900, None
        self.send_response(code)
        if loc: self.send_header("Location", loc)
        self.send_header("Content-Type", type_); self.send_header("Content-Length", str(len(body))); self.end_headers()
        if not head: self.wfile.write(body)
class S(http.server.ThreadingHTTPServer):
    def mode(self):
        try: return open(sys.argv[2]).read()
        except OSError: return ""
s = S(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(s.server_port))
s.serve_forever()
P
python3 -I "$tmp/server.py" "$tmp/port" "$tmp/mode" & srv=$!
trap 'kill $srv 2>/dev/null; wait $srv 2>/dev/null; rm -rf "$tmp"' EXIT
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
port="$(cat "$tmp/port")"
# image-check asks for https; the stand-in server speaks http.
mkdir -p "$tmp/bin"
printf '#!/bin/bash\nexec %s "${@/https:\\/\\//http://}"\n' "$(command -v curl)" > "$tmp/bin/curl"
chmod +x "$tmp/bin/curl"
run() {  # run <command function> [args...]: with one project at the stand-in, as JSON.
  PATH="$tmp/bin:$PATH" no_proxy='*' DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"http://127.0.0.1:'"$port"'\",\"url\":null}]"; }
    json=1; f="$1"; shift; "$f" "$@"' _ "$@" 2>&1
}
links() { run x_link_check_main | jq -c '.sites[0] | [.found, [.broken[] | .url | sub("^http://[^/]+"; "")]]'; }
images() { run x_image_check_main | jq -c '.sites[0] | [(.images | length), .problems]'; }
weight() { run x_page_weight_main "$@" | jq -c '.sites[0] | [.html > 0, .js, .css, .sincePrevious, .problem]'; }

: > "$tmp/mode"
expect "links: relative to where the home page redirects" "$(links)" '[2,[]]'
expect "images: relative to where the home page redirects" "$(images)" '[1,0]'
expect "weight: assets relative to where the home page redirects" "$(weight)" '[true,1000,500,null,null]'
echo moved > "$tmp/mode"
expect "links: a redirect to another host is followed" "$(links)" '[2,[]]'
expect "images: a redirect to another host" "$(images)" '[1,0]'
expect "weight: a redirect to another host keeps its assets" "$(weight --no-save)" '[true,1000,500,0,null]'
echo broken > "$tmp/mode"
expect "weight: an error page is not measured" "$(weight)" '[false,0,0,null,"answers 500"]'
: > "$tmp/mode"
expect "weight: and is not kept in the history" "$(weight)" '[true,1000,500,0,null]'
expect "the history holds the two good runs" "$(jq '."vercel:shop" | length' "$DEPLOYS_CONFIG/page-weight.json")" "2"
exit "$fails"
