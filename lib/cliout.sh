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
  # The code: DIE_CODE when the caller said it (die_auth, die_conflict ...), else a guess from the text. "token usage over
  # budget" is no auth error: the guess looks for what http_call and the login checks say (HTTP 401, HTTP 403, not logged in).
  local code="${DIE_CODE:-error}"
  if [ "$code" = error ]; then
    case "$1" in Usage:*|Unknown\ option*|Unknown\ command*) code=usage ;; *[Nn]ot\ logged\ in*|*HTTP\ 401*|*HTTP\ 403*|*is\ wrong\ or\ expired*) code=auth ;;
      # What http_call says for a rate limit and for no answer at all (DNS, refused, timeout, TLS): scripts can wait or retry on these.
      *HTTP\ 429*|*rate\ limit*) code=limit ;; *"HTTP 000"*|*"no answer"*) code=network ;; esac
  fi
  jq -cn --arg c "$code" --arg m "$1" '{error:{code:$c, message:$m}}' 2>/dev/null || true
}

# err_mask <text>: the text with keys and tokens masked (af_mask), for what goes to stderr or a notification. Cut at
# 2000 characters first (a message is short; a long one is a dump). Email addresses stay (an error names them on purpose).
# When it cannot be masked (no perl), a fixed text goes out instead of the message.
err_mask() {
  declare -F af_mask >/dev/null || { printf '%s' "$1"; return 0; }
  local m="$1"; [ "${#m}" -le 2000 ] || m="${m:0:2000}[cut]"
  AF_MASK_SCAN=1 af_mask 2>/dev/null <<<"$m"
}
err_text() {  # err_text <var> <text>: sets <var>; a text that could not be masked is withheld
  local _m
  if declare -F af_mask >/dev/null && command -v perl >/dev/null 2>&1; then
    _m="$(err_mask "$2")" || _m="(message withheld: it could not be masked)"
  else _m="$2"; fi
  printf -v "$1" '%s' "$_m"
}

# key_shape_ok <key>: a key or token as it is typed into `set-key`: no space (but the one in "FlyV1 <token>"), quote,
# backslash, control character, ";" or "#" (the keychain command line would cut or split it). One rule for every host.
key_shape_ok() {
  local k="$1"; case "$k" in "FlyV1 "*) k="${k#FlyV1 }" ;; esac
  case "$k" in ''|*[[:space:]]*|*\'*|*\"*|*\\*|*[[:cntrl:]]*|*\;*|*\#*) return 1 ;; esac
  return 0
}

# token_chars_ok <token>: the characters an Anthropic key or routine token has (letters, digits, dot, underscore, dash).
token_chars_ok() { case "$1" in *[!A-Za-z0-9._-]*) return 1 ;; esac; return 0; }

# die with a code of its own for --json (exit 1; die_usage is exit 2): die_auth, die_conflict, die_notfound.
die_auth() { DIE_CODE=auth die "$@"; }
die_conflict() { DIE_CODE=conflict die "$@"; }
die_notfound() { DIE_CODE=not_found die "$@"; }

# config_lock <file> [stale seconds]: the lock of a file a command of yours edits (snooze, ignore, star, pin, claim ...).
# When another run holds it for five seconds, it says so and stops with exit 1: the old way wrote anyway, and one of the
# two updates was lost without a word. (The journal and caches still write on: a line must not get lost.)
config_lock() {
  file_lock "$@" || die "${1##*/} is busy: another run is writing it. Try again in a moment; nothing was changed."
}

# on_json <command...>: with --json, whether a switch is on, as {"on":true|false} from the exit code of <command>; 1 (and
# nothing printed) without --json. `on_json x_on || if x_on; then echo on; else echo off; fi`
on_json() {
  [ "${json:-0}" = 1 ] || return 1
  if "$@"; then echo '{"on":true}'; else echo '{"on":false}'; fi
}

# for_people <jq program>: JSON on stdin. A terminal without --json gets the program's text; a pipe, a file
# or --json the JSON as it is (the app and scripts read that).
for_people() {
  if [ "${json:-0}" = 0 ] && { [ -t 1 ] || [ -n "$PAGED" ]; }; then jq -r "$1"; else cat; fi
}

