#!/bin/bash
# Example hooks.d script: after a start of a static site, tell IndexNow (Bing, Yandex and others) that the site changed,
# so search engines come back sooner. Copy it to ~/.config/deploys/hooks.d/post-deploy-indexnow (chmod 700). Needs curl, jq.
#   INDEXNOW_HOST  the site's host name, e.g. www.example.test
#   INDEXNOW_KEY   the key; the file https://<host>/<key>.txt must hold it (your site serves it)
#   INDEXNOW_URLS  optional, space separated URLs; default: the start page
# Only production starts ping. The key is public by design (IndexNow checks it on your site). It only reports.
set -u
[ -n "${INDEXNOW_HOST:-}" ] && [ -n "${INDEXNOW_KEY:-}" ] || exit 0
[ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
case "$INDEXNOW_HOST" in *[!A-Za-z0-9.-]*) echo "indexnow: INDEXNOW_HOST is not a host name" >&2; exit 0 ;; esac
case "$INDEXNOW_KEY" in *[!A-Za-z0-9-]*|"") echo "indexnow: the key has a character a key cannot have" >&2; exit 0 ;; esac
urls="${INDEXNOW_URLS:-https://$INDEXNOW_HOST/}"
for u in $urls; do case "$u" in https://"$INDEXNOW_HOST"/*|https://"$INDEXNOW_HOST") ;; *) echo "indexnow: $u is not on $INDEXNOW_HOST" >&2; exit 0 ;; esac; done
# shellcheck disable=SC2086
body="$(jq -cn --arg h "$INDEXNOW_HOST" --arg k "$INDEXNOW_KEY" '{host: $h, key: $k, urlList: $ARGS.positional}' --args $urls)"
code="$(curl -sS --proto =https --proto-redir =https --max-time 20 -H 'Content-Type: application/json; charset=utf-8' \
  --data-binary "$body" -o /dev/null -w '%{http_code}' https://api.indexnow.org/indexnow 2>/dev/null)" || code=000
case "$code" in 2*) echo "indexnow: $INDEXNOW_HOST pinged" >&2 ;; *) echo "indexnow: IndexNow answered HTTP $code, not pinged" >&2 ;; esac
exit 0
