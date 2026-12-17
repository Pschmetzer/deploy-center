# shellcheck shell=bash
# lib/x-tls-check.sh — `deploys tls-check`: which TLS and HTTP versions the production sites speak.
#
#   deploys tls-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), curl asks three
# times: once as a browser would (HTTP/2 offered: which HTTP version answered, and does Alt-Svc offer HTTP/3?), once
# with TLS 1.3 only, and once with TLS 1.0 or 1.1 only. A problem: the old TLS versions are still accepted (browsers
# dropped them in 2020; only an answer counts, so a curl that cannot speak them itself never reports one). Notes: no
# TLS 1.3, HTTP/1.1 only. Most problems first; exit 1 on a problem (--exit-zero: 0 all the same). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: tls-check | TLS 1.3, old TLS 1.0/1.1, HTTP/2 and HTTP/3 on the production sites | deploys tls-check [<project>...] [--exit-zero] [--json]

# tls_alt_h3 <dump>: "true" when the last response in a curl -D dump offers HTTP/3 in Alt-Svc. Pure but for awk.
tls_alt_h3() {
  printf '%s\n' "$1" | tr -d '\r' | awk 'tolower($0) ~ /^http\// { h = "false" } tolower($0) ~ /^alt-svc:/ && tolower($0) ~ /h3(-[0-9]+)?=/ { h = "true" } END { print (h == "" ? "false" : h) }'
}

# tls_from <rows: [{platform, name, url, reached, http, h3, tls13, oldTls}]>: the report. Pure.
tls_from() {
  jq -c '
    [ .[] | {project: "\(.platform):\(.name)", url, reached, http, h3, tls13, oldTls}
      | . + {problems: (if .oldTls and (.reached | not) then ["answers only over TLS 1.0 or 1.1, which browsers dropped in 2020"] elif .oldTls then ["accepts TLS 1.0 or 1.1, which browsers dropped in 2020"] else [] end),
             notes: (if .reached then
                       [(if .tls13 | not then "no TLS 1.3 (faster handshakes, stronger ciphers)" else empty end),
                        (if .http == "1.1" or .http == "1" or .http == "1.0" then "HTTP/1.1 only; HTTP/2 loads many files over one connection" else empty end)]
                     else [] end)} ]
    | sort_by([-(.problems | length), (if .reached then 0 else 1 end), .project])
    | {sites: ., problems: ([.[].problems | length] | add // 0)}' <<<"$1"
}

tls_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "TLS and HTTP of the production sites, most problems first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer over TLS 1.2 or newer", (.problems[] | "    PROBLEM  \(.)") else
      "  \(.project)  HTTP/\(.http)\(if .h3 then " (HTTP/3 offered)" else "" end), TLS 1.3 \(if .tls13 then "yes" else "no" end), TLS 1.0/1.1 \(if .oldTls then "ACCEPTED" else "refused" end)",
      (.problems[] | "    PROBLEM  \(.)"), (.notes[] | "    note     \(.)") end),
    (if .problems > 0 then "Set the lowest TLS version to 1.2 in the host or CDN settings. Nothing was changed here." else empty end) end' <<<"$1"
}

x_tls_check_main() {
  local zero=0 names=() all list rows="[]" pl nm u t code http h3 tls13 old reached out usage="Usage: deploys tls-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys tls-check needs curl"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  t="$(mktemp)"
  while IFS=$'\x1f' read -r pl nm u; do
    [ -n "$u" ] || continue
    : > "$t"
    # No -L: the versions are those of this host, not of wherever it redirects.
    code="$(curl -sS --http2 --tlsv1.2 --max-time 15 -A 'deploys-tls-check' -D "$t" -o /dev/null -w '%{http_code} %{http_version}' "$u/" 2>/dev/null)" || code="000 0"
    http="${code#* }"; code="${code%% *}"
    reached=false; case "$code" in [1-5][0-9][0-9]) reached=true ;; esac
    h3=false; tls13=false; old=false
    if [ "$reached" = true ]; then
      h3="$(tls_alt_h3 "$(cat "$t")")"
      code="$(curl -sS --tlsv1.3 --max-time 15 -A 'deploys-tls-check' -o /dev/null -w '%{http_code}' "$u/" 2>/dev/null)" || code=000
      case "$code" in 000|'') ;; *) tls13=true ;; esac
    fi
    # Also without an answer over 1.2: a host that speaks only TLS 1.0 or 1.1 is the worst case, not "no answer".
    code="$(curl -sS --tlsv1.0 --tls-max 1.1 --max-time 15 -A 'deploys-tls-check' -o /dev/null -w '%{http_code}' "$u/" 2>/dev/null)" || code=000
    case "$code" in 000|'') ;; *) old=true ;; esac
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --arg v "$http" --argjson h "$h3" --argjson a "$tls13" --argjson o "$old" \
      '. + [{platform: $p, name: $n, url: $u, reached: $r, http: $v, h3: $h, tls13: $a, oldTls: $o}]' <<<"$rows")"
  done <<<"$list"
  rm -f "$t"
  out="$(tls_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else tls_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}