# Long output on a terminal goes through ${PAGER:-less -FRX} (-F: what fits on the screen stays on it). PAGER= or PAGER=cat
# turns it off. The command runs again with its output into the pager; PAGED tells that run it still writes for a person.
# It is taken out of the environment at once, so a deploys that run starts for itself keeps answering in JSON.
PAGED="${DEPLOYS_PAGED:-}"; unset DEPLOYS_PAGED
page_tty() { [ -t 1 ]; }
page_wanted() {  # page_wanted <command words...>: reads only, and only the ones with long answers
  [ -z "$PAGED" ] && [ "${json:-0}" = 0 ] && page_tty || return 1
  case "${1:-} ${2:-}" in "history "*|"timeline "*|"journal export"|"journal report"|"config "|"config --diff"|"config --refresh") ;; *) return 1 ;; esac
  local pg="${PAGER-less -FRX}"
  [ -n "$pg" ] && [ "$pg" != cat ] && command -v "${pg%% *}" >/dev/null 2>&1
}
page_run() {  # page_run <command words...>: the status of the command, not of the pager
  local color=() rc=0
  [ -z "${RED:-}" ] || color=(--color=always)
  DEPLOYS_PAGED=1 "$SELF" "$@" ${color[@]+"${color[@]}"} | LESS="${LESS-FRX}" sh -c "${PAGER-less -FRX}" && rc="${PIPESTATUS[0]}" || rc="${PIPESTATUS[0]}"
  [ "$rc" != 141 ] || rc=0   # the pager was left before the end
  return "$rc"
}
BUDGET_TEXT='if . == null then "GitHub: the rate limit could not be read (gh missing or not logged in?)"
  else "GitHub API: \(.remaining) of \(.limit) calls left this hour, full again at \(.reset | strflocaltime("%H:%M"))." end'
