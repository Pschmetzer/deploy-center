# shellcheck shell=bash
# lib/x-launch-check.sh — `deploys launch-check <domain|project>`: the traffic light before a new site goes live.
#
#   deploys launch-check <domain|project> [--json]
#
# Imprint and privacy page, favicon, a real 404, analytics, robots.txt and sitemap. GET requests
# only. Exit 1 when something is red, 2 when the site did not answer. Sourced by deploys; uses die_usage, json.
# x-command: launch-check | before a new site goes live: imprint, favicon, 404, analytics, robots, sitemap (exit 1: red) | deploys launch-check <domain|project> [--json]

launch_get() { curl -fsSL --max-time 15 --max-filesize 8000000 --proto '=http,https' "$1" 2>/dev/null; }

# launch_page <base> <home html> <link words> <paths...>: prints the address and succeeds when the home page links such a page
# that answers, or one of the paths does. An answer that is the home page or the site's "not found" page does not count.
launch_page() {
  local base="$1" home="$2" words="$3" href url body miss; shift 3
  # Not a mail link, and not a vendor's own policy (a reCAPTCHA or payment notice): that is no page of this site.
  href="$(grep -oiE "href=[\"'][^\"'#]*($words)[^\"']*" <<<"$home" | sed -E "s/^[^\"']*[\"']//" \
    | grep -viE '^(mailto|tel):|^(https?:)?//([^/]*\.)?(google|facebook|instagram|youtube|apple|microsoft|stripe|paypal|cloudflare|hcaptcha|twitter|x|linkedin|tiktok|vimeo)\.com([/?:]|$)' | sed -n 1p)" || href=""
  miss="$(launch_get "$base/launch-check-no-such-page-4711")" || miss=""
  for url in ${href:+"$href"} "$@"; do
    case "$url" in http://*|https://*) ;; //*) url="https:$url" ;; /*) url="$base$url" ;; *) url="$base/$url" ;; esac
    body="$(launch_get "$url")" || continue
    # many single-page hosts answer every path with the home page
    [ "$body" != "$home" ] && [ "$body" != "$miss" ] || continue
    echo "$url"; return 0
  done
  return 1
}

x_launch_check_main() {
  local usage="Usage: deploys launch-check <domain|project> [--json]" d="" base home rows="" code robots out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$d" ] || die_usage "$usage"; d="$1" ;;
    esac
    shift
  done
  [ -z "$d" ] || d="$(probe_domain "$d")" || return 1
  d="${d#https://}"; d="${d%/}"
  [[ "$d" =~ ^[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || die_usage "$usage"
  base="https://$d"
  home="$(launch_get "$base/")" || { echo "Error: $d did not answer" >&2; return 2; }
  la() { rows+="$1"$'\t'"$2"$'\t'"$3"$'\n'; }
  if launch_page "$base" "$home" 'impressum|imprint|legal-notice' /impressum /imprint /legal-notice >/dev/null; then la imprint green "found"; else la imprint red "no imprint page"; fi
  if launch_page "$base" "$home" 'datenschutz|privacy' /datenschutz /privacy /privacy-policy >/dev/null; then la privacy green "found"; else la privacy red "no privacy page"; fi
  if grep -qiE "rel=[\"'](shortcut |apple-touch-)?icon" <<<"$home" || launch_get "$base/favicon.ico" >/dev/null; then la favicon green "found"; else la favicon yellow "no favicon"; fi
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 --proto '=https' "$base/launch-check-no-such-page-4711" 2>/dev/null)" || true
  if [ "$code" = 404 ] || [ "$code" = 410 ]; then la notFound green "an unknown page answers $code"; else la notFound red "an unknown page answers ${code:-nothing}, not 404"; fi
  if grep -qE 'googletagmanager\.com|google-analytics\.com|plausible\.io|/_vercel/insights|umami|matomo|usefathom\.com|simpleanalytics|cloudflareinsights|posthog' <<<"$home"; then
    la analytics green "found"; else la analytics yellow "none in the home page"; fi
  robots="$(launch_get "$base/robots.txt")" || robots=""
  if ! grep -qiE '^(user-agent|sitemap):' <<<"$robots"; then la robots yellow "no robots.txt"
  elif awk 'tolower($1)=="user-agent:"{if(!g)a=0; g=1; if($2=="*")a=1; next} NF{g=0} a && tolower($1)=="disallow:" && $2=="/"{f=1} END{exit !f}' <<<"$(tr -d '\r' <<<"$robots")"; then
    la robots red "robots.txt closes the whole site"
  else la robots green "found"; fi
  if grep -qE '<(urlset|sitemapindex)' <<<"$(launch_get "$base/sitemap.xml" || true)" || grep -qi '^sitemap:' <<<"$robots"; then la sitemap green "found"; else la sitemap yellow "no sitemap"; fi
  out="$(printf '%s' "$rows" | jq -Rnc --arg d "$d" '[inputs | split("\t") | {check: .[0], light: .[1], note: .[2]}]
    | {domain: $d, light: (if any(.[]; .light == "red") then "red" elif any(.[]; .light == "yellow") then "yellow" else "green" end), checks: .}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else jq -r '(.checks[] | "\(.light)\t\(.check): \(.note)"), "\(.domain): \(.light)"' <<<"$out"; fi
  [ "$(jq -r .light <<<"$out")" != red ] || return 1
}
