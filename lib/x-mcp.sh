# shellcheck shell=bash
# lib/x-mcp.sh — `deploys mcp`: runs the MCP server (integrations/mcp/server.mjs) over stdio, wherever this CLI has
# it, so an MCP client's entry is just `deploys mcp` instead of a path to server.mjs that differs per install:
#
#   claude mcp add deploys -- deploys mcp
#
# Looked for: $DEPLOYS_MCP_SERVER, then mcp/server.mjs next to this script (the app's bundle), then
# integrations/mcp/server.mjs of a checkout (needs `npm ci` there). The server runs this very deploys (DEPLOYS_BIN,
# when it is not set). Nothing is written to stdout: it belongs to the protocol. The server's own rules decide what
# may be deployed (DEPLOYS_MCP_ALLOW_DEPLOY and `deploys mcp-policy`). Sourced by deploys; uses SELF, SELF_DIR, die.
# x-command: mcp | run the MCP server over stdio, for an MCP client's entry (claude mcp add deploys -- deploys mcp) | deploys mcp

mcp_server_file() {
  local f
  if [ -n "${DEPLOYS_MCP_SERVER:-}" ]; then [ -f "$DEPLOYS_MCP_SERVER" ] && printf '%s\n' "$DEPLOYS_MCP_SERVER"; return; fi
  for f in "$SELF_DIR/mcp/server.mjs" "$SELF_DIR/integrations/mcp/server.mjs"; do
    if [ -f "$f" ]; then printf '%s\n' "$f"; return 0; fi
  done
  return 1
}

# A client with a window (Claude Desktop, an editor) starts with a short PATH: Homebrew's folders are tried too.
mcp_node() {
  local c
  command -v node 2>/dev/null && return 0
  for c in /opt/homebrew/bin/node /usr/local/bin/node; do [ -x "$c" ] && { printf '%s\n' "$c"; return 0; }; done
  return 1
}

x_mcp_main() {
  local server node
  server="$(mcp_server_file)" || die "The MCP server is not with this deploys. It comes with the Mac app (Deploy Center) and with a clone of https://github.com/Pschmetzer/deploy-center (integrations/mcp)."
  node="$(mcp_node)" || die "deploys mcp needs Node 22 or newer (node was not found)."
  case "$server" in
    */integrations/mcp/server.mjs) [ -d "${server%/*}/node_modules/@modelcontextprotocol" ] || die "The MCP server's packages are missing: run (cd ${server%/*} && npm ci) once." ;;
  esac
  export DEPLOYS_BIN="${DEPLOYS_BIN:-$SELF}"
  exec "$node" "$server" "$@"
}
