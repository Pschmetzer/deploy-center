# shellcheck shell=bash
# lib/x-api-shape.sh — `deploys api-shape`: did an endpoint's answer lose a field?
#
#   deploys api-shape <url> --save         remember the shape of the JSON answer (field names and types, no values)
#   deploys api-shape [<url>] [--json]     compare; without a URL every saved one (after a deploy)
#
# A missing field or a changed type is a finding, a new field only a note. GET requests without credentials. Kept in
# api-shape.json. Exit 1 on a finding or an endpoint without a JSON answer. Sourced by deploys; uses die, die_usage,
# atomic_write, json, CONFIG_DIR.
# x-command: api-shape | does each saved JSON endpoint still answer with the same fields and types (exit 1) | deploys api-shape [<url>] [--save] [--json]

x_api_shape_main() {
  local usage="Usage: deploys api-shape [<url>] [--save] [--json]" url="" save=0 urls=() u f all body now rows="[]" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --save) save=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$url" ] || die_usage "$usage"; url="$1" ;;
    esac
    shift
  done
  if [ -n "$url" ]; then
    [[ "$url" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[^[:space:]@]*)?$ ]] || die_usage "Give an https:// address without a login in it. $usage"
    ! grep -qiE '[?&][^=&]*(key|token|secret|password|auth|sig)[^=&]*=' <<<"$url" || die_usage "The address carries a key or token; it would be stored. Use an endpoint without one. $usage"
  fi
  f="$CONFIG_DIR/api-shape.json"
  # An absent file is an empty set; one that cannot be read or is no JSON object is never replaced by an empty one.
  if [ -e "$f" ]; then
    all="$(jq -ce 'if type == "object" then . else error("not an object") end' "$f" 2>/dev/null)" && [ -n "$all" ] \
      || die "$f cannot be read as JSON (an object per URL). Fix or move it; nothing was changed."
  else
    all="{}"
  fi
  [ "$save" = 0 ] || [ -n "$url" ] || die_usage "--save takes a URL. $usage"
  if [ -n "$url" ]; then
    [ "$save" = 1 ] || jq -e --arg u "$url" 'has($u)' <<<"$all" >/dev/null || die "Nothing saved for $url. First: deploys api-shape $url --save"
    urls=("$url")
  else
    while IFS= read -r u; do urls+=("$u"); done < <(jq -r 'keys[]' <<<"$all")
    [ "${#urls[@]}" -gt 0 ] || die "Nothing saved yet: deploys api-shape <url> --save"
  fi
  for u in "${urls[@]}"; do
    now=""
    body="$(curl -fsSL --max-time 15 --max-filesize 4000000 --proto '=https' "$u" 2>/dev/null)" && now="$(jq -c '
      def esc: gsub("(?<c>[\\\\.\\[\\]])"; "\\\(.c)");
      def shape($p): . as $v | type as $t | [$p, $t], (if $t == "object" then keys_unsorted[] as $k | $v[$k] | shape($p + "." + ($k | esc)) elif $t == "array" then .[] | shape($p + "[]") else empty end);
      [shape("$")] | unique | group_by(.[0]) | map({(.[0][0]): map(.[1])}) | add' <<<"$body" 2>/dev/null)" || now=""
    if [ -z "$now" ]; then
      rows="$(jq -c --arg u "$u" '. + [{url: $u, ok: false, error: "no JSON answer", missing: [], changed: [], added: []}]' <<<"$rows")"
    elif [ "$save" = 1 ]; then
      all="$(jq -c --arg u "$u" --argjson n "$now" '. + {($u): $n}' <<<"$all")"
      mkdir -p "$CONFIG_DIR" && atomic_write "$f" <<<"$all"
      rows="$(jq -c --arg u "$u" '. + [{url: $u, ok: true, error: null, missing: [], changed: [], added: []}]' <<<"$rows")"
    else
      rows="$(jq -c --arg u "$u" --argjson n "$now" --argjson a "$all" '
        $a[$u] as $o
        # below a list that is empty now nothing can be said
        | [$o | keys[] | . as $k | select(($n | has($k)) | not)
            | select([$k | indices("[]")[] | $k[0:. + 2]] | all(. as $pre | $n | has($pre)))] as $miss
        | [$o | keys[] | . as $k | select($n | has($k)) | ($o[$k] - ["null"]) as $x | ($n[$k] - ["null"]) as $y
            | select(($x | length) > 0 and ($y | length) > 0 and ($x - ($x - $y)) == []) | {field: $k, before: ($x | join("/")), after: ($y | join("/"))}] as $ch
        | . + [{url: $u, ok: ($miss == [] and $ch == []), error: null, missing: $miss, changed: $ch, added: (($n | keys) - ($o | keys))}]' <<<"$rows")"
    fi
  done
  out="$(jq -c --argjson s "$save" '{saved: ($s == 1), endpoints: .}' <<<"$rows")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '.saved as $s | .endpoints[] | if .error then "\(.url): \(.error)" elif $s then "\(.url): shape saved" elif .ok then "\(.url): ok\(if .added != [] then " (new: \(.added | join(", ")))" else "" end)"
      else "\(.url):", (.missing[] | "  missing \(.)"), (.changed[] | "  \(.field): \(.before) -> \(.after)") end' <<<"$out"
  fi
  [ "$(jq '[.endpoints[] | select(.ok | not)] | length' <<<"$out")" = 0 ] || return 1
}
