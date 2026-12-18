#!/bin/bash
# Example hooks.d script: after a start from deploys, count the unresolved Sentry issue groups that first showed up in
# this commit's release, and say "roll back?" when there are many. Copy it to ~/.config/deploys/hooks.d/post-deploy-sentry-issues
# (chmod 700). Needs curl and jq.
#   SENTRY_AUTH_TOKEN   a token that may read issues (it goes to curl on stdin, never on a command line)
#   SENTRY_ORG          the organization slug
#   SENTRY_PROJECT      the project slug
#   SENTRY_URL          optional, default https://sentry.io (https only; for a self-hosted Sentry)
#   SENTRY_WAIT_SECONDS optional: wait this long (0 to 900) before asking, so errors have time to arrive
#   SENTRY_ROLLBACK_AT  optional: from this many new groups on, suggest a rollback (default 5)
# The release is named by the commit, as in post-deploy-sentry-release.sh. A post-deploy hook cannot stop anything and
# this one never rolls back: it only reports, and the rollback stays a click or a command of yours.
set -u
[ -n "${SENTRY_AUTH_TOKEN:-}" ] && [ -n "${SENTRY_ORG:-}" ] && [ -n "${SENTRY_PROJECT:-}" ] && [ -n "${DEPLOYS_SHA:-}" ] || exit 0
command -v jq >/dev/null 2>&1 || { echo "sentry-issues: jq is not installed" >&2; exit 0; }
base="${SENTRY_URL:-https://sentry.io}"
case "$base" in https://*) ;; *) echo "sentry-issues: SENTRY_URL must be https" >&2; exit 0 ;; esac
case "$SENTRY_AUTH_TOKEN" in *[!A-Za-z0-9._~+/=-]*) echo "sentry-issues: the token has a character a token cannot have" >&2; exit 0 ;; esac
case "$SENTRY_ORG$SENTRY_PROJECT" in *[!A-Za-z0-9._-]*) echo "sentry-issues: org or project has a character a slug cannot have" >&2; exit 0 ;; esac
case "$DEPLOYS_SHA" in *[!0-9a-f]*) exit 0 ;; esac
limit="${SENTRY_ROLLBACK_AT:-5}"; case "$limit" in ""|*[!0-9]*) limit=5 ;; esac
wait_s="${SENTRY_WAIT_SECONDS:-0}"; case "$wait_s" in ""|*[!0-9]*) wait_s=0 ;; esac; [ "$wait_s" -le 900 ] || wait_s=900
[ "$wait_s" -eq 0 ] || sleep "$wait_s"
url="${base%/}/api/0/projects/$SENTRY_ORG/$SENTRY_PROJECT/issues/?query=firstRelease%3A$DEPLOYS_SHA%20is%3Aunresolved&limit=100"
body="$(printf 'url = "%s"\nheader = "Authorization: Bearer %s"\n' "$url" "$SENTRY_AUTH_TOKEN" \
  | curl -sS --proto =https --proto-redir =https -K - --max-time 20 2>/dev/null)" || body=""
n="$(printf '%s' "$body" | jq -r 'if type == "array" then length else empty end' 2>/dev/null)"
case "$n" in ""|*[!0-9]*) echo "sentry-issues: no answer from Sentry (token, org, project?), nothing counted" >&2; exit 0 ;; esac
sha7="${DEPLOYS_SHA:0:7}"
if [ "$n" -eq 0 ]; then echo "sentry-issues: no new issue groups in release $sha7" >&2; exit 0; fi
printf '%s' "$body" | jq -r '.[:5][] | "  \(.shortId // "?"): \((.title // "?") | gsub("[[:cntrl:]]"; "") | .[:100])"' >&2 2>/dev/null
echo "sentry-issues: $n new issue group(s) in release $sha7 (100 counted at most)" >&2
if [ "$n" -ge "$limit" ]; then echo "sentry-issues: $n is $limit or more. Roll back? deploys rollback ${DEPLOYS_PROJECT:-<project>}" >&2; fi
exit 0
