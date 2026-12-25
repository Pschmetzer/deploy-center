#!/bin/bash
# report.sh — sends `deploys changed --json` to the App Home worker: the name, platform and commit count of what waits,
# nothing else. Read-only: it deploys nothing. Run it from launchd or cron, for example every 15 minutes.
#
#   APP_HOME_URL=https://slack-app-home.example.workers.dev  REPORT_TOKEN_FILE=~/.config/deploys/app-home-token  report.sh
#
# Env: APP_HOME_URL (https), REPORT_TOKEN or REPORT_TOKEN_FILE (chmod 600), DEPLOYS (the CLI, default "deploys")
set -uo pipefail
url="${APP_HOME_URL:-}"
case "$url" in https://*|http://127.0.0.1:*) ;; *) echo "Set APP_HOME_URL to the https address of the worker." >&2; exit 2 ;; esac
token="${REPORT_TOKEN:-}"
[ -n "$token" ] || token="$(head -n 1 "${REPORT_TOKEN_FILE:-/dev/null}" 2>/dev/null)"
case "$token" in ''|*[!A-Za-z0-9._~+/=-]*) echo "Set REPORT_TOKEN or REPORT_TOKEN_FILE (letters, digits and . _ ~ + / = - only)." >&2; exit 2 ;; esac
command -v jq >/dev/null 2>&1 || { echo "jq is missing (brew install jq)" >&2; exit 1; }
rc=0
list="$("${DEPLOYS:-deploys}" changed --json </dev/null)" || rc=$?
# Exit 1 with a list: some projects could not be read, so the list is marked partial. No list: nothing is sent.
body="$(jq -ce --argjson partial "$([ "$rc" = 0 ] && echo false || echo true)" \
  'if type == "array" then {partial: $partial, projects: [.[] | {name, platform, pendingCommits}]} else error("no list") end' <<<"$list" 2>/dev/null)" \
  || { echo "deploys changed --json gave no list (exit $rc); nothing was sent." >&2; exit 1; }
# The token goes to curl on stdin, never on its command line.
printf 'header = "Authorization: Bearer %s"\n' "$token" \
  | curl -sS --fail --max-time 30 -K - -H 'Content-Type: application/json' --data-raw "$body" "${url%/}/report" >/dev/null \
  || { echo "The worker did not take the list." >&2; exit 1; }
