# shellcheck shell=bash
# lib/x-health-paths.sh — `deploys health-paths`: which health endpoints each production site answers (IDEEN-6 #917).
#
#   deploys health-paths [<project>...] [--path /x]... [--save] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects) the usual health
# paths are asked with a GET: /health, /healthz, /api/health, /api/healthz, /status, /_health, /ping, /up, and any
# --path given. A path counts as a health endpoint when it answers 2xx with a small body (at most 2 KB, not an HTML
# page: a single-page app answers every path with its index.html). For each site the first one found is suggested as
# the address for `deploys verify` and uptime checks. Reads only; with --save the path found is kept per project in
# health-paths.json on this Mac, and `deploys verify` asks it when no --path and no shared config name one.
# Sourced by deploys; uses all_json, die, die_usage, json.
# x-command: health-paths | which health endpoints (/health, /healthz, /api/health …) each production site answers | deploys health-paths [<project>...] [--path /x]... [--save] [--json]

HP_PATHS="/health /healthz /api/health /api/healthz /status /_health /ping /up"

# hp_judge <status> <content type> <bytes> <first 200 bytes of the body>: {ok, why}. Pure.
hp_judge() {
  jq -nc --arg s "$1" --arg ct "$2" --arg n "$3" --arg b "$4" '
    ($s | tonumber? // 0) as $s | ($n | tonumber? // 0) as $n
    | if $s < 200 or $s > 299 then {ok:false, why:"HTTP \($s)"}
      elif ($ct | ascii_downcase | test("text/html")) or ($b | ascii_downcase | test("<!doctype|<html")) then {ok:false, why:"an HTML page (a single-page app answers every path)"}
      elif $n > 2048 then {ok:false, why:"\($n) bytes, too large for a health answer"}
      else {ok:true, why:(if ($ct | test("json")) then "JSON" else "text" end)} end'
}

# hp_probe <url>: one line "status\x1fcontent type\x1fbytes\x1fhead of body"; status 000 when it does not answer.
hp_probe() {
  local t out body
  t="$(mktemp)"
  # curl's -w knows \n, \r and \t only: the \x1f byte itself is passed.
  out="$(curl -sS --max-time 10 -A 'deploys-health-paths' -o "$t" -w "%{http_code}"$'\x1f'"%{content_type}"$'\x1f'"%{size_download}" "$1" 2>/dev/null)" || out="000"$'\x1f\x1f0'
  body="$(head -c 200 "$t" | tr -d '\000\r\n\037')"; rm -f "$t"
  printf '%s\x1f%s\n' "$out" "$body"
}

# hp_save <report>: the first path found per project into health-paths.json ({"platform:name": "/health"}), merged
# with what is there; a project without one keeps its old entry. Said on stderr.
hp_save() {
  local f="$CONFIG_DIR/health-paths.json" old new
  old="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || old='{}'; [ -n "$old" ] || old='{}'
  new="$(jq -c --argjson o "$old" '$o + ([.sites[] | select(.found | length > 0) | {key:"\(.platform):\(.name)", value:.found[0].path}] | from_entries)' <<<"$1")" || return 0
  printf '%s\n' "$new" > "$f.tmp" && mv "$f.tmp" "$f" && echo "Saved in $f: deploys verify asks these paths now." >&2
}

x_health_paths_main() {
  local names=() paths="$HP_PATHS" save=0 all list rows="[]" pl nm u p st ct n b j usage="Usage: deploys health-paths [<project>...] [--path /x]... [--save] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --path) case "${2:-}" in /*) ;; *) die_usage "--path takes a path that starts with /" ;; esac
              [[ "$2" =~ ^/[A-Za-z0-9._~/-]{0,100}$ ]] || die_usage "--path: letters, digits and . _ ~ / - only"
              paths="$paths $2"; shift ;;
      --save) save=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys health-paths needs curl"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; ""))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  while IFS=$'\x1f' read -r pl nm u; do
    [ -n "$u" ] || continue
    for p in $paths; do
      IFS=$'\x1f' read -r st ct n b <<<"$(hp_probe "$u$p")"
      j="$(hp_judge "$st" "$ct" "$n" "$b")"
      rows="$(jq -c --arg pl "$pl" --arg nm "$nm" --arg u "$u" --arg p "$p" --arg st "$st" --argjson j "$j" \
        '. + [{platform:$pl, name:$nm, url:$u, path:$p, status:($st | tonumber? // 0), ok:$j.ok, why:$j.why}]' <<<"$rows")"
    done
  done <<<"$list"
  rows="$(jq -c 'group_by([.platform, .name]) | map({platform:.[0].platform, name:.[0].name, url:.[0].url,
      found:[.[] | select(.ok) | {path, why}], tried:[.[] | {path, status, ok, why}],
      suggest:(first(.[] | select(.ok) | .url + .path) // null)}) | {sites:., without:([.[] | select(.suggest == null)] | length)}' <<<"$rows")"
  [ "$save" = 0 ] || hp_save "$rows"
  if [ "${json:-0}" = 1 ]; then echo "$rows"; return 0; fi
  if [ "$(jq '.sites | length' <<<"$rows")" = 0 ]; then echo "No production address to check."; return 0; fi
  jq -r '.sites[] | "\(.platform):\(.name)  \(.url)" + (if .suggest then "\n  health: \(.found | map("\(.path) (\(.why))") | join(", "))\n  use: \(.suggest)"
      else "\n  no health endpoint answers (tried \(.tried | map(.path) | join(" ")))" end)' <<<"$rows"
  [ "$(jq .without <<<"$rows")" = 0 ] || echo "A small /health that answers 200 with {\"ok\":true} lets verify and uptime checks tell a broken deploy from a slow page."
}
