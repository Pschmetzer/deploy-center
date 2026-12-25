# shellcheck shell=bash
# lib/http.sh — one HTTP call to a platform API, for providers/*.sh (PRV-130). The rules each
# provider copied: the secret header goes to curl on stdin (never in the process list), 10 s to
# connect and 60 s in all, 429 asked again (after the Retry-After it names), 5xx and no answer
# asked again for reads and for calls that can be repeated (PUT, PATCH, DELETE), never for a POST
# (one that timed out may have started a build), and an error that says what to do.
#
#   http_call <label> <method> <url> [<json body>]
#     HTTP_AUTH  the header line, e.g. "Authorization: Bearer <key>" (a shell variable, not exported)
#     HTTP_FIX   what to do on 401/403, e.g. "deploys render set-key"
#     HTTP_HEADERS  a file: the response headers of the last try go there (rate limits, Link)
#     HTTP_MAX_TIME seconds for one try (default 60; a large upload needs more)
#   A body "@<file>" is read from that file as it is (large or binary payloads); a JSON body
#   never starts with "@".
# Prints the body on 2xx; otherwise dies with "<label> <method> <path> -> HTTP <code> (<hint>): <body>".
# Sourced by deploys, so the providers it loads have it. A provider run on its own:
#   . "$(dirname "$0")/../lib/http.sh"

declare -F die >/dev/null 2>&1 || die() { echo "Error: $*" >&2; exit 1; }

# A value inside a curl config line ("..."): backslash and quote escaped, as curl reads it. A line
# break (or any other control character) would end the line and start a directive of its own, so
# it is refused (status 1) - and the caller says so without printing the value.
curl_cfg_quote() {  # curl_cfg_quote <value>
  case "$1" in *[[:cntrl:]]*) return 1 ;; esac
  local v="${1//\\/\\\\}"; v="${v//\"/\\\"}"
  printf '%s' "$v"
}

# A URL for curl's config on stdin (`curl -K -`): a signed URL holds its secret in the query, and
# `ps` shows every argument. Status 1 for a URL with a line break in it.
curl_url_cfg() {  # curl_url_cfg <url>
  local q; q="$(curl_cfg_quote "$1")" || return 1
  printf 'url = "%s"\n' "$q"
}

# Functions the parallel readers (xargs bash -c) need are named with par_fn and exported by xargs_par for that one
# xargs only (not for the whole script: a BASH_FUNC_* variable in every child process, git and the user's hooks too).
# deploys defines the same two before it loads this; they are here for a provider run on its own.
declare -F par_fn >/dev/null 2>&1 || {
  PAR_FNS=()
  par_fn() { PAR_FNS=(${PAR_FNS[@]+"${PAR_FNS[@]}"} "$@"); }
  xargs_par() {
    (
      local f
      # shellcheck disable=SC2163  # the name is in $f on purpose: export -f of each function par_fn named
      for f in ${PAR_FNS[@]+"${PAR_FNS[@]}"}; do ! declare -F "$f" >/dev/null 2>&1 || export -f "$f"; done
      exec xargs "$@"
    )
  }
}

# How many reads run at once in a list: DEPLOYS_PARALLEL (1 to 32), else the default the caller names.
# One place for amplify, coolify, digitalocean and render (a rate limit is hit by the sum of them).
parallel_limit() {  # parallel_limit <default>
  local n="${DEPLOYS_PARALLEL:-$1}"
  case "$n" in ""|*[!0-9]*) n="$1" ;; esac
  [ "$n" -ge 1 ] 2>/dev/null || n="$1"; [ "$n" -le 32 ] || n=32
  printf '%s' "$n"
}

# One cool-down for every process: after a 429 the parallel readers (xargs -P) do not each find the
# limit for themselves and back off on their own. The one that gets it writes the time up to which the
# host asked to wait; the others sleep until then before their next try. A file per host, 0700 folder.
DEPLOYS_COOLDOWN_DIR="${DEPLOYS_COOLDOWN_DIR:-${CONFIG_DIR:-${TMPDIR:-/tmp}/deploys-${UID:-0}}/cooldown}"
export DEPLOYS_COOLDOWN_DIR

