# shellcheck shell=bash
# lib/x-mcp-shared.sh — `deploys mcp-shared`: one MCP server for every Claude Code session (integrations/mcp, --http)
# instead of one node process each.
#
#   deploys mcp-shared status   how Claude Code is registered, and whether the shared server answers
#   deploys mcp-shared on       start it (a LaunchAgent that keeps it alive) and register it in Claude Code
#   deploys mcp-shared off      back to one process per session (stdio), as registered before
#
# It takes over the settings of the registration that is there (deploying on or off, session control). It listens on
# 127.0.0.1 only and wants the token of <config>/mcp-token (mode 600); Claude Code reads it through a headers helper,
# so it is on no command line and in no Claude file. Only the user-scope entry of Claude Code is changed: Claude
# Desktop speaks stdio only and keeps its own process.
# Tests set DEPLOYS_MCPSHARED_JSON (in place of ~/.claude.json) and stand-ins for claude, launchctl and curl on PATH.
# Sourced by deploys; uses die, die_usage, atomic_write, job_plist, journal_add, CONFIG_DIR.
# x-command: mcp-shared | one MCP server for all Claude Code sessions | deploys mcp-shared on|off|status

MCPSHARED_LABEL="app.deploycenter.mcp"
mcpshared_port() { echo "${DEPLOYS_MCP_PORT:-47613}"; }
mcpshared_entry() { jq -c '.mcpServers["deploy-center"] // empty' "${DEPLOYS_MCPSHARED_JSON:-$HOME/.claude.json}" 2>/dev/null; }
mcpshared_healthy() { curl -fsS --max-time 2 "http://127.0.0.1:$(mcpshared_port)/health" >/dev/null 2>&1; }

mcpshared_register() {  # mcpshared_register <entry json>: replaces the user-scope entry
  claude mcp remove deploy-center --scope user >/dev/null 2>&1 || true
  claude mcp add-json --scope user deploy-center "$1" >/dev/null
}

mcpshared_stop() {
  local plist; plist="$(job_plist "$MCPSHARED_LABEL")"
  launchctl bootout "gui/$(id -u)/$MCPSHARED_LABEL" >/dev/null 2>&1 || true
  rm -f "$plist"
}

