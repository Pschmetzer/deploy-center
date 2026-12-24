# shellcheck shell=bash
# lib/x-compress-check.sh — `deploys compress-check`: are the production pages and assets sent compressed?
#
#   deploys compress-check [<project>...] [--exit-zero] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page and
# up to six of its same-site scripts and style sheets (as `deploys cache-check` picks them) are fetched with curl,
# asking for brotli or gzip, and their Content-Encoding and size read. A problem: a text file of more than 1 KB sent
# uncompressed. A note: gzip where brotli would be smaller. Most problems first; exit 1 on a problem (--exit-zero: 0
# all the same). Reads only.
# Sites are fetched six at a time (probe_par). Sourced by deploys; uses probe_par, trap_fn, all_json, cc_assets, die, die_usage, json.
# x-command: compress-check | brotli or gzip on the production pages, scripts and style sheets | deploys compress-check [<project>...] [--exit-zero] [--json]

# cmp_encoding <dump>: the Content-Encoding of the last response in a curl -D dump ("" for none). Pure but for awk.
cmp_encoding() {
  printf '%s\n' "$1" | tr -d '\r' | awk 'tolower($0) ~ /^http\// { e = "" } tolower($0) ~ /^content-encoding:/ { sub(/^[^:]*:[ \t]*/, ""); e = tolower($0) } END { print e }'
}

# cmp_from <rows: [{platform, name, url, reached, files: [{url, encoding, bytes}]}]>: the report. Pure.
cmp_from() {
  jq -c '
    [ .[] | {project: "\(.platform):\(.name)", url, reached,
        files: [.files[] | . + {problems: [if (.encoding == "" or .encoding == "identity") and .bytes > 1024 then "\(.bytes) bytes sent uncompressed" else empty end],
                                notes: [if .encoding == "gzip" then "gzip; brotli is usually 15-20% smaller" else empty end]}]}
      | . + {problems: ([.files[].problems | length] | add // 0)} ]
    | sort_by([-.problems, .project])
    | {sites: ., problems: ([.[].problems] | add // 0)}' <<<"$1"
}

cmp_print() {
  jq -r 'if (.sites | length) == 0 then "No production address to check." else
    "Compression of the production sites, most problems first:",
    (.sites[] | if .reached | not then "  \(.project)  \(.url)  no answer" else
      "  \(.project)  " + ([.files[] | .encoding | if . == "" then "none" else . end] | group_by(.) | map("\(length) \(.[0])") | join(", ")),
      (.files[] | select((.problems + .notes | length) > 0) | "    \(.url | sub("^https?://[^/]+"; "") | if . == "/" then "/ (the page)" else . end)  \(if .encoding == "" then "uncompressed" else .encoding end)",
        (.problems[] | "      PROBLEM  \(.)"), (.notes[] | "      note     \(.)")) end),
    (if .problems > 0 then "Turn on compression in the server or the host (most CDNs do brotli by themselves for text). Nothing was changed here." else empty end) end' <<<"$1"
}

# cmp_site <platform\x1fname\x1furl>: one row for cmp_from; run by probe_par, so up to six sites at a time.
cmp_site() (
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  [ -n "$u" ] || exit 0
  t="$(mktemp)"; b="$(mktemp)"; trap_fn exit_rm "$t" "$b"
  origin="$(printf '%s' "$u" | grep -oE '^https?://[^/]+')"
  # Without --compressed, curl keeps the bytes as sent: the size is what goes over the wire.
  code="$(curl -sSL --max-time 20 -A 'deploys-compress-check' -H 'Accept-Encoding: br, gzip' -D "$t" -o /dev/null -w '%{http_code} %{size_download}' "$u/" 2>/dev/null)" || code="000 0"
  bytes="${code#* }"; code="${code%% *}"
  case "$bytes" in ''|*[!0-9]*) bytes=0 ;; esac
  reached=false; case "$code" in 2*|3*) reached=true ;; esac
  files="[]"
  if [ "$reached" = true ]; then
    files="$(jq -nc --arg u "$u/" --arg e "$(cmp_encoding "$(cat "$t")")" --argjson n "$bytes" '[{url: $u, encoding: $e, bytes: $n}]')"
    # The page once more, decoded by curl, for its scripts and style sheets.
    curl -sSL --compressed --max-time 20 -A 'deploys-compress-check' -o "$b" "$u/" >/dev/null 2>&1 || : > "$b"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      : > "$t"
      bytes="$(curl -sSL --max-time 15 -A 'deploys-compress-check' -H 'Accept-Encoding: br, gzip' -D "$t" -o /dev/null -w '%{size_download}' "$f" 2>/dev/null)" || continue
      case "$bytes" in ''|*[!0-9]*) continue ;; esac
      files="$(jq -c --arg u "$f" --arg e "$(cmp_encoding "$(cat "$t")")" --argjson n "$bytes" '. + [{url: $u, encoding: $e, bytes: $n}]' <<<"$files")"
    done <<<"$(cc_assets "$origin" "$(head -c 800000 "$b")")"
  fi
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson r "$reached" --argjson f "$files" '{platform: $p, name: $n, url: $u, reached: $r, files: $f}'
)

x_compress_check_main() {
  local zero=0 names=() all list rows out usage="Usage: deploys compress-check [<project>...] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys compress-check needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; "") | sub("^http://"; "https://"))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_par 6 cmp_site <<<"$list" | jq -sc .)"
  out="$(cmp_from "$rows")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else cmp_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}