http_cooldown_file() {  # http_cooldown_file <url>: status 1 when the folder cannot be trusted
  local h="${1#*://}"; h="${h%%/*}"; h="${h%%\?*}"; h="${h##*@}"; h="${h//[^A-Za-z0-9.-]/_}"
  [ -n "$h" ] || return 1
  if [ -d "$DEPLOYS_COOLDOWN_DIR" ] && { [ -L "$DEPLOYS_COOLDOWN_DIR" ] || [ ! -O "$DEPLOYS_COOLDOWN_DIR" ]; }; then return 1; fi
  printf '%s/%s' "$DEPLOYS_COOLDOWN_DIR" "$h"
}

# The seconds still to wait for this host (nothing when none). At most 60: a damaged file must not stall a run.
http_cooldown_left() {  # http_cooldown_left <url>
  local f until=""; f="$(http_cooldown_file "$1")" || return 0
  [ -r "$f" ] || return 0
  read -r until < "$f" 2>/dev/null || true
  case "$until" in ""|*[!0-9]*) return 0 ;; esac
  [ "${#until}" -le 12 ] || return 0
  local left=$(( until - $(date +%s) ))
  [ "$left" -gt 0 ] && [ "$left" -le 60 ] || return 0
  printf '%s' "$left"
}

http_cooldown_set() {  # http_cooldown_set <url> <seconds, at most 60>
  local f left tmp; f="$(http_cooldown_file "$1")" || return 0
  [ "$2" -gt 0 ] 2>/dev/null && [ "$2" -le 60 ] || return 0
  left="$(http_cooldown_left "$1")"
  [ -z "$left" ] || [ "$left" -lt "$2" ] || return 0   # a longer wait is already noted
  ( umask 077; mkdir -p "$DEPLOYS_COOLDOWN_DIR" ) 2>/dev/null || return 0
  tmp="$f.$$.$RANDOM"
  HTTP_COOLDOWN_OWN=$(( $(date +%s) + $2 ))   # the caller sleeps this one out itself
  ( umask 077; echo "$HTTP_COOLDOWN_OWN" > "$tmp" ) 2>/dev/null && mv -f "$tmp" "$f" 2>/dev/null || rm -f "$tmp"
}

# Sleeps out another process's wait, at most <max> seconds (the caller's time budget).
http_cooldown_wait() {  # http_cooldown_wait <url> [max]
  local left f until=""; left="$(http_cooldown_left "$1")"
  [ -n "$left" ] || return 0
  # Not the one this call noted itself: its own backoff has waited it out.
  if [ -n "${HTTP_COOLDOWN_OWN:-}" ]; then
    f="$(http_cooldown_file "$1")" && read -r until < "$f" 2>/dev/null
    [ "${until:-0}" -gt "$HTTP_COOLDOWN_OWN" ] 2>/dev/null || return 0
  fi
  [ -z "${2:-}" ] || [ "$left" -le "$2" ] || return 0
  sleep "$left"
}
par_fn http_cooldown_file http_cooldown_left http_cooldown_set http_cooldown_wait

