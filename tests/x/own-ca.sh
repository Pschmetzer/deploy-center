#!/bin/bash
# An own CA and a proxy (docs/ENTERPRISE.md): a real TLS server on this machine with a made-up CA; no outside network.
# CURL_CA_BUNDLE, SSL_CERT_FILE, DEPLOYS_COOLIFY_CACERT and `coolify set-url --cacert` must each be enough.
. "$(dirname "$0")/lib.sh"
set +e
printf '{"enabled":["coolify"]}' > "$DEPLOYS_CONFIG/providers.json"
command -v openssl >/dev/null && command -v python3 >/dev/null || { echo "skip: openssl and python3 are needed"; exit 0; }
(
  cd "$tmp" || exit 1
  openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Made-up CA" -addext "basicConstraints=critical,CA:TRUE" \
    -addext "keyUsage=critical,keyCertSign" -keyout ca.key -out ca.pem
  openssl req -newkey rsa:2048 -nodes -subj "/CN=localhost" -keyout srv.key -out srv.csr
  printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n' > ext
  openssl x509 -req -in srv.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 2 -extfile ext -out srv.pem
) >/dev/null 2>&1 || { echo "FAIL could not make the test certificates"; exit 1; }
cat > "$tmp/serve.py" <<'P'
import http.server, ssl, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b'"4.0.0"')
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(sys.argv[1] + "/srv.pem", sys.argv[1] + "/srv.key")
s.socket = c.wrap_socket(s.socket, server_side=True)
open(sys.argv[1] + "/port", "w").write(str(s.server_address[1]))
s.serve_forever()
P
python3 -I "$tmp/serve.py" "$tmp" >/dev/null 2>&1 & srv=$!
trap 'kill "$srv" 2>/dev/null; rm -rf "$tmp"' EXIT
for _ in $(seq 1 100); do [ -s "$tmp/port" ] && break; sleep 0.1; done
u="https://localhost:$(cat "$tmp/port")"
# The machine's own proxy and CA settings would get in the way of a server on this machine.
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR DEPLOYS_COOLIFY_CACERT
export COOLIFY_TOKEN=made-up-token DEPLOYS_RETRIES=0
cli coolify set-url "$u" >/dev/null 2>&1; expect "an unknown CA is refused" "$?" "1"
cli coolify set-url "$u" --cacert "$tmp/none.pem" >/dev/null 2>"$tmp/e"; has "a missing CA file is said" "$(cat "$tmp/e")" "takes a CA file"
CURL_CA_BUNDLE="$tmp/ca.pem" cli coolify set-url "$u" >/dev/null 2>&1; expect "CURL_CA_BUNDLE is enough" "$?" "0"
SSL_CERT_FILE="$tmp/ca.pem" cli coolify set-url "$u" >/dev/null 2>&1; expect "SSL_CERT_FILE is enough" "$?" "0"
has "set-url --cacert" "$(cd "$tmp" && bash "$OLDPWD/deploys" coolify set-url "$u" --cacert ca.pem 2>&1)" "Coolify instance set to $u"
expect "kept as an absolute path" "$(jq -r .cacert "$DEPLOYS_CONFIG/coolify.json")" "$(cd "$tmp" && pwd)/ca.pem"
# The calls with the token: http_call, and the provider's own curl (when the doctor wants the headers).
call() { bash -c 'die() { echo "Error: $*" >&2; exit 1; }; CONFIG_DIR="$DEPLOYS_CONFIG"; '"$1"' . ./providers/coolify.sh; coolify_call GET /version' 2>&1; }
expect "a call through http_call uses the kept CA" "$(call '. ./lib/http.sh;')" '"4.0.0"'
expect "a call through the provider's own curl too" "$(call '')" '"4.0.0"'
jq 'del(.cacert)' "$DEPLOYS_CONFIG/coolify.json" > "$tmp/c" && mv "$tmp/c" "$DEPLOYS_CONFIG/coolify.json"
has "without it the call fails" "$(call '. ./lib/http.sh;')" "TLS problem"
expect "DEPLOYS_COOLIFY_CACERT" "$(DEPLOYS_COOLIFY_CACERT="$tmp/ca.pem" call '. ./lib/http.sh;')" '"4.0.0"'
has "a CA file that is gone is named" "$(DEPLOYS_COOLIFY_CACERT="$tmp/none.pem" call '. ./lib/http.sh;')" "cannot be read"
# A proxy from the environment is used, and NO_PROXY leaves a host out.
export DEPLOYS_COOLIFY_CACERT="$tmp/ca.pem"
has "HTTPS_PROXY is used" "$(HTTPS_PROXY=http://127.0.0.1:1 NO_PROXY= no_proxy= call '. ./lib/http.sh;')" "no answer"
expect "NO_PROXY leaves the host out" "$(HTTPS_PROXY=http://127.0.0.1:1 NO_PROXY=localhost call '. ./lib/http.sh;')" '"4.0.0"'
[ "$fails" = 0 ] || exit 1
