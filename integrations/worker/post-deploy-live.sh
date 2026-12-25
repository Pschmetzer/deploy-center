#!/bin/bash
# Example hooks.d script: tells the receiver which commit was started for production, so it leaves the list of what waits.
# Copy it to ~/.config/deploys/hooks.d/post-deploy-live (chmod 700).
#   WAITING_URL    the address of the receiver, https:// (http:// only on 127.0.0.1)
#   WAITING_TOKEN  its LIVE_TOKEN (it goes to curl on stdin only)
# Which repo a project builds from: ~/.config/deploys/waiting-repos.json, {"example-web": "example-org/example-web"}
# A post-deploy hook runs after the start: a build that fails later is off the list all the same.
set -u
[ -n "${WAITING_URL:-}" ] && [ -n "${WAITING_TOKEN:-}" ] && [ -n "${DEPLOYS_SHA:-}" ] || exit 0
[ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
repo="$(jq -r --arg p "${DEPLOYS_PROJECT:-}" '.[$p] // empty' "${DEPLOYS_CONFIG:-$HOME/.config/deploys}/waiting-repos.json" 2>/dev/null)"
[ -n "$repo" ] || exit 0
case "$WAITING_TOKEN" in *[!A-Za-z0-9_-]*) echo "waiting: the token may hold letters, digits, _ and - only" >&2; exit 0 ;; esac
case "$WAITING_URL" in *[!A-Za-z0-9.:/_-]*) echo "waiting: WAITING_URL is not a plain address" >&2; exit 0 ;; https://*|http://127.0.0.1:*) ;; *) echo "waiting: WAITING_URL needs https://" >&2; exit 0 ;; esac
code="$(printf 'url = "%s/live"\nheader = "Authorization: Bearer %s"\n' "${WAITING_URL%/}" "$WAITING_TOKEN" \
  | curl -sS -K - --max-time 15 -H 'Content-Type: application/json' -o /dev/null -w '%{http_code}' \
      --data-binary "$(jq -nc --arg r "$repo" --arg s "$DEPLOYS_SHA" '{repo:$r, sha:$s}')" 2>/dev/null)" || code=000
case "$code" in 2*) ;; *) echo "waiting: the receiver answered HTTP $code" >&2 ;; esac
exit 0
