#!/bin/bash
# after-subagent.sh — Claude Code hook (plugin deploy-center) for SubagentStop. Hands the hook input to
# `deploys agents record-run`, which appends the run (repo, agent, model, tokens, an API-price estimate, the start of the
# answer) to agent-runs.jsonl in Deploy Center's config folder; `deploys agents runs` and the app's Agents card show them.
# Local only: no network. Runs in the background, so the session never waits. Silent and off with DEPLOYS_AGENT_RUNS=off
# or the plugin option agent_runs set to false; also when the deploys CLI is not installed.

input="$(cat)"
for v in "${DEPLOYS_AGENT_RUNS:-}" "${CLAUDE_PLUGIN_OPTION_AGENT_RUNS:-}"; do
  case "$v" in off|false|0|no) exit 0 ;; esac
done
cli="$(dirname "$0")/../bin/deploys"
[ -x "$cli" ] || cli="$(command -v deploys)" || exit 0
( printf '%s' "$input" | "$cli" agents record-run >/dev/null 2>&1 & )
exit 0
