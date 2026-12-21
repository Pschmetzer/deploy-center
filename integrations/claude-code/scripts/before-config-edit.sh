#!/bin/bash
# before-config-edit.sh — Claude Code PreToolUse hook (matcher "Edit|Write|MultiEdit"). Editing the files that hold the
# deploy window, rules, ignore list and schedule lifts a freeze as surely as `deploys freeze clear`: the user is asked
# first, and so is an edit of a settings or MCP file that sets one of the MCP server's write rules. Never allows, never
# denies; always exits 0. Off with DEPLOYS_DEPLOY_GATE=off, as before-deploy.sh.
input="$(cat)"
for v in "${DEPLOYS_DEPLOY_GATE:-}" "${CLAUDE_PLUGIN_OPTION_DEPLOY_GATE:-}"; do
  case "$v" in off|false|0|no) exit 0 ;; esac
done
command -v jq >/dev/null 2>&1 || exit 0
f="$(jq -r '.tool_input.file_path // .tool_input.path // empty' <<<"$input" 2>/dev/null)"
# A settings or MCP file (.mcp.json, ~/.claude.json, settings.json, a shell profile, a .env) whose new text sets one of
# the MCP server's write rules or switches the deploy gate off: with DEPLOYS_MCP_CONFIRM=client the server deploys
# without asking the human, so the human is asked now. Code and docs (.mjs, .md, .sh ...) that name them are left alone.
case "${f##*/}" in
  *.json|*.jsonc|*.json5|*.toml|*.yaml|*.yml|*.env|.env.*|*.plist|*.conf|.*rc|.*profile|.zshenv)
    text="$(jq -r '[.tool_input.content, .tool_input.new_string, (.tool_input.edits // [] | .[]? | .new_string)] | map(select(type == "string")) | join("\n")' <<<"$input" 2>/dev/null)"
    if printf '%s' "$text" | grep -Eq '(^|[^A-Za-z0-9_])(DEPLOYS_MCP_(ALLOW_DEPLOY|CONFIRM|MAX_DEPLOYS|MAX_PER_HOUR|ALLOW_PROJECTS|ALLOW_REPOS)|DEPLOYS_DEPLOY_GATE|CLAUDE_PLUGIN_OPTION_DEPLOY_GATE)([^A-Za-z0-9_]|$)'; then
      jq -cn --arg f "${f##*/}" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision: "ask",permissionDecisionReason:("Deploy Center: this edit of " + $f + " sets a write rule of the deploys MCP server or the deploy gate (who confirms a deploy, how many, which projects). Confirm only if the user asked for it.")}}'
      exit 0
    fi ;;
esac
# A config folder of one's own (DEPLOYS_CONFIG) holds the same files: checked as if it were .../deploys.
[ -z "${DEPLOYS_CONFIG:-}" ] || case "$f" in "${DEPLOYS_CONFIG%/}"/*) f="/deploys/${f#"${DEPLOYS_CONFIG%/}"/}" ;; esac
case "$f" in
  */deploys/window.json|*/deploys/rules.json|*/deploys/ignored.json|*/deploys/overrides.json|*/deploys/vercel-repos.json|*/deploys/schedule.json) ;;
  # Observer mode, the hosts that are on, the MCP server's hourly deploy count.
  */deploys/readonly|*/deploys/providers.json|*/deploys/mcp-starts.json|*/deploys/mcp-policy.json) ;;
  *) exit 0 ;;
esac
jq -cn --arg f "${f##*/}" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision: "ask",permissionDecisionReason:("Deploy Center: this edits " + $f + ", which holds the deploy window, rules, ignore list or another safeguard (observer mode, the MCP deploy cap). Confirm only if the user asked for it.")}}'
exit 0