mcpshared_on() {
  local entry node server token="$CONFIG_DIR/mcp-token" helper="$CONFIG_DIR/mcp-headers.sh" plist i=0
  command -v claude >/dev/null 2>&1 || die "mcp-shared needs the claude command on PATH."
  entry="$(mcpshared_entry)"
  [ -n "$entry" ] || die "Claude Code has no deploy-center server yet. Connect it first (the app: Settings > Claude)."
  if [ "$(jq -r '.type // "stdio"' <<<"$entry")" = http ]; then
    entry="$(cat "$CONFIG_DIR/mcp-shared-prev.json" 2>/dev/null)" || entry=""
    [ -n "$entry" ] || die "Already registered over HTTP, and the earlier registration is not kept: remove it and connect again."
  fi
  node="$(jq -r .command <<<"$entry")"; server="$(jq -r '.args[0]' <<<"$entry")"
  [ -x "$node" ] && [ -f "$server" ] && [ -f "${server%/*}/http.mjs" ] || die "The registered server has no shared mode (update Deploy Center): $server"
  refuse_translocated "$server"
  mkdir -p "$CONFIG_DIR"
  [ -s "$token" ] || (umask 077; openssl rand -hex 32 > "$token") || die "Could not make a token."
  chmod 600 "$token"
  printf '#!/bin/sh\nprintf '\''{"Authorization":"Bearer %%s"}'\'' "$(cat '\''%s'\'')"\n' "$token" > "$helper"; chmod 700 "$helper"
  printf '%s\n' "$entry" | atomic_write "$CONFIG_DIR/mcp-shared-prev.json"
  plist="$(job_plist "$MCPSHARED_LABEL")"; mkdir -p "${plist%/*}" "$HOME/Library/Logs"
  jq -n --arg l "$MCPSHARED_LABEL" --arg n "$node" --arg s "$server" --arg port "$(mcpshared_port)" --arg log "$HOME/Library/Logs/deploys-mcp.log" \
    --arg cfg "${CONFIG_BASE:-$CONFIG_DIR}" --arg prof "${DEPLOYS_PROFILE:-}" --argjson e "$entry" '{Label: $l, ProgramArguments: [$n, $s, "--http"], RunAtLoad: true, KeepAlive: true,
      ThrottleInterval: 30, StandardOutPath: $log, StandardErrorPath: $log,
      EnvironmentVariables: (($e.env // {}) + {DEPLOYS_MCP_PORT: $port, DEPLOYS_CONFIG: $cfg} + (if $prof == "" then {} else {DEPLOYS_PROFILE: $prof} end))}' > "$plist"
  plutil -convert xml1 "$plist" >/dev/null 2>&1 || true
  launchctl bootout "gui/$(id -u)/$MCPSHARED_LABEL" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$(id -u)" "$plist" || { mcpshared_stop; die "The LaunchAgent did not load; nothing was registered."; }
  until mcpshared_healthy; do
    i=$((i + 1)); [ "$i" -lt 20 ] || { mcpshared_stop; die "The shared server did not answer; nothing was registered. Log: ~/Library/Logs/deploys-mcp.log"; }
    sleep 0.5
  done
  mcpshared_register "$(jq -nc --arg u "http://127.0.0.1:$(mcpshared_port)/mcp" --arg h "'$helper'" '{type: "http", url: $u, headersHelper: $h}')" \
    || { mcpshared_register "$entry" || true; mcpshared_stop; die "Claude Code did not take the entry; the earlier one is back."; }
  journal_add claude mcp other "One shared MCP server for all Claude Code sessions" 2>/dev/null || true
  echo "Shared MCP server running; new Claude Code sessions use it. Running ones keep their own until they are restarted."
}

mcpshared_off() {
  local prev; prev="$(cat "$CONFIG_DIR/mcp-shared-prev.json" 2>/dev/null)" || prev=""
  if [ "$(mcpshared_entry | jq -r '.type // "stdio"' 2>/dev/null)" = http ]; then
    [ -n "$prev" ] || die "The earlier registration is not kept: connect again in the app (Settings > Claude)."
    mcpshared_register "$prev" || die "Claude Code did not take the earlier entry; the shared server keeps running."
  fi
  mcpshared_stop
  echo "One MCP process per session again (stdio)."
}

x_mcp_shared_main() {
  [ $# -le 1 ] || die_usage "Usage: deploys mcp-shared on|off|status"
  case "${1:-status}" in
    on) mcpshared_on ;;
    off) mcpshared_off ;;
    status)
      if [ "${json:-0}" = 1 ]; then
        ps -Ao rss=,args= | awk '/mcp\/server\.mjs/ && !/disclaimer|awk/ { n++; r += $1 } END { printf "%d %d\n", n, r / 1024 }' \
          | jq -Rc --argjson e "$(mcpshared_entry | jq -c . 2>/dev/null | grep . || echo null)" --argjson up "$(mcpshared_healthy && echo true || echo false)" \
            'split(" ") | {registered:($e != null), shared:($e.type == "http"), answers:$up, processes:(.[0] | tonumber), mb:(.[1] | tonumber)}'
        return
      fi
      echo "Claude Code: $(mcpshared_entry | jq -r 'if .type == "http" then "shared server (" + .url + ")" else "one process per session (stdio)" end' 2>/dev/null || echo "not registered")"
      if mcpshared_healthy; then echo "Shared server: answers"; else echo "Shared server: not running"; fi
      ps -Ao rss=,args= | awk '/mcp\/server\.mjs/ && !/disclaimer|awk/ { n++; r += $1 } END { printf "MCP processes: %d, %d MB\n", n, r / 1024 }' ;;
    *) die_usage "Usage: deploys mcp-shared on|off|status" ;;
  esac
}