# costs_builds <from day> <until day, not included> (UTC): {complete, builds:[{n: project, d: day}]} of Vercel's
# deployments in those days. complete is false when a page could not be read or there are more than five.
costs_builds() {
  local since until page rows="" next="" complete=true
  since="$(jq -nr --arg d "$1" '"\($d)T00:00:00Z" | fromdateiso8601 * 1000')"
  until="$(jq -nr --arg d "$2" '"\($d)T00:00:00Z" | fromdateiso8601 * 1000 - 1')"
  for _ in 1 2 3 4 5; do   # five pages of 100 at most
    page="$(vercel_call "/v6/deployments?limit=100&since=$since&until=${next:-$until}")" || { complete=false; next=""; break; }
    rows="$rows$(echo "$page" | jq -c '.deployments[] | {n:.name, d:((.created // .createdAt // 0) / 1000 | floor | todate[0:10])}')"$'\n'
    next="$(echo "$page" | jq -r '.pagination.next // empty')"; [ -n "$next" ] || break
  done
  [ -z "$next" ] || complete=false
  printf '%s' "$rows" | jq -sc --argjson c "$complete" '{complete:$c, builds:.}'
}
# deploys costs: the days of cost_day, summed. $bc (costs_builds), $from, $off and $want come from the caller.
COSTS_JQ='sort_by(.day) | {currency:([.[].currency // empty] | unique | if length == 1 then .[0] else "USD" end), offDay:(if $off == "" then null else $off end), buildsComplete:$bc.complete,
  days:map({day, total, build}),
  # Days whose charges could not be read (left out of days and months, not counted as $0).
  missingDays:($want - length),
  # Per calendar month (UTC) of the days read: a month cut by the window is partial.
  months:(group_by(.day[0:7]) | map({month:.[0].day[0:7], total:(map(.total) | add), build:(map(.build) | add), days:length})),
  # Cost by kind of service. New: billed, but not once in the older half of the days read
  # (included usage is $0 and does not count).
  services:(map(.services[]?) | group_by(.name) | map({name:.[0].name, cost:(map(.cost) | add)}) | map(select(.cost > 0)) | sort_by(-.cost)),
  newServices:(. as $d | (length / 2 | floor) as $h | if $h == 0 then [] else
    ([$d[:$h][].services[]? | select(.cost > 0) | .name]) as $old
    | [$d[$h:][].services[]? | select(.cost > 0) | .name] | unique - $old end),
  projects:(map(select(.day >= $from)) | [.[].day] as $dd | map(.projects[]) | group_by(.name)
    | map(.[0].name as $n | {name:$n, build:(map(.build)|add), builds:([$bc.builds[] | select(.n == $n and (.d as $x | $dd | index($x)))] | length | if . == 0 then null else . end)}) | sort_by(-.build)),
  # One service of one project far above the median of the (up to 14) days read before it: 3 times that and $1 more.
  # Only a warning, and only with 7 days of history before the day.
  spikes:(. as $d | map(reduce (.items // [])[] as $x ({}; .[[$x.service, $x.project] | tojson] = $x.cost)) as $m
    | [range(7; $d | length) as $i | ($d[$i].items // [])[] as $x | ([$x.service, $x.project] | tojson) as $k
       | ([range([$i - 14, 0] | max; $i) as $j | $m[$j][$k] // 0] | sort) as $v
       | (($v[(($v | length) - 1) / 2 | floor] + $v[($v | length) / 2 | floor]) / 2) as $usual
       | select($x.cost >= 3 * $usual and $x.cost - $usual > 1)
       | {day:$d[$i].day, service:$x.service, project:$x.project, cost:$x.cost, usual:$usual}]
    | sort_by([.day, .cost]) | reverse)}'
COSTS_TEXT='def usd: . * 100 | round / 100 | tostring | "$" + .;
  "DAY         TOTAL     BUILD",
  (.days[] | "\(.day)  \(.total | usd | .[0:9] + (" " * (9 - (.[0:9] | length))))  \(.build | usd)"),
  "",
  (.months[] | "\(.month): \(.total | usd) in all, \(.build | usd) builds (\(.days) days read)"),
  (if (.currency // "USD") != "USD" then "The amounts are in \(.currency), as Vercel bills them; the $ stands for that." else empty end),
  (if .missingDays > 0 then "\(.missingDays) days could not be read and are left out." else empty end),
  (if (.services // [] | length) > 0 then "", "By kind of service:", (.services[] | "  \(.name): \(.cost | usd)") else empty end),
  (if (.newServices // [] | length) > 0 then "New in these days (not billed earlier): \(.newServices | join(", "))" else empty end),
  (if (.spikes // [] | length) > 0 then "", "Far above usual (3 times the median of the 14 days before):",
    (.spikes[] | "  \(.day)  \(.service)\(if .project then " (\(.project))" else "" end): \(.cost | usd), usually \(.usual | usd)") else empty end),
  "", "Builds, the last 7 complete days at most:",
  (.buildsComplete as $c | .projects[:10][] | "  \(.name): \(.build | usd)\(if .builds and $c then " in \(.builds) builds" else "" end)"),
  (if .buildsComplete == false then "The number of builds could not be read in full, so none is shown." else empty end),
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
  ! declare -F af_hang_rule >/dev/null || af_hang_rule
  [ -z "$l" ] || AUTOFIX_FAILED="($AUTOFIX_FAILED or ((.platform | IN(${l#,})) and .phase == \"failed\"))"
  AF_RULE_DONE=1
}
# Platforms autofix --only takes: Vercel, Render and every host with build logs.
af_platform_ok() { case "$1" in vercel|render) return 0 ;; esac; is_provider "$1" && meta_flag "$1" logs; }

# af_notify <text>: an autofix or guard message on stdout, as a notification, and to DEPLOYS_NOTIFY_CMD.
# The text is masked first (af_mask: a failed build's message can carry a token); one that cannot be masked is withheld.
notify_text() {  # notify_text <var> <text>
  if declare -F err_text >/dev/null; then err_text "$1" "$2"; else printf -v "$1" '%s' "$2"; fi
}
af_notify() {
  local m; notify_text m "$1"
  echo "$m"
  [ "${DEPLOYS_NOTIFY:-1}" != 1 ] || desktop_notify "$m"
  # A command of your own (ntfy, a webhook through curl): the message is on its stdin and in $DEPLOYS_MESSAGE.
  # The command is yours (an environment variable of the person running this), never read from a file.
  if [ -n "${DEPLOYS_NOTIFY_CMD:-}" ]; then
    printf '%s\n' "$m" | DEPLOYS_MESSAGE="$m" with_timeout 20 bash -c "$DEPLOYS_NOTIFY_CMD" >/dev/null 2>&1 || true
  fi
  notify_hook_post "$m"
}
# notify_hook_post <masked text>: to the push webhook when one is set up (lib/x-notify.sh); a failure is said on stderr, never fatal.
notify_hook_post() {
  declare -F notify_post >/dev/null || return 0
  notify_post "$1" >/dev/null || true
}

# run_notify <started> <failed>: the end of a deploy-changed that started something, as a notification, when nobody
# watches the terminal (the scheduled job, a pipe): what the job did should not wait in a log file.
run_notify() {
  [ $(( $1 + $2 )) -gt 0 ] || return 0
  [ ! -t 1 ] || return 0
  local m="deploy-changed: $1 started"; [ "$2" = 0 ] || m="$m, $2 failed to start"
  notify_text m "$m"
  [ "${DEPLOYS_NOTIFY:-1}" != 1 ] || desktop_notify "$m"
  if [ -n "${DEPLOYS_NOTIFY_CMD:-}" ]; then
    printf '%s\n' "$m" | DEPLOYS_MESSAGE="$m" with_timeout 20 bash -c "$DEPLOYS_NOTIFY_CMD" >/dev/null 2>&1 || true
  fi
  notify_hook_post "$m"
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

# The kept answers of cost_day ($CONFIG_DIR/cost-days/<team>-<day>.json, mode 600): used for a day, then read again, because
# a bill can still be corrected. Files older than 100 days go when a new one is written.
cost_day_kept() {  # cost_day_kept <file>: true when it can be used
  [ -s "$1" ] && [ $(( $(date +%s) - $(mtime "$1" 2>/dev/null || echo 0) )) -lt 86400 ] && jq -e '.total | numbers' "$1" >/dev/null 2>&1
}
cost_day_keep() {  # cost_day_keep <answer> <file>
  jq -e '.total | numbers' "$1" >/dev/null 2>&1 || return 0
  ( umask 077; mkdir -p "${2%/*}" && cp "$1" "$2.$$" && mv -f "$2.$$" "$2" && find "${2%/*}" -type f -mtime +100 -delete ) 2>/dev/null || true
}
