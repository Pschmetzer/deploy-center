# shellcheck shell=bash
# lib/x-openapi-check.sh — `deploys openapi-check`: does the backend's OpenAPI document still offer what callers use?
#
#   deploys openapi-check <url|file> --save          remember this document (before a backend deploy)
#   deploys openapi-check <url|file> [--against <url|file>] [--used-in <dir>] [--json]     compare (after it); exit 1: something broke
#
# Breaking: an endpoint or method that is gone, a new required parameter or body field, a field that is gone from a successful JSON
# answer. A new endpoint or field is only counted. --used-in looks for the paths of what is gone in a frontend's code and names the
# files, so that you know whether it is still called. JSON documents only (OpenAPI 3 and Swagger 2). Without credentials; kept in
# openapi/ in the settings folder. Sourced by deploys; uses CONFIG_DIR, atomic_write, die, die_usage, json.
# x-command: openapi-check | what the backend's OpenAPI document no longer offers since the saved one: endpoints, answer fields, new required input (exit 1), and where a frontend still uses it | deploys openapi-check <url|file> [--save] [--against <url|file>] [--used-in <dir>] [--json]

OAPI_JQ='def deref($d): if type == "object" and has("$ref") then (.["$ref"] | tostring | select(startswith("#/")) | ltrimstr("#/") | split("/") | map(gsub("~1"; "/") | gsub("~0"; "~"))) as $p | ($d | try getpath($p) catch null) // {} else . end;
  # The fields of a schema as paths ("items[].price"), four levels deep: enough for an answer, and a loop of $refs ends.
  def fields($d; $n): deref($d) | if $n == 0 or type != "object" then empty
    else ((.allOf // [])[] | fields($d; $n)), (if .items then (.items | fields($d; $n - 1) | "[]" + (if startswith("[]") then . else "." + . end)) else empty end),
      ((.properties // {}) | to_entries[] | .key as $k | $k, (.value | fields($d; $n - 1) | if startswith("[]") then $k + . else $k + "." + . end)) end;
  def ops: . as $d | [(.paths // {}) | to_entries[] | .key as $p | (.value | deref($d)) as $item | $item | to_entries[]
      | select(.key | IN("get", "post", "put", "patch", "delete", "head", "options")) | .value as $o
      | {key:"\(.key | ascii_upcase) \($p)", value:{
          need:([(($item.parameters // []) + ($o.parameters // []))[] | deref($d) | if .in == "body" then (.schema // {} | deref($d) | .required // [])[] | "body field \(.)" elif .required == true and .in != "path" then "\(.in) parameter \(.name)" else empty end]
            + [($o.requestBody // {} | deref($d) | .content // {} | to_entries[] | select(.key | test("json")) | .value.schema // {} | deref($d) | .required // [])[] | "body field \(.)"] | unique),
          gives:([($o.responses // {}) | to_entries[] | select(.key | test("^2")) | .value | deref($d) | (.schema // (.content // {} | to_entries | map(select(.key | test("json"))) | .[0].value.schema) // {}) | fields($d; 4)] | unique)}}] | from_entries;'

# openapi_diff <old doc file> <new doc file>: {endpoints, gone, need, fields, added}. Pure.
openapi_diff() {
  jq -nc --slurpfile a "$1" --slurpfile b "$2" "$OAPI_JQ"'($a[0] | ops) as $o | ($b[0] | ops) as $n
    # A parameter renamed in the path ({id} to {orderId}) is the same endpoint.
    | def same: gsub("\\{[^}]*\\}"; "{}"); ($n | with_entries(.key |= same)) as $n | ($o | with_entries(.key |= same)) as $os
    | {endpoints:($o | length), gone:[$o | keys[] | select(same as $k | $n | has($k) | not)],
       need:[$o | to_entries[] | .key as $k | $n[$k | same] as $x | select($x) | ($x.need - .value.need)[] | {endpoint:$k, what:.}],
       fields:[$o | to_entries[] | .key as $k | $n[$k | same] as $x | select($x) | (.value.gives - $x.gives)[] | {endpoint:$k, what:.}],
       added:([$n | keys[] | select(. as $k | $os | has($k) | not)] | length)}
    | .breaking = (.gone + .need + .fields | length)'
}

# oapi_read <url|file> <out>: the document as JSON, or a reason on stderr.
oapi_read() {
  case "$1" in
    https://*|http://localhost*|http://127.0.0.1*) curl -fsSL --max-time 30 --max-filesize 20000000 -o "$2" "$1" 2>/dev/null </dev/null || { echo "$1 did not answer" >&2; return 1; } ;;
    *) [ -f "$1" ] || { echo "$1 is no file" >&2; return 1; }; cat "$1" > "$2" ;;
  esac
  jq -e '(.paths | type) == "object"' "$2" >/dev/null 2>&1 || { echo "$1 is no OpenAPI document as JSON (YAML is not read)" >&2; return 1; }
}

x_openapi_check_main() {
  local src="" against="" dir="" save=0 t out f key e p hits used='[]' usage="Usage: deploys openapi-check <url|file> [--save] [--against <url|file>] [--used-in <dir>] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --save) save=1 ;;
      --against) against="${2:-}"; [ -n "$against" ] || die_usage "$usage"; shift ;;
      --used-in) dir="${2:-}"; [ -d "$dir" ] || die_usage "--used-in takes the folder of the frontend"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$src" ] || die_usage "$usage"; src="$1" ;;
    esac
    shift
  done
  [ -n "$src" ] || die_usage "$usage"
  ! grep -qE '^https?://[^/]*@|[?&][^=&]*(key|token|secret|password|auth|sig)[^=&]*=' <<<"$src$against" || die_usage "The address carries a login or a key. Use one without."
  case "$src" in https://*|http://*) key="$src" ;; *) key="$(cd "$(dirname "$src")" 2>/dev/null && pwd)/$(basename "$src")" ;; esac
  f="$CONFIG_DIR/openapi/$(printf '%s' "$key" | cksum | tr ' ' '-' | cut -d- -f1,2).json"
  t="$(mktemp -d)"; trap_fn exit_rmrf "$t"
  oapi_read "$src" "$t/new" || { rm -rf "$t"; return 1; }
  if [ "$save" = 1 ]; then
    [ -z "$against$dir" ] || { rm -rf "$t"; die_usage "$usage"; }
    mkdir -p "$CONFIG_DIR/openapi"; jq -c . "$t/new" | atomic_write "$f" || { rm -rf "$t"; die "Could not write $f"; }
    rm -rf "$t"; echo "Saved. After the backend deploy: deploys openapi-check $src"; return 0
  fi
  if [ -n "$against" ]; then oapi_read "$against" "$t/old" || { rm -rf "$t"; return 1; }
  elif [ -s "$f" ]; then cp "$f" "$t/old"
  else rm -rf "$t"; die "No saved document for $src: run it with --save before the deploy, or give --against."; fi
  out="$(openapi_diff "$t/old" "$t/new")" || { rm -rf "$t"; die "The two documents could not be compared."; }
  if [ -n "$dir" ]; then
    # The part of the path before the first parameter, as code writes it: "/orders/" for /orders/{id}/items.
    while IFS= read -r e; do
      [ -n "$e" ] || continue
      p="${e#* }"; p="${p%%\{*}"; [ "${#p}" -ge 3 ] || continue
      hits="$(cd "$dir" && grep -rlF --include='*.ts' --include='*.tsx' --include='*.js' --include='*.jsx' --include='*.mjs' --include='*.vue' --include='*.svelte' --include='*.astro' --include='*.swift' --include='*.kt' --include='*.py' \
        --exclude-dir=node_modules --exclude-dir=.git --exclude-dir=dist --exclude-dir=.next -e "$p" . 2>/dev/null | sed 's#^\./##' | LC_ALL=C sort | head -n 5)" || true
      [ -z "$hits" ] || used="$(jq -c --arg e "$e" --arg h "$hits" '. + [{endpoint:$e, files:($h | split("\n"))}]' <<<"$used")"
    done < <(jq -r '[.gone[], .need[].endpoint, .fields[].endpoint] | unique[]' <<<"$out")
    out="$(jq -c --argjson u "$used" '.usedIn = $u' <<<"$out")"
  fi
  rm -rf "$t"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"
  else jq -r '(if .breaking == 0 then "Nothing that callers use is gone (\(.endpoints) endpoints, \(.added) new)." else "\(.breaking) breaking change(s) in \(.endpoints) endpoints:",
      (.gone[] | "  gone: \(.)"), (.need[] | "  now required by \(.endpoint): \(.what)"), (.fields[] | "  gone from the answer of \(.endpoint): \(.what)") end),
      (if .breaking > 0 and .usedIn != null then (if (.usedIn | length) == 0 then "Not found in that code; it may build the address in parts." else "Still in the code:", (.usedIn[] | "  \(.endpoint): \(.files | join(", "))") end) else empty end)' <<<"$out"; fi
  jq -e '.breaking == 0' <<<"$out" >/dev/null
}
