#!/bin/bash
# A stand-in for curl, as the providers call it: logs "curl METHOD URL" to $CALLS and answers
# from $FIXTURES/<p>/<METHOD>_<path>.json, where <p> is the folder whose HOST file names the
# URL's host and <path> is the URL path and query with every other character as "_".
# A fixture holds the body, a newline and the HTTP status (what `-w '\n%{http_code}'` prints).
# CURLFAIL_WRITES=<status> answers every non-GET call with that status. No fixture: 404. CURLSTUB=401|403|429|503|empty|html|truncated|down answers every call with that error instead
# (truncated: status 200, a JSON body cut in the middle). ratelimit120: 429 with "Retry-After: 120" (written to the -D / --dump-header
# file when the caller asked for headers; a fixture ending in 302 does the same with its body as the Location). slow: every call waits CURLSLOW seconds (default 1), then is answered from the fixtures.
# The key comes on stdin (-K -) and must never be needed here. A provider that puts the URL
# itself in that config (hook: `curl -K -` with url, request, output and write-out lines) gets
# them read from it: then the body goes to the output file and only the status is printed. A provider
# that puts only the url line there (Netlify) keeps its method and -w in the arguments.
cfg="$(cat)"
hdr=""; _p=""; for a in "$@"; do case "$_p" in -D|--dump-header) hdr="$a" ;; esac; _p="$a"; done
m=GET; prev=""; for a in "$@"; do [ "$prev" = -X ] && m="$a"; prev="$a"; done
url="${*: -1}"; out=""
cfgval() { printf '%s\n' "$cfg" | sed -n "s/^$1 = \"\(.*\)\"\$/\1/p" | head -n 1; }
if [ "$url" = - ] && [ -n "$(cfgval url)" ]; then
  url="$(cfgval url)"; m="$(cfgval request)"; m="${m:-GET}"; out="$(cfgval output)"
elif [ -n "$(cfgval url)" ]; then
  # The URL in the config, the rest as arguments (Netlify: a build hook URL is a secret, never an argument).
  url="$(cfgval url)"
fi
# answer <body+status>: as -w '\n%{http_code}' prints it, or split for an output file.
answer() {
  if [ -n "$out" ]; then printf '%s\n' "$1" | sed '$d' > "$out"; printf '%s' "$(printf '%s\n' "$1" | tail -n 1)"
  else printf '%s' "$1"; fi
}
echo "curl $m $url" >> "${CALLS:-/dev/null}"
# BODIES=<file>: what a call sends is collected there (--data-binary @file or inline).
if [ -n "${BODIES:-}" ]; then
  _p=""; for a in "$@"; do case "$_p" in -d|--data|--data-raw|--data-binary) case "$a" in @-) printf '%s\n' "$cfg" ;; @*) cat "${a#@}" ;; *) printf '%s\n' "$a" ;; esac ;; esac; _p="$a"; done >> "$BODIES"
  printf '%s\n' "$cfg" | grep -E '^data' >> "$BODIES" || true
fi
# CURLFAIL_WRITES=502: every call that is not a GET gets that status (a start that fails without a clear "no").
[ -z "${CURLFAIL_WRITES:-}" ] || [ "$m" = GET ] || { answer "$(printf '%s\n%s' '{"message":"bad gateway"}' "$CURLFAIL_WRITES")"; exit 0; }
case "${CURLSTUB:-}" in
  401) answer "$(printf '%s\n401' '{"message":"unauthorized"}')"; exit 0 ;;
  503) answer "$(printf '%s\n503' '{"message":"unavailable"}')"; exit 0 ;;
  403) answer "$(printf '%s\n403' '{"message":"forbidden"}')"; exit 0 ;;
  429) answer "$(printf '%s\n429' '{"message":"too many requests"}')"; exit 0 ;;
  empty) answer "$(printf '\n200')"; exit 0 ;;
  html) answer "$(printf '<html><body>502 Bad Gateway</body></html>\n200')"; exit 0 ;;
  ratelimit120) [ -z "$hdr" ] || printf 'HTTP/2 429\r\nRetry-After: 120\r\n\r\n' > "$hdr"; answer "$(printf '%s\n429' '{"message":"too many requests"}')"; exit 0 ;;
  truncated) answer "$(printf '%s\n200' '{"id":"x","items":[{"id":"a","name":"b","stat')"; exit 0 ;;
  down) echo "curl: (28) Operation timed out" >&2; exit 28 ;;
esac
[ "${CURLSTUB:-}" != slow ] || sleep "${CURLSLOW:-1}"
host="${url#*://}"; host="${host%%/*}"; path="${url#*://*/}"
key="$(printf '%s' "$path" | sed 's/[^A-Za-z0-9.-]/_/g; s/_*$//')"
for d in "${FIXTURES:?}"/*/; do
  [ "$(cat "$d/HOST" 2>/dev/null)" = "$host" ] || continue
  [ -f "$d/${m}_$key.json" ] || continue
  # A fixture that ends in 302 is a redirect: its body is the Location, written to the -D file when the caller asked for headers.
  if [ -n "$hdr" ] && [ "$(tail -n 1 "$d/${m}_$key.json")" = 302 ]; then printf 'HTTP/2 302\r\nLocation: %s\r\n\r\n' "$(sed '$d' "$d/${m}_$key.json")" > "$hdr"; fi
  # <fixture>.headers, when there is one, is what the -D file gets (a Link header, say).
  [ -z "$hdr" ] || [ ! -f "$d/${m}_$key.headers" ] || cat "$d/${m}_$key.headers" > "$hdr"
  if [ -n "$out" ]; then answer "$(cat "$d/${m}_$key.json")"; else cat "$d/${m}_$key.json"; fi
  exit 0
done
answer "$(printf '%s\n404' '{"message":"no fixture"}')"
