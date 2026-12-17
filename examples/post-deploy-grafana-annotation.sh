#!/bin/bash
# Example hooks.d script: after a start from deploys, an annotation in Grafana ("example-web started on vercel,
# abc1234"), so a deploy shows as a line in every dashboard graph. Copy it to ~/.config/deploys/hooks.d/post-deploy-grafana
# (chmod 700). Needs curl and jq.
#   GRAFANA_URL    https://grafana.example.com   (https only)
#   GRAFANA_TOKEN  a service account token with the role Editor (it goes to curl on stdin, never on a command line)
# A post-deploy hook cannot stop anything; this one only reports.
set -u
[ -n "${GRAFANA_URL:-}" ] && [ -n "${GRAFANA_TOKEN:-}" ] || exit 0
case "$GRAFANA_URL" in https://*) ;; *) echo "grafana-annotation: GRAFANA_URL must be https" >&2; exit 0 ;; esac
case "$GRAFANA_TOKEN" in *[!A-Za-z0-9._~+/=-]*) echo "grafana-annotation: the token has a character a token cannot have" >&2; exit 0 ;; esac
text="${DEPLOYS_PROJECT:-?} started on ${DEPLOYS_PLATFORM:-?}${DEPLOYS_SHA:+, ${DEPLOYS_SHA:0:7}}"
# A name is data from outside: no control characters, at most 200 characters.
text="$(printf '%s' "$text" | tr -d '[:cntrl:]')"; text="${text:0:200}"
# Milliseconds since 1970; tags to filter by in a dashboard.
body="$(jq -cn --arg t "$text" --arg p "${DEPLOYS_PROJECT:-}" --arg h "${DEPLOYS_PLATFORM:-}" --arg e "${DEPLOYS_TARGET:-production}" \
  '{time: (now * 1000 | floor), text: $t, tags: (["deploy", $e] + (if $p == "" then [] else [$p] end) + (if $h == "" then [] else [$h] end))}')"
code="$(printf 'url = "%s/api/annotations"\nheader = "Authorization: Bearer %s"\n' "${GRAFANA_URL%/}" "$GRAFANA_TOKEN" \
  | curl -sS --proto =https --proto-redir =https -K - --max-time 20 -H 'Content-Type: application/json' --data-binary "$body" \
      -o /dev/null -w '%{http_code}' 2>/dev/null)" || code=000
case "$code" in 2*) echo "grafana-annotation: $text" >&2 ;; *) echo "grafana-annotation: Grafana answered HTTP $code, no annotation" >&2 ;; esac
exit 0
