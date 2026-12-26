# shellcheck shell=bash
# lib/x-health-paths.sh — `deploys health-paths`: which health endpoints each production site answers (IDEEN-6 #917).
#
#   deploys health-paths [<project>...] [--path /x]... [--pages] [--save] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects) the usual health
# paths are asked with a GET: /health, /healthz, /api/health, /api/healthz, /status, /_health, /ping, /up, and any
# --path given. A path counts as a health endpoint when it answers 2xx with a small body (at most 2 KB, not an HTML
# page: a single-page app answers every path with its index.html). For each site the first one found is suggested as
# the address for `deploys verify` and uptime checks. Reads only; with --save the path found is kept per project in
# health-paths.json on this Mac, and `deploys verify` asks it when no --path and no shared config name one.
# Besides, a sample of 3 addresses of the site's own sitemap (found as sitemap-check does) is asked with a GET, no
# redirects followed: "pages" in the JSON, so a site that answers /health but 404s its pages shows. Not counted as health.
# --pages also suggests up to 5 pages visitors need ("suggestPages"): sign-in, cart and checkout where the site has them,
# then the sitemap's pages (money and account pages first, then the shortest). Only one that answers 200 now (redirects
# followed) is suggested, so a check on it never fails a healthy site from the start. With --save they are kept in
# health-pages.json, and `deploys verify` asks each of them beside the health path. No visitor numbers are read.
# Sourced by deploys; uses all_json, die, die_usage, json, sm_load and sm_own (lib/x-sitemap-check.sh).
# x-command: health-paths | which health endpoints (/health, /healthz, /api/health …) each production site answers | deploys health-paths [<project>...] [--path /x]... [--pages] [--save] [--json]

HP_PATHS="/health /healthz /api/health /api/healthz /status /_health /ping /up"
HP_SAMPLE=3   # addresses of the sitemap asked per site
HP_PAGE_MAX=5    # pages suggested per site (--pages)
HP_PAGE_TRIES=20 # at most that many addresses asked for them
HP_KNOWN="/login /signin /cart /checkout"   # asked even when the sitemap leaves them out, as most do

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
  t="$(mktemp)"; trap_fn exit_rm "$t"
  # curl's -w knows \n, \r and \t only: the \x1f byte itself is passed.
  out="$(curl -sSg --max-time 10 -A 'deploys-health-paths' -o "$t" -w "%{http_code}"$'\x1f'"%{content_type}"$'\x1f'"%{size_download}" "$1" 2>/dev/null)" || out="000"$'\x1f\x1f0'
  body="$(head -c 200 "$t" | tr -d '\000\r\n\037')"; rm -f "$t"
  printf '%s\x1f%s\n' "$out" "$body"
}

# hp_rank: stdin is a list of addresses (one a line); stdout their paths, the ones a visitor most likely needs first: the
# known pages, money and account words, then the fewest segments, then the order given. Pure.
hp_rank() {
  jq -Rrn --arg known "$HP_KNOWN" '
    [inputs | sub("^https?://[^/]+"; "") | sub("[?#].*$"; "") | select(test("^/[A-Za-z0-9._~/-]{1,99}$"))] as $map
    | ([$known | split(" ")[]] + $map) | to_entries | unique_by(.value | sub("/+$"; ""))
    | map(select(.value != "/")) | sort_by([
        (.value as $p | if ($known | split(" ") | index($p)) then 0
          elif ($p | ascii_downcase | test("log-?in|sign-?in|account|konto|anmeld|cart|warenkorb|checkout|kasse|pricing|preise|shop|product|produkt|book|buchen|order|bestell|contact|kontakt")) then 1 else 2 end),
        (.value | split("/") | map(select(. != "")) | length), .key]) | .[].value'
}

# hp_save_pages <report>: the suggested pages per project into health-pages.json ({"platform:name": ["/login"]}), merged.
hp_save_pages() {
  local f="$CONFIG_DIR/health-pages.json" old new
  old="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || old='{}'; [ -n "$old" ] || old='{}'
  new="$(jq -c --argjson o "$old" '$o + ([.sites[] | select((.suggestPages // []) | length > 0) | {key:"\(.platform):\(.name)", value:.suggestPages}] | from_entries)' <<<"$1")" || return 0
  printf '%s\n' "$new" > "$f.tmp" && mv "$f.tmp" "$f" && echo "Saved in $f: deploys verify asks these pages too." >&2
}

# hp_save <report>: the first path found per project into health-paths.json ({"platform:name": "/health"}), merged
# with what is there; a project without one keeps its old entry. Said on stderr.
hp_save() {
  local f="$CONFIG_DIR/health-paths.json" old new
  old="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || old='{}'; [ -n "$old" ] || old='{}'
  new="$(jq -c --argjson o "$old" '$o + ([.sites[] | select(.found | length > 0) | {key:"\(.platform):\(.name)", value:.found[0].path}] | from_entries)' <<<"$1")" || return 0
  printf '%s\n' "$new" > "$f.tmp" && mv "$f.tmp" "$f" && echo "Saved in $f: deploys verify asks these paths now." >&2
}

