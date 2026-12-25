#!/bin/bash
# Example hooks.d script: after a production start from deploys, a page in a Notion database with what that deploy
# brings ("example-web: 2026-12-01", one bullet per change). Copy it to ~/.config/deploys/hooks.d/post-deploy-notion
# (chmod 700). Needs curl, jq and `deploys` in PATH (or DEPLOYS_BIN with its full path).
#   NOTION_TOKEN     the secret of an integration that the database is shared with (it goes to curl on stdin only)
#   NOTION_DATABASE  the database id: the 32 hex digits in its address
#   NOTION_TITLE     optional: the name of the title column, default "Name"
# A post-deploy hook cannot stop anything; this one only reports. It runs after the start: the page says what was
# started, not that the build succeeded.
set -u
[ -n "${NOTION_TOKEN:-}" ] && [ -n "${NOTION_DATABASE:-}" ] || exit 0
[ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
case "$NOTION_TOKEN" in *[!A-Za-z0-9_-]*) echo "notion: the token has a character a token cannot have" >&2; exit 0 ;; esac
db="$(printf '%s' "$NOTION_DATABASE" | tr -d '-')"
[[ "$db" =~ ^[0-9a-fA-F]{32}$ ]] || { echo "notion: NOTION_DATABASE is not a database id" >&2; exit 0; }
# What this deploy brings: the changes of this project on this host, up to the commit that was started (the list is newest
# first; a commit pushed since does not belong here).
notes="$("${DEPLOYS_BIN:-deploys}" notes "${DEPLOYS_PLATFORM:+$DEPLOYS_PLATFORM:}${DEPLOYS_PROJECT:-}" --json 2>/dev/null </dev/null \
  | jq -r --arg s "${DEPLOYS_SHA:-}" '[.commits[]?] | (if $s == "" then 0 else ([.[] | .sha as $c | ($c | type) == "string" and $c != "" and ($s | startswith($c))] | index(true)) end) as $i
      | if $i == null then empty else .[$i:][] | "- \(.message | sub("^(?i)(feat|fix|security|docs?)(\\([^)]*\\))?!?: *"; ""))\(if .pr then " (#\(.pr))" else "" end)" end' 2>/dev/null)" || notes=""
# Notion takes at most 100 blocks a page and 2000 characters a text.
body="$(printf '%s' "$notes" | jq -cRs --arg db "$db" --arg col "${NOTION_TITLE:-Name}" --arg p "${DEPLOYS_PROJECT:-?}" --arg s "${DEPLOYS_SHA:-}" '
  def text: [{type: "text", text: {content: .[0:2000]}}];
  ([split("\n")[] | select(test("^\\s*[-*] ")) | sub("^\\s*[-*] +"; "")] | if length > 98 then .[0:98] + ["…"] else . end) as $l
  | {parent: {database_id: $db}, properties: {($col): {title: ("\($p): \(now | strftime("%Y-%m-%d"))" | text)}},
     children: ((if $s == "" then [] else [{object: "block", type: "paragraph", paragraph: {rich_text: ("Commit \($s[0:7])" | text)}}] end)
       + [$l[] | {object: "block", type: "bulleted_list_item", bulleted_list_item: {rich_text: text}}])}')" || { echo "notion: no page (jq failed)" >&2; exit 0; }
# The page can be longer than one argument may be, so it goes to curl in a file of its own.
f="$(umask 077; mktemp)" || { echo "notion: no temp file" >&2; exit 0; }
trap 'rm -f "$f"' EXIT; printf '%s' "$body" > "$f"
code="$(printf 'url = "https://api.notion.com/v1/pages"\nheader = "Authorization: Bearer %s"\n' "$NOTION_TOKEN" \
  | curl -sS --proto =https --proto-redir =https -K - --max-time 20 -H 'Content-Type: application/json' -H 'Notion-Version: 2022-06-28' \
      --data-binary "@$f" -o /dev/null -w '%{http_code}' 2>/dev/null)" || code=000
case "$code" in 2*) echo "notion: a page for ${DEPLOYS_PROJECT:-?}" >&2 ;; *) echo "notion: Notion answered HTTP $code, no page" >&2 ;; esac
exit 0