# http_paginate <page|link|cursor> <path or URL> <call...>: every page of a list as one JSON array.
# Each page is read with "<call...> GET <path>", so it works with a provider's own <p>_call and with
# http_call ("http_paginate link <url> http_call Label").
#   page    page=2, 3, ... (PAGE_PARAM, default "page"); an empty page ends it, or one with fewer
#           than PAGE_SIZE items when that is set
#   link    the Link header's rel="next" (the call must honour HTTP_HEADERS, as http_call does); the
#           next address must start with PAGE_BASE (default: the scheme and host of the first
#           address), so the key is never sent to another host. PAGE_BASE is cut off the path.
#   cursor  PAGE_NEXT (jq on the whole answer, default .cursor) gives the next cursor, sent as
#           PAGE_PARAM (default "cursor"); no cursor ends it
#   PAGE_ITEMS  jq: the list inside one answer (default ".")
#   PAGE_REPEAT "stop": a pointer that does not move ends the read instead of failing it
# Guards: a pointer that does not move, more than PAGE_MAX (default 100) pages, and an answer that
# is not a list all fail with a reason (status 1).
http_paginate() {
  local mode="$1" path="$2"; shift 2
  local items="${PAGE_ITEMS:-.}" param="${PAGE_PARAM:-}" max="${PAGE_MAX:-100}" base="${PAGE_BASE:-}"
  case "$mode" in page) param="${param:-page}" ;; cursor) param="${param:-cursor}" ;; link) ;;
    *) echo "http_paginate: unknown mode $mode" >&2; return 1 ;; esac
  local url="$path" page=1 all="" out list n hdr="" cursor="" prev="" next sep nl=$'\n'
  case "$path" in *\?*) sep="&" ;; *) sep="?" ;; esac
  if [ "$mode" = link ]; then
    hdr="$(umask 077; mktemp)" || return 1
    if [ -z "$base" ]; then case "$path" in *://*) base="${path#*://}"; base="${path%%://*}://${base%%/*}" ;; esac; fi
  fi
  local rc=0
  while :; do
    if [ "$mode" = link ]; then : > "$hdr"; out="$(HTTP_HEADERS="$hdr"; "$@" GET "$url")" || { rc=1; break; }
    else out="$("$@" GET "$url")" || { rc=1; break; }; fi
    list="$(printf '%s' "$out" | jq -c "$items" 2>/dev/null)" && printf '%s' "$list" | jq -e 'type == "array"' >/dev/null 2>&1 \
      || { echo "A page of ${path%%\?*} is not a list" >&2; rc=1; break; }
    n="$(printf '%s' "$list" | jq 'length')"
    # page mode: the same page twice means the host ignores the parameter.
    if [ "$mode" = page ] && [ "$page" -gt 1 ] && [ "$list" = "$prev" ]; then
      [ "${PAGE_REPEAT:-}" = stop ] || { echo "${path%%\?*} repeats a page; not everything was read" >&2; rc=1; }
      break
    fi
    all="$all$list$nl"
    next=""
    case "$mode" in
      page)
        [ "$n" -gt 0 ] || break
        [ -z "${PAGE_SIZE:-}" ] || [ "$n" -ge "$PAGE_SIZE" ] || break
        prev="$list"; next="$path$sep$param=$((page + 1))" ;;
      cursor)
        next="$(printf '%s' "$out" | jq -r "(${PAGE_NEXT:-.cursor}) // empty" 2>/dev/null)"
        [ -n "$next" ] || break
        if [ "$next" = "$cursor" ]; then
          [ "${PAGE_REPEAT:-}" = stop ] || { echo "${path%%\?*} repeats a cursor; not everything was read" >&2; rc=1; }
          break
        fi
        cursor="$next"; next="$path$sep$param=$(jq -rn --arg c "$next" '$c|@uri')" ;;
      link)
        next="$(tr -d '\r' < "$hdr" | awk 'tolower($0) ~ /^link:/ { sub(/^[^:]*:/, ""); n = split($0, a, /,[ \t]*</)
            for (i = 1; i <= n; i++) if (a[i] ~ /rel="?next"?([;,]|[ \t]*$)/) { u = a[i]; sub(/^[ \t]*</, "", u); sub(/>.*/, "", u); print u; exit } }' | tail -n 1)"
        [ -n "$next" ] || break
        if [ -n "$base" ]; then
          case "$next" in //*) ;; /*) next="$base$next" ;; esac   # a relative address is on the same host
          case "$next" in "$base"/*|"$base"\?*) ;; *) echo "${path%%\?*}: the next page is on another address; not followed" >&2; rc=1; break ;; esac
          case "$path" in *://*) ;; *) next="${next#"$base"}" ;; esac
        else
          case "$next" in /*) ;; *) echo "${path%%\?*}: the next page is on another address; not followed" >&2; rc=1; break ;; esac
        fi
        if [ "$next" = "$url" ]; then
          [ "${PAGE_REPEAT:-}" = stop ] || { echo "${path%%\?*} repeats a page; not everything was read" >&2; rc=1; }
          break
        fi ;;
    esac
    [ "$page" -lt "$max" ] || { echo "${path%%\?*}: more than $max pages; not everything was read" >&2; rc=1; break; }
    url="$next"; page=$((page + 1))
  done
  [ -z "$hdr" ] || rm -f "$hdr"
  [ "$rc" = 0 ] || return 1
  printf '%s' "$all" | jq -cs 'add // []'   # through stdin: --argjson is capped near 128 KiB
}

# The seconds a Retry-After header asks for: a number ("30") or a date ("Wed, 21 Oct 2026 07:28:00
# GMT", as seconds from now), or nothing. Not capped here: http_call stops when it is over a minute.
http_retry_after() {  # http_retry_after <header file>
  [ -r "$1" ] || return 0
  local v; v="$(tr -d '\r' < "$1" 2>/dev/null | awk 'tolower($1) == "retry-after:" { $1 = ""; sub(/^ +/, ""); print }' | tail -n 1)"
  case "$v" in
    "") return 0 ;;
  esac
  # A plain number: no leading zeros (08 is no number to bash arithmetic) and no more digits than it can count (such a
  # wait is far over a minute anyway, and the callers' [ -gt ] must be able to read it).
  case "$v" in *[!0-9]*) ;; *) v="${v#"${v%%[!0]*}"}"; [ -n "$v" ] || v=0; [ "${#v}" -le 9 ] || v=999999999 ;; esac
  case "$v" in
    *[!0-9]*) local t now   # the date form: GNU date -d, BSD date -j -f
      # RFC 9110 allows GMT only, some hosts say UTC, Z or +0000: all the same moment for BSD date, which wants "GMT".
      case "$v" in *" UTC"|*" Z"|*" +0000"|*" -0000") v="${v% *} GMT" ;; esac
      t="$(LC_ALL=C date -u -d "$v" +%s 2>/dev/null || LC_ALL=C date -j -u -f '%a, %d %b %Y %H:%M:%S GMT' "$v" +%s 2>/dev/null)" || return 0
      [ -n "$t" ] || return 0
      now="$(date +%s)"; v=$((t - now)); [ "$v" -ge 0 ] || v=0 ;;
  esac
  printf '%s' "$v"
}

# One line per try on stderr when DEPLOYS_HTTP_TRACE is set: method, path (no query: a query can
# hold a token), status and milliseconds (curl's own time_total of that try). Never a header, never a body.
http_trace() {  # http_trace <method> <url> <code> <curl time_total, seconds with a fraction> [try]
  [ -n "${DEPLOYS_HTTP_TRACE:-}" ] || return 0
  local rest="${2#*://}" path ms t="${4//,/.}" s f
  path="/${rest#*/}"; [ "$rest" != "${rest#*/}" ] || path="/"; path="${path%%[?#]*}"
  s="${t%%.*}"; f="${t#*.}000"; [ "$t" != "${t#*.}" ] || f="000"; case "$s$f" in ''|*[!0-9]*) s=0; f=000 ;; esac
  ms=$(( 10#${s:-0} * 1000 + 10#${f:0:3} ))
  # fd 7 is the real stderr (saved below and by --debug): a caller's "2>&1" must not mix the trace into the answer.
  if { true >&7; } 2>/dev/null; then printf 'http: %s %s -> %s (%s ms%s)\n' "$1" "$path" "$3" "$ms" "${5:+, try $5}" >&7
  else printf 'http: %s %s -> %s (%s ms%s)\n' "$1" "$path" "$3" "$ms" "${5:+, try $5}" >&2; fi
}
[ -z "${DEPLOYS_HTTP_TRACE:-}" ] || exec 7>&2

# 404: what kind of thing was not found, from the path (/services/srv-1 -> service "srv-1").
http_notfound_hint() {  # http_notfound_hint <path without query>
  local p="${1%/}" id kind
  id="${p##*/}"; p="${p%/*}"; kind="${p##*/}"
  case "$kind" in ""|v[0-9]*|api) echo " (not found: the path $1; renamed or deleted?)"; return ;; esac
  kind="${kind%s}"
  echo " (not found: no $kind \"$id\"; renamed or deleted?)"
}

