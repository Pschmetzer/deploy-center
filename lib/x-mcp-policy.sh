# shellcheck shell=bash
# lib/x-mcp-policy.sh — `deploys mcp-policy`: the rule file of the MCP server (integrations/mcp, <config>/mcp-policy.json)
# without writing JSON by hand. The file only narrows what each client's environment allows (DEPLOYS_MCP_ALLOW_DEPLOY and
# the others): it cannot switch deploys on, so writing it here never gives an agent more than it had.
#
#   deploys mcp-policy [show] [--json]                   the rules in the file, or that there is none
#   deploys mcp-policy set writes off|preview|on         the highest write mode any client gets
#   deploys mcp-policy set projects <a,b,platform:c>     only these may be deployed or rolled back
#   deploys mcp-policy set max-deploys <n> | max-per-hour <n>   lower caps (0 for max-per-hour: no cap of the file's own)
#   deploys mcp-policy clear [writes|projects|max-deploys|max-per-hour]   one rule, or the whole file
#
# Nothing is deployed. A running MCP server reads the file when it starts: restart the client after a change.
# Sourced by deploys; uses CONFIG_DIR, atomic_write, die, die_usage, json.
# x-command: mcp-policy | the MCP server's rule file (writes, projects, caps); it only narrows what the client's env allows | deploys mcp-policy [show] [--json] | set writes|projects|max-deploys|max-per-hour <value> | clear [<rule>]

mcp_policy_file() { echo "$CONFIG_DIR/mcp-policy.json"; }
mcp_policy_load() { jq -c 'if type == "object" then . else {} end' "$(mcp_policy_file)" 2>/dev/null || echo '{}'; }
mcp_policy_check() {
  [ ! -s "$(mcp_policy_file)" ] || jq -e 'type == "object"' "$(mcp_policy_file)" >/dev/null 2>&1 ||
    die "$(mcp_policy_file) is damaged (the MCP server turns writes off while it is): nothing was changed. Fix it, or: deploys mcp-policy clear"
}
# Why the MCP server would call the file broken (integrations/mcp/server.mjs, POLICY), or nothing when it is fine or absent.
# The server then turns writes off, so `show` says it instead of printing the values as if they held.
mcp_policy_broken() {
  local f; f="$(mcp_policy_file)"
  [ -s "$f" ] || return 0
  jq -e . "$f" >/dev/null 2>&1 || { echo "it is not JSON"; return 0; }
  jq -r 'def whole: type == "number" and . == floor and . >= 0;
    if type != "object" then "it is not a JSON object"
    elif has("writes") and (.writes | IN("off", "preview", "on") | not) then "writes is not off, preview or on"
    elif has("allowProjects") and ((.allowProjects | type) != "array" or (.allowProjects | all(type == "string" and test("\\S")) | not)) then "allowProjects is not a list of names"
    elif has("maxDeploys") and (.maxDeploys | whole | not) then "maxDeploys is not a whole number"
    elif has("maxPerHour") and (.maxPerHour | whole | not) then "maxPerHour is not a whole number"
    else empty end' "$f" 2>/dev/null
}

# The rule's name in the file.
mcp_policy_key() {
  case "$1" in
    writes) echo writes ;; projects) echo allowProjects ;; max-deploys) echo maxDeploys ;; max-per-hour) echo maxPerHour ;;
    *) return 1 ;;
  esac
}

mcp_policy_show() {
  local f; f="$(mcp_policy_file)"
  if [ "${json:-0}" = 1 ]; then
    local why; why="$(mcp_policy_broken)"
    if [ -n "$why" ]; then jq -cn --arg w "$why" '{damaged:true, why:$w, writes:"off"}'
    elif [ -s "$f" ]; then jq -c . "$f"; else echo '{}'; fi
    return 0
  fi
  if [ ! -s "$f" ]; then
    echo "No mcp-policy.json: each client's environment decides (DEPLOYS_MCP_ALLOW_DEPLOY, DEPLOYS_MCP_ALLOW_PROJECTS ...)."
    echo "Narrow it for every client: deploys mcp-policy set writes preview"
    return 0
  fi
  local why; why="$(mcp_policy_broken)"
  [ -z "$why" ] || { echo "mcp-policy.json is damaged ($why): the MCP server turns writes off until it is fixed (deploys mcp-policy clear)."; return 0; }
  jq -r '"MCP policy (it only narrows what the environment of a client allows):",
    "  writes        \(.writes // "as the environment says")",
    "  projects      \(if .allowProjects then (.allowProjects | join(", ")) else "as the environment says" end)",
    "  max-deploys   \(.maxDeploys // "as the environment says")",
    "  max-per-hour  \(.maxPerHour // "as the environment says")",
    "Restart the MCP client after a change: the server reads the file when it starts."' "$f"
}

x_mcp_policy_main() {
  local sub="${1:-show}" f k v; f="$(mcp_policy_file)"
  [ "$#" -eq 0 ] || shift
  case "$sub" in
    show) [ "$#" = 0 ] || die_usage "Usage: deploys mcp-policy [show] [--json]"; mcp_policy_show ;;
    set)
      [ "$#" = 2 ] || die_usage "Usage: deploys mcp-policy set writes|projects|max-deploys|max-per-hour <value>"
      k="$(mcp_policy_key "$1")" || die_usage "No rule \"$1\": writes, projects, max-deploys or max-per-hour"
      case "$1" in
        writes) case "$2" in off|preview|on) v="$(jq -n --arg v "$2" '$v')" ;; *) die_usage "writes is off, preview or on" ;; esac ;;
        projects)
          v="$(printf '%s' "$2" | jq -Rc 'split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)) | unique')"
          [ "$(jq length <<<"$v")" -gt 0 ] || die_usage "Give at least one project: deploys mcp-policy set projects shop,vercel:api"
          jq -e 'all(.[]; test("^[A-Za-z0-9._:/-]+$"))' <<<"$v" >/dev/null || die_usage "A project is a name or platform:name (letters, digits, . _ - : /)" ;;
        *) case "$2" in ""|*[!0-9]*) die_usage "$1 is a whole number (0 or more)" ;; esac
           [ "${#2}" -le 6 ] || die_usage "$1 is a whole number up to 999999"
           v="$((10#$2))"
           [ "$1" != max-deploys ] || [ "$v" -ge 1 ] || die_usage "max-deploys is 1 or more (writes off turns deploys off)" ;;
      esac
      mcp_policy_check
      mcp_policy_load | jq --arg k "$k" --argjson v "$v" '. + {($k): $v}' | atomic_write "$f" || die "Could not write $f"
      echo "mcp-policy: $1 = $(jq -r 'if type == "array" then join(", ") else tostring end' <<<"$v"). Restart the MCP client to use it." ;;
    clear)
      [ "$#" -le 1 ] || die_usage "Usage: deploys mcp-policy clear [writes|projects|max-deploys|max-per-hour]"
      if [ "$#" = 0 ]; then rm -f "$f" || die "Could not remove $f"; echo "mcp-policy.json removed: each client's environment decides again."; return 0; fi
      k="$(mcp_policy_key "$1")" || die_usage "No rule \"$1\": writes, projects, max-deploys or max-per-hour"
      mcp_policy_check
      mcp_policy_load | jq --arg k "$k" 'del(.[$k])' | atomic_write "$f" || die "Could not write $f"
      echo "mcp-policy: $1 is as the environment says again." ;;
    *) die_usage "Usage: deploys mcp-policy [show] [--json] | set writes|projects|max-deploys|max-per-hour <value> | clear [<rule>]" ;;
  esac
}
