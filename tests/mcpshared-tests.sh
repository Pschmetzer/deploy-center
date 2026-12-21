#!/bin/bash
# tests/mcpshared-tests.sh — `deploys mcp-shared`: registering the shared MCP server and going back. Stand-ins only.
set -u
. "$(dirname "$0")/isolate.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T" "$HOME"' EXIT
export DEPLOYS_CONFIG="$T/config" DEPLOYS_MCPSHARED_JSON="$T/claude.json"; mkdir -p "$DEPLOYS_CONFIG" "$T/bin" "$T/app/mcp"
: > "$T/app/mcp/server.mjs"; : > "$T/app/mcp/http.mjs"
printf '#!/bin/sh\necho "$*" >> "%s"\n' "$T/claude.log" > "$T/bin/claude"
for c in launchctl curl; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; done
chmod +x "$T/bin/"*; export PATH="$T/bin:$PATH"
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }
jq -n --arg s "$T/app/mcp/server.mjs" '{mcpServers: {"deploy-center": {type: "stdio", command: "/bin/sh", args: [$s], env: {DEPLOYS_MCP_ALLOW_DEPLOY: "1"}}}}' > "$T/claude.json"

bash "$ROOT/deploys" mcp-shared on >/dev/null 2>&1 && ok "on" || bad "on"
plist="$HOME/Library/LaunchAgents/app.deploycenter.mcp.plist"
grep -q -- '--http' "$plist" && grep -q 'DEPLOYS_MCP_ALLOW_DEPLOY' "$plist" && ok "the agent runs --http with the registration's settings" || bad "plist"
token="$(cat "$DEPLOYS_CONFIG/mcp-token")"
[ "${#token}" = 64 ] && [ "$(stat -c %a "$DEPLOYS_CONFIG/mcp-token" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/mcp-token")" = 600 ] && ok "a token, readable by its owner only" || bad "token"
grep -q "$token" "$T/claude.log" "$plist" && bad "the token is on a command line or in the plist" || ok "the token is on no command line"
grep -q 'add-json --scope user deploy-center {"type":"http"' "$T/claude.log" && ok "registered over HTTP" || bad "register: $(cat "$T/claude.log")"
[ "$("$DEPLOYS_CONFIG/mcp-headers.sh")" = "{\"Authorization\":\"Bearer $token\"}" ] && ok "the headers helper gives the token" || bad "helper"
jq '.mcpServers["deploy-center"] = {type: "http", url: "x"}' "$T/claude.json" > "$T/c" && mv "$T/c" "$T/claude.json"
: > "$T/claude.log"; bash "$ROOT/deploys" mcp-shared off >/dev/null 2>&1
grep -q 'add-json --scope user deploy-center {"type":"stdio"' "$T/claude.log" && [ ! -e "$plist" ] && ok "off brings stdio back" || bad "off: $(cat "$T/claude.log")"
exit "$fail"
