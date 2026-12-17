#!/bin/bash
# Example hooks.d script: after a start from deploys, an event in Datadog ("example-web started on vercel, abc1234"),
# so a deploy shows as a marker on every dashboard graph. Copy it to ~/.config/deploys/hooks.d/post-deploy-datadog
# (chmod 700). Needs curl and jq.
#   DD_SITE     the Datadog site, default datadoghq.com (also datadoghq.eu, us3.datadoghq.com ...)
#   DD_API_KEY  an API key (it goes to curl on stdin, never on a command line)
# A post-deploy hook cannot stop anything; this one only reports.
set -u
[ -n "${DD_API_KEY:-}" ] || exit 0
site="${DD_SITE:-datadoghq.com}"
case "$site" in ""|*[!A-Za-z0-9.-]*) echo "datadog-event: DD_SITE is not a host name" >&2; exit 0 ;; esac
case "$DD_API_KEY" in *[!A-Za-z0-9]*) echo "datadog-event: the key has a character a key cannot have" >&2; exit 0 ;; esac
text="${DEPLOYS_PROJECT:-?} started on ${DEPLOYS_PLATFORM:-?}${DEPLOYS_SHA:+, ${DEPLOYS_SHA:0:7}}"
body="$(jq -cn --arg t "$text" --arg p "${DEPLOYS_PROJECT:-}" --arg e "${DEPLOYS_TARGET:-production}" \
  '{title: $t, text: $t, alert_type: "info", source_type_name: "deploy-center",
    tags: (["deploy", "env:" + $e] + (if $p == "" then [] else ["project:" + $p] end))}')"
code="$(printf 'url = "https://api.%s/api/v1/events"\nheader = "DD-API-KEY: %s"\n' "$site" "$DD_API_KEY" \
  | curl -sS --proto =https --proto-redir =https -K - --max-time 20 -H 'Content-Type: application/json' --data-binary "$body" \
      -o /dev/null -w '%{http_code}' 2>/dev/null)" || code=000
case "$code" in 2*) echo "datadog-event: $text" >&2 ;; *) echo "datadog-event: Datadog answered HTTP $code, no event" >&2 ;; esac
exit 0
