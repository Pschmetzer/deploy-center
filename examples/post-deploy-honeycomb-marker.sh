#!/bin/bash
# Example hooks.d script: after a start from deploys, a marker in Honeycomb, so a deploy is a line in every graph of
# the dataset. Copy it to ~/.config/deploys/hooks.d/post-deploy-honeycomb (chmod 700). Needs curl and jq.
#   HONEYCOMB_API_KEY  a key that may create markers (it goes to curl on stdin, never on a command line)
#   HONEYCOMB_DATASET  the dataset, or __all__ for the whole environment (default __all__)
# A post-deploy hook cannot stop anything; this one only reports.
set -u
[ -n "${HONEYCOMB_API_KEY:-}" ] || exit 0
ds="${HONEYCOMB_DATASET:-__all__}"
case "$ds" in ""|*[!A-Za-z0-9_.-]*) echo "honeycomb-marker: HONEYCOMB_DATASET has a character a dataset name cannot have" >&2; exit 0 ;; esac
case "$HONEYCOMB_API_KEY" in *[!A-Za-z0-9]*) echo "honeycomb-marker: the key has a character a key cannot have" >&2; exit 0 ;; esac
msg="${DEPLOYS_PROJECT:-?} started on ${DEPLOYS_PLATFORM:-?}${DEPLOYS_SHA:+, ${DEPLOYS_SHA:0:7}}"
body="$(jq -cn --arg m "$msg" '{message: $m, type: "deploy"}')"
code="$(printf 'url = "https://api.honeycomb.io/1/markers/%s"\nheader = "X-Honeycomb-Team: %s"\n' "$ds" "$HONEYCOMB_API_KEY" \
  | curl -sS --proto =https --proto-redir =https -K - --max-time 20 -H 'Content-Type: application/json' --data-binary "$body" \
      -o /dev/null -w '%{http_code}' 2>/dev/null)" || code=000
case "$code" in 2*) echo "honeycomb-marker: $msg" >&2 ;; *) echo "honeycomb-marker: Honeycomb answered HTTP $code, no marker" >&2 ;; esac
exit 0