# hp_site <platform\x1fname\x1furl>: one row per path of $HP_ASK (set by x_health_paths_main), then one per sampled
# sitemap address (kind "page").
hp_site() {
  # shellcheck disable=SC2034  # reached, named, sm and status are set by sm_load and not read here
  local pl nm u p st ct n b j origin pu reached named sm status xml parsed t
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  for p in $HP_ASK; do
    IFS=$'\x1f' read -r st ct n b <<<"$(hp_probe "$u$p")"
    j="$(hp_judge "$st" "$ct" "$n" "$b")"
    jq -nc --arg pl "$pl" --arg nm "$nm" --arg u "$u" --arg p "$p" --arg st "$st" --argjson j "$j" \
      '{platform:$pl, name:$nm, url:$u, kind:"health", path:$p, status:($st | tonumber? // 0), ok:$j.ok, why:$j.why}'
  done
  origin="$(printf '%s' "$u" | grep -oE '^https?://[^/]+')" || return 0
  t="$(mktemp)"; trap_fn exit_rm "$t"
  sm_load "$origin" "$t"; rm -f "$t"
  if [ "${HP_PAGES:-0}" = 1 ]; then
    local tries=0 found=0
    while IFS= read -r p; do
      [ "$found" -lt "$HP_PAGE_MAX" ] && [ "$tries" -lt "$HP_PAGE_TRIES" ] || break
      tries=$((tries + 1))
      st="$(curl -sSgL --max-redirs 5 --max-time 10 -A 'deploys-health-paths' -o /dev/null -w '%{http_code}' "$origin$p" 2>/dev/null)" || st=000
      [ "$st" = 200 ] || continue
      found=$((found + 1))
      jq -nc --arg pl "$pl" --arg nm "$nm" --arg u "$u" --arg p "$p" '{platform:$pl, name:$nm, url:$u, kind:"suggest", path:$p}'
    done < <({ [ "$xml" != true ] || sm_own "$origin" 500 <<<"$parsed"; } | hp_rank)
  fi
  [ "$xml" = true ] || return 0
  while IFS= read -r pu; do
    [ -n "$pu" ] || continue
    IFS=$'\x1f' read -r st _ <<<"$(hp_probe "$pu")"
    jq -nc --arg pl "$pl" --arg nm "$nm" --arg u "$u" --arg p "$(sed -E 's#^https?://[^/]+##' <<<"$pu")" --arg st "$st" \
      '($st | tonumber? // 0) as $s | {platform:$pl, name:$nm, url:$u, kind:"page", path:(if $p == "" then "/" else $p end), status:$s, ok:($s >= 200 and $s < 400), why:""}'
  done < <(sm_own "$origin" "$HP_SAMPLE" <<<"$parsed")
}

x_health_paths_main() {
  local names=() paths="$HP_PATHS" save=0 pages=0 all list rows usage="Usage: deploys health-paths [<project>...] [--path /x]... [--pages] [--save] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --path) case "${2:-}" in /*) ;; *) die_usage "--path takes a path that starts with /" ;; esac
              [[ "$2" =~ ^/[A-Za-z0-9._~/-]{0,100}$ ]] || die_usage "--path: letters, digits and . _ ~ / - only"
              paths="$paths $2"; shift ;;
      --save) save=1 ;;
      --pages) pages=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys health-paths needs curl"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(probe_sites "$all" 0 ${names[@]+"${names[@]}"})"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  HP_ASK="$paths"; HP_PAGES="$pages"
  rows="$(probe_par 6 hp_site <<<"$list" | jq -sc .)"
  rows="$(jq -c --argjson pages "$pages" 'group_by([.platform, .name]) | map(([.[] | select(.kind == "health")]) as $h | {platform:.[0].platform, name:.[0].name, url:.[0].url,
      found:[$h[] | select(.ok) | {path, why}], tried:[$h[] | {path, status, ok, why}],
      suggest:(first($h[] | select(.ok) | .url + .path) // null),
      pages:[.[] | select(.kind == "page") | {path, status, ok}]} + (if $pages == 1 then {suggestPages: [.[] | select(.kind == "suggest") | .path]} else {} end)) | {sites:., without:([.[] | select(.suggest == null)] | length)}' <<<"$rows")"
  [ "$save" = 0 ] || hp_save "$rows"
  [ "$save" = 0 ] || [ "$pages" = 0 ] || hp_save_pages "$rows"
  if [ "${json:-0}" = 1 ]; then echo "$rows"; return 0; fi
  if [ "$(jq '.sites | length' <<<"$rows")" = 0 ]; then echo "No production address to check."; return 0; fi
  jq -r '.sites[] | "\(.platform):\(.name)  \(.url)" + (if .suggest then "\n  health: \(.found | map("\(.path) (\(.why))") | join(", "))\n  use: \(.suggest)"
      else "\n  no health endpoint answers (tried \(.tried | map(.path) | join(" ")))" end)
      + (if (.suggestPages // []) | length > 0 then "\n  pages to check too: \(.suggestPages | join(" "))" else "" end)
      + (if (.pages | length) > 0 then "\n  sitemap sample: \(.pages | map("\(.path) \(.status)\(if .ok then "" else " (!)" end)") | join(", "))" else "" end)' <<<"$rows"
  [ "$pages" = 0 ] || [ "$save" = 1 ] || [ "$(jq '[.sites[].suggestPages[]?] | length' <<<"$rows")" = 0 ] || echo "Keep them for deploys verify: run it again with --save."
  [ "$(jq .without <<<"$rows")" = 0 ] || echo "A small /health that answers 200 with {\"ok\":true} lets verify and uptime checks tell a broken deploy from a slow page."
}
