#!/bin/bash
# lib/http.sh: the paging helper and the cool-down the parallel readers share. No network. Run: bash tests/providers/http.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
export CONFIG_DIR="$t/config"
. lib/http.sh

# A stand-in call: the answer and the Link header of one address are files named after its number.
page_of() { case "$1" in *page=*) echo "${1##*page=}" ;; *cursor=*) echo "${1##*cursor=}" ;; *) echo 1 ;; esac; }
call() {  # call GET <path>
  local n; n="$(page_of "$2")"; echo "$2" >> "$t/asked"
  [ -f "$t/$n.json" ] || { echo "no page $n" >&2; return 1; }
  [ -z "${HTTP_HEADERS:-}" ] || { [ ! -f "$t/$n.link" ] && : > "$HTTP_HEADERS" || cp "$t/$n.link" "$HTTP_HEADERS"; }
  cat "$t/$n.json"
}
reset() { rm -f "$t"/*.json "$t"/*.link "$t/asked"; }

reset; echo '[1,2]' > "$t/1.json"; echo '[3]' > "$t/2.json"; echo '[]' > "$t/3.json"
expect "page: every page until an empty one" "$(http_paginate page /x call)" "[1,2,3]"
expect "page: the second address" "$(sed -n 2p "$t/asked")" "/x?page=2"
reset; echo '[1,2]' > "$t/1.json"; echo '[3]' > "$t/2.json"
expect "page: a short page ends it" "$(PAGE_SIZE=2 http_paginate page '/x?limit=2' call)" "[1,2,3]"
expect "page: the parameter joins with &" "$(sed -n 2p "$t/asked")" "/x?limit=2&page=2"
reset; echo '[1]' > "$t/1.json"; echo '[1]' > "$t/2.json"
http_paginate page /x call >/dev/null 2>"$t/err"; expect "page: a repeated page fails" "$?:$(grep -c 'repeats a page' "$t/err")" "1:1"
expect "page: or ends the read when asked to" "$(PAGE_REPEAT=stop http_paginate page /x call)" "[1]"
reset; for i in 1 2 3 4; do echo "[$i]" > "$t/$i.json"; done
PAGE_MAX=3 http_paginate page /x call >/dev/null 2>"$t/err"; expect "page: the page limit fails" "$?:$(grep -c 'more than 3 pages' "$t/err")" "1:1"
reset; echo '{"message":"no"}' > "$t/1.json"
http_paginate page /x call >/dev/null 2>"$t/err"; expect "page: not a list fails" "$?:$(grep -c 'not a list' "$t/err")" "1:1"
reset
http_paginate page /x call >/dev/null 2>&1; expect "a failed call fails the list" "$?" 1

reset; echo '{"items":[1],"cursor":"2"}' > "$t/1.json"; echo '{"items":[2]}' > "$t/2.json"
expect "cursor: follows until there is none" "$(PAGE_ITEMS=.items http_paginate cursor /x call)" "[1,2]"
reset; echo '{"items":[1],"next":"2"}' > "$t/1.json"; echo '{"items":[2],"next":"2"}' > "$t/2.json"
PAGE_ITEMS=.items PAGE_NEXT=.next http_paginate cursor /x call >/dev/null 2>"$t/err"
expect "cursor: one that does not move fails" "$?:$(grep -c 'repeats a cursor' "$t/err")" "1:1"

reset; echo '[1]' > "$t/1.json"; echo '[2]' > "$t/2.json"
printf 'HTTP/1.1 200\r\nLink: <https://api.example.com/x?page=1>; rel="prev", <https://api.example.com/x?page=2>; rel="next"\r\n' > "$t/1.link"
expect "link: follows rel=next" "$(http_paginate link https://api.example.com/x call)" "[1,2]"
reset; echo '[1]' > "$t/1.json"; echo '[2]' > "$t/2.json"; printf 'link: </x?page=2>; rel=next\n' > "$t/1.link"
expect "link: a relative address stays on the host" "$(http_paginate link https://api.example.com/x call; sed -n 2p "$t/asked")" \
  "[1,2]
https://api.example.com/x?page=2"
reset; echo '[1]' > "$t/1.json"; printf 'Link: <https://elsewhere.example.net/x?page=2>; rel="next"\n' > "$t/1.link"
http_paginate link https://api.example.com/x call >/dev/null 2>"$t/err"
expect "link: another host is not asked" "$?:$(grep -c 'another address' "$t/err"):$(grep -c elsewhere "$t/asked")" "1:1:0"
reset; echo '[1]' > "$t/1.json"; echo '[2]' > "$t/2.json"; printf 'Link: <https://api.example.com/v1/x?page=2>; rel="next"\n' > "$t/1.link"
expect "link: PAGE_BASE is cut off the path" "$(PAGE_BASE=https://api.example.com/v1 http_paginate link /x call; sed -n 2p "$t/asked")" "[1,2]
/x?page=2"

# --- the shared cool-down ---
u="https://api.example.com/v1/things?x=1"
expect "cooldown: nothing noted, nothing to wait" "$(http_cooldown_left "$u")" ""
http_cooldown_set "$u" 30
w="$(http_cooldown_left "https://api.example.com/other")"
expect "cooldown: another address of the host waits too" "$([ "${w:-0}" -ge 28 ] && [ "${w:-0}" -le 30 ] && echo yes)" "yes"
expect "cooldown: another host does not" "$(http_cooldown_left https://api.example.net/x)" ""
http_cooldown_set "$u" 2
expect "cooldown: a shorter wait does not cut a longer one" "$([ "$(http_cooldown_left "$u")" -ge 28 ] && echo yes)" "yes"
expect "cooldown: a child process sees it" "$(bash -c '. lib/http.sh; http_cooldown_left https://api.example.com/y' | grep -c .)" "1"
sleep() { echo "$1" >> "$t/slept"; }
HTTP_COOLDOWN_OWN=""; http_cooldown_wait "$u"; expect "cooldown: waits it out" "$(grep -c . "$t/slept")" "1"
: > "$t/slept"; http_cooldown_wait "$u" 5; expect "cooldown: not past the time budget" "$(grep -c . "$t/slept")" "0"
unset -f sleep
echo 99999999999 > "$(http_cooldown_file "$u")"; expect "cooldown: a damaged file is ignored" "$(http_cooldown_left "$u")" ""
echo 'x[$(id)]' > "$(http_cooldown_file "$u")"; expect "cooldown: and one that is no number" "$(http_cooldown_left "$u")" ""
rm -rf "$DEPLOYS_COOLDOWN_DIR"

# --- http_call: what a 429 leaves behind, and when it gives up ---
curl() {  # answers 429 once (with the Retry-After in $RA), then 200
  local hdr="" prev=""; for a in "$@"; do [ "$prev" != -D ] || hdr="$a"; prev="$a"; done
  cat >/dev/null
  if [ -f "$t/once" ]; then printf 'HTTP/1.1 200\r\n' > "$hdr"; printf '{}\n200'; return; fi
  : > "$t/once"; printf 'HTTP/1.1 429\r\nRetry-After: %s\r\n' "$RA" > "$hdr"; printf 'slow down\n429'
}
sleep() { echo "$1" >> "$t/slept"; }
: > "$t/slept"; rm -f "$t/once"
out="$(RA=7 http_call Test GET https://api.example.com/a 2>&1)"
expect "http_call: waits the Retry-After and answers" "$out:$(head -n 1 "$t/slept")" "{}:7"
expect "http_call: and notes it for the others" "$(http_cooldown_left https://api.example.com/b | grep -c .)" "1"
rm -rf "$DEPLOYS_COOLDOWN_DIR"; : > "$t/slept"; rm -f "$t/once"
out="$( (RA=61 http_call Test GET https://api.example.com/a) 2>&1 )"; rc=$?
expect "http_call: over a minute is reported at once" "$rc:$(grep -c . "$t/slept"):$(printf '%s' "$out" | grep -c 'asks to wait 61 s')" "1:0:1"
expect "http_call: and is not noted for the others" "$(http_cooldown_left https://api.example.com/b)" ""
rm -f "$t/once"
out="$( (RA='Wed, 21 Oct 2099 07:28:00 GMT' http_call Test GET https://api.example.com/a) 2>&1 )"; rc=$?
expect "http_call: an HTTP date far ahead too" "$rc:$(grep -c . "$t/slept"):$(printf '%s' "$out" | grep -c 'asks to wait')" "1:0:1"

exit "$fails"
