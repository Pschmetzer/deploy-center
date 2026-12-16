# shellcheck shell=bash disable=SC2034  # COSTS_TEXT and BUDGET_TEXT are read by deploys
# lib/cliout.sh - output helpers of deploys (docs/IDEEN-6.md section 3): errors as JSON with --json, a summary
# for people where JSON goes to a terminal, desktop notifications on macOS and Linux, and the autofix rule for
# every host with build logs. Sourced by deploys; uses json, args, PROVIDERS, meta_flag, is_provider and
# with_timeout from there.

# die_json <message>: with --json the error as one line {"error":{code,message}} on stdout, next to the text on
# stderr. Only in the command itself (BASH_SUBSHELL 0): inside $(…) stdout is data a caller reads. Not for deploy and
# deploy-changed: their stdout may already hold the starts made before the error.
die_json() {
  [ "${json:-0}" = 1 ] && [ "${BASH_SUBSHELL:-0}" = 0 ] && command -v jq >/dev/null 2>&1 || return 0
  case "${args[0]:-} ${args[1]:-}" in "deploy "*|"deploy-changed "*|*" deploy-json") return 0 ;; esac
  local code=error
  case "$1" in Usage:*|Unknown\ option*|Unknown\ command*) code=usage ;; *[Tt]oken*|*[Nn]ot\ logged\ in*|*401*|*403*) code=auth ;; esac
  jq -cn --arg c "$code" --arg m "$1" '{error:{code:$c, message:$m}}' 2>/dev/null || true
}

# for_people <jq program>: JSON on stdin. A terminal without --json gets the program's text; a pipe, a file
# or --json the JSON as it is (the app and scripts read that).
for_people() {
  if [ "${json:-0}" = 0 ] && [ -t 1 ]; then jq -r "$1"; else cat; fi
}
BUDGET_TEXT='if . == null then "GitHub: the rate limit could not be read (gh missing or not logged in?)"
  else "GitHub API: \(.remaining) of \(.limit) calls left this hour, full again at \(.reset | strflocaltime("%H:%M"))." end'
COSTS_TEXT='def usd: . * 100 | round / 100 | tostring | "$" + .;
  "DAY         TOTAL     BUILD",
  (.days[] | "\(.day)  \(.total | usd | .[0:9] + (" " * (9 - (.[0:9] | length))))  \(.build | usd)"),
  "",
  (.months[] | "\(.month): \(.total | usd) in all, \(.build | usd) builds (\(.days) days read)"),
  (if .missingDays > 0 then "\(.missingDays) days could not be read and are left out." else empty end),
  "", "Builds, last 7 days:",
  (.projects[:10][] | "  \(.name): \(.build | usd)\(if .builds then " in \(.builds) builds" else "" end)"),
  "", "As JSON: deploys costs --json"'

# desktop_notify <text>: a notification on this computer. macOS: osascript. Linux with a desktop session:
# notify-send (libnotify), unless DEPLOYS_NOTIFY_CMD is set (that one runs anyway). The text is an argument.
desktop_notify() {
  if command -v osascript >/dev/null 2>&1; then
    local t="${1//\"/}"; t="${t//\\/}"   # no quote or backslash can end the AppleScript string
    osascript -e "display notification \"$t\" with title \"Deploy Center\"" >/dev/null 2>&1 || true
  elif [ -z "${DEPLOYS_NOTIFY_CMD:-}" ] && command -v notify-send >/dev/null 2>&1 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    with_timeout 10 notify-send -a "Deploy Center" "Deploy Center" "$1" >/dev/null 2>&1 || true
  fi
}

# af_rule: AUTOFIX_FAILED also takes every other host whose provider can show a build log (caps.logs), when its
# phase is "failed". Once per run (each _meta is a call), before the first use.
AF_RULE_DONE=""
af_rule() {
  [ -z "$AF_RULE_DONE" ] || return 0
  local p l=""
  for p in "${PROVIDERS[@]}"; do
    case "$p" in vercel|render) continue ;; esac
    meta_flag "$p" logs && l="$l,\"$p\""
  done
  [ -z "$l" ] || AUTOFIX_FAILED="($AUTOFIX_FAILED or ((.platform | IN(${l#,})) and .phase == \"failed\"))"
  AF_RULE_DONE=1
}
# Platforms autofix --only takes: Vercel, Render and every host with build logs.
af_platform_ok() { case "$1" in vercel|render) return 0 ;; esac; is_provider "$1" && meta_flag "$1" logs; }

# af_notify <text>: an autofix or guard message on stdout, as a notification, and to DEPLOYS_NOTIFY_CMD.
af_notify() {
  echo "$1"
  [ "${DEPLOYS_NOTIFY:-1}" != 1 ] || desktop_notify "$1"
  # A command of your own (ntfy, a webhook through curl): the message is on its stdin and in $DEPLOYS_MESSAGE.
  # The command is yours (an environment variable of the person running this), never read from a file.
  if [ -n "${DEPLOYS_NOTIFY_CMD:-}" ]; then
    printf '%s\n' "$1" | DEPLOYS_MESSAGE="$1" with_timeout 20 bash -c "$DEPLOYS_NOTIFY_CMD" >/dev/null 2>&1 || true
  fi
}

# run_notify <started> <failed>: the end of a deploy-changed that started something, as a notification, when nobody
# watches the terminal (the scheduled job, a pipe): what the job did should not wait in a log file.
run_notify() {
  [ $(( $1 + $2 )) -gt 0 ] || return 0
  [ ! -t 1 ] || return 0
  local m="deploy-changed: $1 started"; [ "$2" = 0 ] || m="$m, $2 failed to start"
  [ "${DEPLOYS_NOTIFY:-1}" != 1 ] || desktop_notify "$m"
  if [ -n "${DEPLOYS_NOTIFY_CMD:-}" ]; then
    printf '%s\n' "$m" | DEPLOYS_MESSAGE="$m" with_timeout 20 bash -c "$DEPLOYS_NOTIFY_CMD" >/dev/null 2>&1 || true
  fi
}

# where_json: `deploys where --json`, the same facts as the text for a script: version, paths, providers, logins.
where_json() {
  local ghu glu r
  ghu="$(gh api user --jq .login 2>/dev/null || true)"
  glu="$(gitlab_user 2>/dev/null || true)"
  r="$(af_routine 2>/dev/null || true)"
  # The tools and their versions (as `deploys support` shows them): the app and the MCP server read this, not the text.
  local tv=""; if declare -F support_version >/dev/null; then tv="bash=${BASH_VERSION%%(*} jq=$(support_version jq --version) git=$(support_version git --version) gh=$(support_version gh --version) curl=$(support_version curl --version) perl=$(support_version perl -e 'print $]')"; fi
  jq -nc --arg v "$(deploys_version)" --arg s "$SELF" --arg c "$CONFIG_DIR" --arg p "$(enabled_providers | tr '\n' ' ')" --arg tv "$tv" \
    --arg gh "$ghu" --arg gl "$glu" --arg r "$r" --argjson tok "$([ -n "$(af_token 2>/dev/null)" ] && echo true || echo false)" \
    '{version:$v, script:$s, config:$c, tools:($tv | split(" ") | map(select(length > 0) | split("=") | {key:.[0], value:(.[1:] | join("="))}) | from_entries), providers:($p | split(" ") | map(select(length > 0))),
      githubUser:(if $gh == "" then null else $gh end), gitlabUser:(if $gl == "" then null else $gl end),
      autofix:{routine:(if $r == "" then null else $r end), token:$tok}}'
}
