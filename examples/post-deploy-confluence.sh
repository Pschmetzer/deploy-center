#!/bin/bash
# Example hooks.d script: after a production start from deploys, a Confluence Cloud page with what that deploy brings,
# below a page you choose. Copy it to ~/.config/deploys/hooks.d/post-deploy-confluence (chmod 700). Needs curl, jq and
# `deploys` in PATH (or DEPLOYS_BIN with its full path).
#   CONFLUENCE_URL     https://your-site.atlassian.net   (https only)
#   CONFLUENCE_USER    the e-mail address of the account
#   CONFLUENCE_TOKEN   its API token (user and token go to curl on stdin, never on a command line)
#   CONFLUENCE_SPACE   the space's id, a number
#   CONFLUENCE_PARENT  optional: the id of the page the new ones go below
# A post-deploy hook cannot stop anything; this one only reports. It runs after the start: the page says what was
# started, not that the build succeeded.
set -u
[ -n "${CONFLUENCE_URL:-}" ] && [ -n "${CONFLUENCE_USER:-}" ] && [ -n "${CONFLUENCE_TOKEN:-}" ] || exit 0
[ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
[[ "$CONFLUENCE_URL" =~ ^https://[A-Za-z0-9.-]+/?$ ]] || { echo "confluence: CONFLUENCE_URL must be https://<host>" >&2; exit 0; }
case "$CONFLUENCE_USER$CONFLUENCE_TOKEN" in *[!A-Za-z0-9._~+/=@-]*) echo "confluence: user or token has a character it cannot have" >&2; exit 0 ;; esac
case "${CONFLUENCE_SPACE:-}" in ''|*[!0-9]*) echo "confluence: CONFLUENCE_SPACE must be the space's id, a number" >&2; exit 0 ;; esac
case "${CONFLUENCE_PARENT:-}" in *[!0-9]*) echo "confluence: CONFLUENCE_PARENT must be a page id, a number" >&2; exit 0 ;; esac
notes="$("${DEPLOYS_BIN:-deploys}" notes "${DEPLOYS_PROJECT:-}" --format markdown 2>/dev/null </dev/null)" || notes=""
# The title must be unique in the space, so it carries the time and the commit. @html escapes the text for the page.
body="$(printf '%s' "$notes" | jq -cRs --arg space "$CONFLUENCE_SPACE" --arg parent "${CONFLUENCE_PARENT:-}" --arg p "${DEPLOYS_PROJECT:-?}" --arg s "${DEPLOYS_SHA:-}" '
  [split("\n")[] | select(test("^\\s*[-*] ")) | sub("^\\s*[-*] +"; "")] as $l
  | {spaceId: $space, status: "current", title: "\($p): \(now | strftime("%Y-%m-%d %H:%M:%S")) UTC\(if $s == "" then "" else " (\($s[0:7]))" end)"[0:250],
     body: {representation: "storage", value: (if $l == [] then "<p>No list of changes.</p>" else "<ul>" + ([$l[] | "<li>" + @html + "</li>"] | add) + "</ul>" end)}}
  | if $parent == "" then . else . + {parentId: $parent} end')" || { echo "confluence: no page (jq failed)" >&2; exit 0; }
code="$(printf 'url = "%s/wiki/api/v2/pages"\nuser = "%s:%s"\n' "${CONFLUENCE_URL%/}" "$CONFLUENCE_USER" "$CONFLUENCE_TOKEN" \
  | curl -sS --proto =https --proto-redir =https -K - --max-time 20 -H 'Content-Type: application/json' \
      --data-binary "$body" -o /dev/null -w '%{http_code}' 2>/dev/null)" || code=000
case "$code" in 2*) echo "confluence: a page for ${DEPLOYS_PROJECT:-?}" >&2 ;; *) echo "confluence: Confluence answered HTTP $code, no page" >&2 ;; esac
exit 0
