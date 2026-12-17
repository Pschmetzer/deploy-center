#!/bin/bash
# deploys mcp-policy (lib/x-mcp-policy.sh): the MCP server's rule file, written without JSON by hand. Local files only.
. "$(dirname "$0")/lib.sh"
set +e
f="$DEPLOYS_CONFIG/mcp-policy.json"
has "no file: the environment decides" "$(cli mcp-policy)" "No mcp-policy.json: each client's environment decides"
expect "no file: {} as JSON" "$(cli --json mcp-policy)" "{}"
cli mcp-policy set writes preview >/dev/null; cli mcp-policy set projects 'shop, vercel:api,shop' >/dev/null
cli mcp-policy set max-deploys 2 >/dev/null; cli mcp-policy set max-per-hour 05 >/dev/null
expect "the file the server reads" "$(jq -cS . "$f")" '{"allowProjects":["shop","vercel:api"],"maxDeploys":2,"maxPerHour":5,"writes":"preview"}'
has "show" "$(cli mcp-policy show)" "projects      shop, vercel:api"
cli mcp-policy set writes all >/dev/null 2>&1; expect "writes is off, preview or on: exit 2" "$?" 2
cli mcp-policy set max-deploys 0 >/dev/null 2>&1; expect "max-deploys 0: exit 2" "$?" 2
cli mcp-policy set max-deploys x >/dev/null 2>&1; expect "a cap that is no number: exit 2" "$?" 2
cli mcp-policy set projects '$(rm)' >/dev/null 2>&1; expect "a project with odd characters: exit 2" "$?" 2
cli mcp-policy set colour red >/dev/null 2>&1; expect "an unknown rule: exit 2" "$?" 2
cli mcp-policy clear projects >/dev/null; expect "clear one rule" "$(jq -c 'has("allowProjects")' "$f")" "false"
echo '{' > "$f"
cli mcp-policy set writes off >/dev/null 2>&1; expect "a damaged file is not written over" "$?:$(cat "$f")" "1:{"
has "a damaged file is said" "$(cli mcp-policy)" "damaged"
has "a damaged file says why" "$(cli mcp-policy)" "(it is not JSON)"
echo '{"writes":"of"}' > "$f"
expect "a value the server refuses is said, as the server says it" "$(cli --json mcp-policy | jq -c .)" '{"damaged":true,"why":"writes is not off, preview or on","writes":"off"}'
echo '{"maxDeploys":1.5}' > "$f"
has "a number that is not whole" "$(cli mcp-policy)" "maxDeploys is not a whole number"
echo '{"allowProjects":["shop"," "]}' > "$f"
has "an empty project name" "$(cli mcp-policy)" "allowProjects is not a list of names"
echo '{"writes":"preview","maxPerHour":0}' > "$f"
has "a good file shows its rules" "$(cli mcp-policy)" "writes        preview"
cli mcp-policy clear >/dev/null; expect "clear removes the file" "$([ -e "$f" ] && echo there || echo gone)" "gone"
exit "$fails"
