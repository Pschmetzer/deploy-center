#!/bin/bash
# Example hooks.d script: after a start from deploys, purge the CDN cache of the site (Cloudflare: everything in the
# zone, or the URLs you list). Copy it to ~/.config/deploys/hooks.d/post-deploy-cdn-purge (chmod 700). Needs curl, jq.
#   CF_ZONE_ID      the zone to purge
#   CF_API_TOKEN    a token with "Cache Purge" on that zone (it goes to curl on stdin, never on a command line)
#   CDN_PURGE_URLS  optional, space separated https URLs to purge instead of the whole zone
#   CDN_PURGE_PROJECTS  optional, space separated projects; others are left alone (default: every project)
# Only production starts purge. A post-deploy hook cannot stop anything; this one only reports.
set -u
[ -n "${CF_ZONE_ID:-}" ] && [ -n "${CF_API_TOKEN:-}" ] || exit 0
[ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
if [ -n "${CDN_PURGE_PROJECTS:-}" ]; then case " $CDN_PURGE_PROJECTS " in *" ${DEPLOYS_PROJECT:-} "*) ;; *) exit 0 ;; esac; fi
case "$CF_ZONE_ID" in *[!0-9a-f]*) echo "cdn-purge: CF_ZONE_ID is not a zone id" >&2; exit 0 ;; esac
case "$CF_API_TOKEN" in *[!A-Za-z0-9._~+/=-]*) echo "cdn-purge: the token has a character a token cannot have" >&2; exit 0 ;; esac
if [ -n "${CDN_PURGE_URLS:-}" ]; then
  for u in $CDN_PURGE_URLS; do case "$u" in https://*) ;; *) echo "cdn-purge: $u is not an https URL" >&2; exit 0 ;; esac; done
  # shellcheck disable=SC2086
  body="$(jq -cn '{files: $ARGS.positional}' --args $CDN_PURGE_URLS)"
else
  body='{"purge_everything":true}'
fi
code="$(printf 'url = "https://api.cloudflare.com/client/v4/zones/%s/purge_cache"\nheader = "Authorization: Bearer %s"\n' "$CF_ZONE_ID" "$CF_API_TOKEN" \
  | curl -sS --proto =https --proto-redir =https -K - --max-time 30 -H 'Content-Type: application/json' --data-binary "$body" \
      -o /dev/null -w '%{http_code}' 2>/dev/null)" || code=000
case "$code" in 2*) echo "cdn-purge: cache of ${DEPLOYS_PROJECT:-the site} purged" >&2 ;; *) echo "cdn-purge: Cloudflare answered HTTP $code, nothing purged" >&2 ;; esac
exit 0