http_call() {
  local label="$1" method="$2" url="$3" body="${4:-}" out code try err hdr own="" wait bodyf="" rc t0 deadline limit_hit="" limited="" auth q HTTP_COOLDOWN_OWN=""
  # Under `bash -x` the trace would print the key (and the body): off for this call, on again at its end.
  local xt=""; case $- in *x*) xt=1; set +x ;; esac
  # A name of its own (hosts can tell these calls apart in their logs) and gzip, which large JSON lists shrink well with.
  # Only https, except for a server on this machine (the tests, a local proxy): a typo in a DEPLOYS_*_API address must not
  # send the key unencrypted.
  local proto="=https"; case "$url" in http://localhost[:/]*|http://127.0.0.1[:/]*|http://\[::1\][:/]*) proto="=http,https" ;; esac
  # A self-hosted instance on plain http that the user allowed on purpose (Coolify: DEPLOYS_COOLIFY_ALLOW_HTTP=1).
  [ -z "${DEPLOYS_COOLIFY_ALLOW_HTTP:-}" ] && [ -z "${DEPLOYS_ALLOW_HTTP:-}" ] || proto="=http,https"
  local args=(-sS --compressed -A "deploy-center-cli" --proto "$proto" --proto-redir "=https" --connect-timeout 10 --max-time "${HTTP_MAX_TIME:-60}" -X "$method" -H "Accept: application/json" -K -)
  # A signed URL holds its secret in the query: it goes to curl on stdin with the key, not as an argument.
  local ucfg="" uarg="$url"
  case "$url" in *[?\&]sig=*|*[?\&]signature=*|*[?\&]token=*|*[Xx]-[Aa]mz-*|*[Xx]-[Gg]oog-*)
    ucfg="$(curl_url_cfg "$url")" || die "$label: the address has a line break in it"; uarg="" ;;
  esac
  auth="${HTTP_AUTH:-}"
  # The key goes into a curl config line: a quote or line break must not add directives, and an
  # error must not print what was typed (a key with a line break is a paste mistake, but still a key).
  q="$(curl_cfg_quote "$auth")" || die "$label: the key has a line break or control character in it (a paste mistake?): set it again without"
  case "$body" in
    "") ;;
    @*) [ -r "${body#@}" ] || die "$label: the body file ${body#@} cannot be read"
        args+=(-H "Content-Type: application/json" --data-binary "$body") ;;
    # A JSON body goes in through a file of our own (0600), never as --data on the command line:
    # a body can hold a secret (an environment variable's value) and `ps` shows every argument.
    *) bodyf="$(umask 077; mktemp)"; printf '%s' "$body" > "$bodyf"
       args+=(-H "Content-Type: application/json" --data-binary "@$bodyf") ;;
  esac
  err="$(umask 077; mktemp)"
  # The headers are needed for Retry-After: a file of our own when the caller gave none.
  hdr="${HTTP_HEADERS:-}"; [ -n "$hdr" ] || { hdr="$(umask 077; mktemp)"; own=1; }
  args+=(-D "$hdr")
  # Ctrl-C or kill: the files (a body can hold a secret) go, then the signal's exit status.
  # The names go into the trap text quoted by printf %q: a TMPDIR with a quote or a space cannot break the handler.
  local old_int old_term qf; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  qf="$(printf '%q ' "$err" ${bodyf:+"$bodyf"} ${own:+"$hdr"})"
  # shellcheck disable=SC2064  # the file names are fixed now on purpose
  trap "rm -f $qf; exit 130" INT
  # shellcheck disable=SC2064
  trap "rm -f $qf; exit 143" TERM
  t0="$(date +%s)"; deadline="${HTTP_DEADLINE:-120}"
  local trace="${DEPLOYS_HTTP_TRACE:-}" wfmt='\n%{http_code}' ttot=0
  [ -z "$trace" ] || wfmt='\n%{http_code}|%{time_total}'
  for try in 1 2 3; do
    rc=0
    http_cooldown_wait "$url" $(( deadline - ($(date +%s) - t0) ))
    # What is left of the whole budget limits this try (never below 10 s): three tries of 60 s do not make 180 s.
    local mt="${HTTP_MAX_TIME:-60}" left=$(( deadline - ($(date +%s) - t0) ))
    [ "$left" -ge "$mt" ] || { mt="$left"; [ "$mt" -ge 10 ] || mt=10; }
    out="$({ printf 'header = "%s"\n' "$q"; [ -z "$ucfg" ] || printf '%s\n' "$ucfg"; } \
      | curl "${args[@]}" --max-time "$mt" -w "$wfmt" ${uarg:+"$uarg"} 2>"$err")" || { rc=$?; out=$'\n000'; }
    code="${out##*$'\n'}"; out="${out%$'\n'*}"
    if [ -n "$trace" ]; then case "$code" in *"|"*) ttot="${code#*|}"; code="${code%%|*}" ;; *) ttot=0 ;; esac; http_trace "$method" "$url" "$code" "$ttot" "$try"; fi
    # How long to wait before the next try, and whether the whole budget allows another one.
    wait=""
    # GitHub answers its rate limit with 403: nothing left, or a Retry-After, is a limit and not a bad key.
    limited=""
    if [ "$code" = 403 ] && grep -qiE '^(x-ratelimit-remaining:[[:space:]]*0[[:space:]]*$|retry-after:)' <(tr -d '\r' < "$hdr" 2>/dev/null); then limited=1; fi
    case "$code${limited:+l}" in
      429|403l) wait="$(http_retry_after "$hdr")"
           if [ -n "$wait" ] && [ "$wait" -gt 60 ]; then limit_hit="$wait"; break; fi
           http_cooldown_set "$url" "${wait:-$((try * 3))}"
           # No wait after the last try: it would only delay the error.
           if [ "$try" -lt 3 ]; then wait="${wait:-$((try * 3 + RANDOM % 3))}"; else wait=""; fi ;;
      5*|000)
        if [ "$try" -lt 3 ]; then
          case "$method" in
            GET|PUT|PATCH|DELETE) wait="$(http_retry_after "$hdr")"; wait="${wait:-$((try * 2 + RANDOM % 2))}" ;;
            # A POST is asked again only when nothing can have arrived: curl 6 (host not found) or 7 (no connection).
            *) case "$rc" in 6|7) wait=$((try * 2)) ;; esac ;;
          esac
        fi ;;
    esac
    [ -n "$wait" ] || break
    # The budget for all tries together: no sleeping past it.
    if [ "$(( $(date +%s) - t0 + wait ))" -gt "$deadline" ]; then break; fi
    sleep "$wait"
  done
  [ "$code" != 000 ] || out="$(tail -n 1 "$err")"
  rm -f "$err" ${bodyf:+"$bodyf"}; [ -z "$own" ] || rm -f "$hdr"
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  if [[ "$code" != 2* ]]; then
    local hint="" rest="${url#*://}" path
    path="/${rest#*/}"; [ "$rest" != "${rest#*/}" ] || path="/"
    path="${path%%[?#]*}"   # a signed URL's query (sig=, token=) stays out of the message
    case "$code" in
      000) case "$rc" in
             6) hint=" (no answer: DNS, the host name was not found)" ;; 7) hint=" (no answer: the connection was refused)" ;;
             28) hint=" (no answer: timed out)" ;; 35|51|58|59|60|77|83) hint=" (no answer: TLS problem, certificate or handshake)" ;;
             5|97) hint=" (no answer: proxy problem)" ;; *) hint=" (no answer: network or timeout)" ;;
           esac ;;
      403) if [ -n "$limited" ]; then hint=" (rate limit: ${limit_hit:+the server asks to wait ${limit_hit} s; }try again later)"
           else hint=" (the key is wrong or expired${HTTP_FIX:+: $HTTP_FIX})"; fi ;;
      401) hint=" (the key is wrong or expired${HTTP_FIX:+: $HTTP_FIX})" ;;
      404) hint="$(http_notfound_hint "$path")" ;;
      429) if [ -n "$limit_hit" ]; then hint=" (rate limit: the server asks to wait ${limit_hit} s; try again later)"
           else hint=" (rate limit: try again in a minute)"; fi ;;
      5*) hint=" ($label had a problem: try again later)" ;;
    esac
    # One line, 300 characters: an error page (HTML) must not fill the terminal. A secret the
    # platform echoes back (a token in an error message) is masked like a log is.
    if declare -F af_mask >/dev/null 2>&1; then out="$(printf '%s' "$out" | af_mask 2>/dev/null)" || out="(the answer is not shown: it could not be masked)"; fi
    out="$(printf '%s' "$out" | tr '\r\n\t' '   ' | cut -c1-300)"
    die "$label $method $path -> HTTP $code$hint: $out"
  fi
  [ -z "$xt" ] || set -x  # secrets-ok: restores a trace the caller had on
  printf '%s' "$out"
}

# has_call <command…>: for a <p>_has that asks for one thing: its output on success; 1 when the answer was
# "not found" (HTTP 404), 2 with the reason on stderr when the platform could not be asked (network, login).
has_call() {
  local e rc=0; e="$(mktemp)" || return 2
  # A subshell: the die of a <p>_call ends it, not this function, so 404 and other failures stay apart.
  ( "$@" ) 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then rm -f "$e"; return 0; fi
  if grep -qE 'HTTP 404' "$e"; then rm -f "$e"; return 1; fi
  cat "$e" >&2; rm -f "$e"; return 2
}
