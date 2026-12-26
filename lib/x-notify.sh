# shellcheck shell=bash
# lib/x-notify.sh — `deploys notify`: a notice on this Mac and, if you set one up, on your phone. Notices only.
#
#   deploys notify "<text>" [--dry-run]       one notice: macOS notification (osascript), DEPLOYS_NOTIFY_CMD, the webhook
#   deploys notify check [--hours N] [--dry-run] [--json]   look for a red build, a signed-out Claude account and a session
#                                             that waits for you, and tell about each once
#   deploys notify status [--json]            which channels are set up (never prints the webhook)
#
# Channels: the desktop notification (not with DEPLOYS_NOTIFY=0), your own command (DEPLOYS_NOTIFY_CMD, the text on
# its stdin) and a push webhook. The webhook URL comes from the environment (DEPLOYS_NOTIFY_URL, as for
# integrations/notify) or from the first line of ~/.config/deploys/notify-webhook (keep it chmod 600; an optional second
# line `plain` posts the bare text, as ntfy wants it). Otherwise the format follows the host (DEPLOYS_NOTIFY_FORMAT, or
# guessed: Slack, Discord, ntfy, Teams, Telegram ...) and the post goes through webhook_format, webhook_body and
# webhook_send of integrations/lib/post.sh: a text is cut to the service's limit and escaped (no @everyone or <!channel>
# ping). The URL is handed to curl on its stdin (`-K -`), so it is on no command line, and it is never
# printed, logged or put in the journal; a failure says only the HTTP code or the curl exit code.
# `check` reads what is already there and starts nothing: the journal (a project whose newest build is red within
# --hours, 6 by default), `deploys prs claude accounts` (a named account that is signed out; only when the claude
# program is found), the Claude desktop sessions (state waiting) and the Claude Code sessions that wait for your approval
# or answer for 2 min or more (`deploys approvals`, lib/x-approvals.sh). What was told is kept in notify-state.json, so
# the next run is quiet until something new happens, and a recovered thing may be told again later.
# Tests: DEPLOYS_NOTIFY_FIXTURE = a folder with accounts.json and waiting.json (instead of the real sources).
# Sourced by deploys; uses desktop_notify, notify_text, webhook_* (integrations/lib/post.sh), journal_file, with_timeout, die and die_usage.
# x-command: notify | a notice on this Mac and a push webhook; check tells about a red build, a signed-out Claude account and a waiting session once | deploys notify "<text>" | check [--hours N] [--dry-run] [--json] | status [--json]

notify_state() { echo "$CONFIG_DIR/notify-state.json"; }
notify_hook_file() { echo "$CONFIG_DIR/notify-webhook"; }

# The webhook, on stdout: "<url>\n<format>". Nothing when none is set (or it is not https).
# The format is `plain` (the bare text, as ntfy wants it) only when the file's second line says so; otherwise `auto`:
# DEPLOYS_NOTIFY_FORMAT, or guessed from the host (webhook_format in integrations/lib/post.sh).
notify_hook() {
  local u="${DEPLOYS_NOTIFY_URL:-}" f fmt=auto
  f="$(notify_hook_file)"
  if [ -z "$u" ] && [ -f "$f" ]; then
    u="$(sed -n '1p' "$f" 2>/dev/null | tr -d '\r')"
    fmt="$(sed -n '2p' "$f" 2>/dev/null | tr -d '\r[:space:]')"
  fi
  case "$u" in https://*) ;; *) return 1 ;; esac
  case "$fmt" in plain) ;; *) fmt=auto ;; esac
  printf '%s\n%s\n' "$u" "$fmt"
}

# The shared webhook code (format by host, a text cut to the limit, escaping, the curl call): next to deploys.
notify_post_lib() {
  declare -F webhook_send >/dev/null && return 0
  local f
  for f in "${DEPLOYS_DIR:-}/integrations/lib/post.sh" "${SELF_DIR:-}/integrations/lib/post.sh"; do
    # shellcheck source=/dev/null
    [ -f "$f" ] && { . "$f"; return 0; }
  done
  return 1
}

# notify_post <text>: to the webhook. Returns 0 sent, 1 failed (said on stderr, without the URL), 3 no webhook.
# NOTIFY_POST_RESULT says how it went, without the URL: "ok", "HTTP <code>" or "curl exit <n>".
notify_post() {
  local h u fmt err rc=0 code
  NOTIFY_POST_RESULT=""
  h="$(notify_hook)" || return 3
  u="$(printf '%s\n' "$h" | sed -n 1p)"; fmt="$(printf '%s\n' "$h" | sed -n 2p)"
  command -v curl >/dev/null 2>&1 || { NOTIFY_POST_RESULT="curl is missing"; echo "notify: curl is missing; the webhook was not called." >&2; return 1; }
  notify_post_lib || { NOTIFY_POST_RESULT="post.sh is missing"; echo "notify: integrations/lib/post.sh is missing next to deploys; the webhook was not called." >&2; return 1; }
  # The format is the host's (Slack, Discord, ntfy, Teams ...), the text is cut to its limit and escaped by the shared code
  # (no @everyone or <!channel> ping). `plain` in the file keeps the bare text.
  export WEBHOOK_CUT_HINT="the full text is on this Mac"
  if [ "$fmt" = plain ]; then webhook_body ntfy "$1"; fmt=plain
  else fmt="$(webhook_format "$u")"; webhook_body "$fmt" "$1"; fi
  # What webhook_send says goes through a filter: the URL is never shown (curl may name it); the HTTP code and a short answer are.
  err="$(webhook_send "$u" "$fmt" 2>&1 >/dev/null)" || rc=$?
  if [ "$rc" = 0 ]; then NOTIFY_POST_RESULT=ok; return 0; fi
  code="$(printf '%s\n' "$err" | sed -n 's/.*returned error: \([0-9][0-9][0-9]\).*/\1/p' | head -n 1)"
  if [ -n "$code" ]; then NOTIFY_POST_RESULT="HTTP $code"; echo "notify: the webhook answered HTTP $code." >&2
  else NOTIFY_POST_RESULT="curl exit $rc"; echo "notify: the webhook did not answer ($NOTIFY_POST_RESULT)." >&2; fi
  : "$NOTIFY_POST_RESULT" "${WEBHOOK_CUT_HINT:-}"   # read by lib/x-notify-test.sh and integrations/lib/post.sh
  printf '%s\n' "$err" | grep -vF -e "$u" | grep -E '^(response:|DEPLOYS_[A-Z_]+ |Signal |PagerDuty )' | head -n 3 >&2 || true
  return 1
}

# notify_send <text>: every channel that is set up. The text is masked first. Prints nothing.
notify_send() {
  # DEPLOYS_NOTIFY_LOCAL_DONE=1: the desktop message and the own command said it already (a retry after a failed webhook); only the webhook is tried.
  local m rc=0; notify_text m "$1"
  if [ "${DEPLOYS_NOTIFY:-1}" = 1 ] && [ "${DEPLOYS_NOTIFY_LOCAL_DONE:-0}" != 1 ]; then desktop_notify "$m"; fi
  if [ -n "${DEPLOYS_NOTIFY_CMD:-}" ] && [ "${DEPLOYS_NOTIFY_LOCAL_DONE:-0}" != 1 ]; then printf '%s\n' "$m" | DEPLOYS_MESSAGE="$m" with_timeout 20 bash -c "$DEPLOYS_NOTIFY_CMD" >/dev/null 2>&1 || true; fi
  notify_post "$m" || rc=$?
  [ "$rc" = 3 ] && rc=0
  return "$rc"
}

# The things to tell: JSON array of {key, kind, text}.
notify_findings() {  # notify_findings <hours>
  local j f accounts waiting red login wait now
  now="$(date +%s)"
  # a red build: the newest build entry of a project is a failed one, within the window
  j="$(journal_all_file)"; red='[]'
  if [ -f "$j" ]; then
    red="$(tail -n 3000 "$j" 2>/dev/null | jq -Rsc --argjson h "$1" --argjson now "$now" "$ZONE_JQ"'
      [split("\n")[] | select(. != "") | (try fromjson catch empty) | select(type == "object" and (.result == "live" or .result == "failed"))]
      | group_by([.platform, .name]) | map(last) | map(select(.result == "failed" and ((.at | fromdateiso8601? // 0) >= $now - $h * 3600)))
      | map({key: "red:\(.platform)/\(.name)@\(.at)", kind: "red-build", text: "Build of \(.name) (\(.platform)) failed at \(.at | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | "\(strflocaltime("%Y-%m-%d %H:%M")) \(zone)"). Look: deploys explain \(.name)"})' 2>/dev/null)" || red='[]'
    [ -n "$red" ] || red='[]'
    # A project with "none" (`deploys notify-rule`) sends nothing; "failures" lets a red build through.
    if [ "$red" != '[]' ] && [ -s "$CONFIG_DIR/notify-rules.json" ] && declare -F nrule_load >/dev/null; then
      red="$(jq -c --argjson r "$(nrule_load)" --arg t "$(nrule_today)" "$NRULE_JQ"'map(select((.key | sub("^red:[^/]*/"; "") | sub("@[^@]*$"; "")) | nrule($r; $t) != "none"))' <<<"$red")"
    fi
  fi
  # a named Claude account that is signed out
  if [ -n "${DEPLOYS_NOTIFY_FIXTURE:-}" ]; then accounts="$(cat "$DEPLOYS_NOTIFY_FIXTURE/accounts.json" 2>/dev/null || echo '[]')"
  elif declare -F cp_list_json >/dev/null && declare -F sc_claude_bin >/dev/null && [ -n "$(sc_claude_bin 2>/dev/null)" ]; then accounts="$(cp_list_json 2>/dev/null || echo '[]')"
  else accounts='[]'; fi
  login="$(jq -c 'if type == "array" then map(select(.name != "default" and .loggedIn == false) | {key: "login:\(.name)", kind: "signed-out", text: "Claude account \(.name) is signed out. Sign in again: deploys prs claude login \(.name)"}) else [] end' <<<"$accounts" 2>/dev/null)" || login='[]'
  # a session that waits for you
  if [ -n "${DEPLOYS_NOTIFY_FIXTURE:-}" ]; then waiting="$(cat "$DEPLOYS_NOTIFY_FIXTURE/waiting.json" 2>/dev/null || echo '{}')"
  elif declare -F desktopsessions_main >/dev/null; then waiting="$( ( json=1; desktopsessions_main --json ) 2>/dev/null || true)"
  else waiting='{}'; fi
  wait="$(jq -c '[(.accounts // [])[]? | .sessions[]? | select(.state == "waiting") | {key: "wait:\(.id)", kind: "waiting-session", text: "A Claude session waits for you: \(.title // .folder // "untitled")"}]' <<<"${waiting:-null}" 2>/dev/null)" || wait='[]'
  # a Claude Code session on this Mac that waits for your approval or answer for 2 min or more (`deploys approvals`)
  local appr='[]'
  if [ -n "${DEPLOYS_NOTIFY_FIXTURE:-}" ]; then appr='[]'
  elif declare -F approvals_from >/dev/null; then
    appr="$(approvals_from "$( { declare -F control_rows >/dev/null && control_rows 2>/dev/null; } || echo '[]')" "$(approvals_marks)" "$now" 2 2>/dev/null \
      | jq -c '[.waiting[] | select(.due) | {key: "approve:\(.session):\(.since)", kind: "waiting-approval",
          text: ("Claude Code waits for your " + (if .kind == "permission" then "approval" else "answer" end) + (if .folder != "" then " in \(.folder)" else "" end) + ". deploys approvals")}]' 2>/dev/null)" || appr='[]'
  fi
  jq -nc --argjson a "${red:-[]}" --argjson b "${login:-[]}" --argjson c "${wait:-[]}" --argjson d "${appr:-[]}" '$a + $b + $c + $d'
}

x_notify_main() {
  local sub="${1:-}" dry=0 hours=6 text="" st f new all out n=0 fails=0
  case "$sub" in
    check|status) shift ;;
    ''|-h|--help) echo 'Usage: deploys notify "<text>" [--dry-run] | check [--hours N] [--dry-run] [--json] | status [--json]'; [ -n "$sub" ] || return 2; return 0 ;;
    *) sub=send ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --dry-run) dry=1 ;;
      --hours) hours="${2:-}"; shift; case "$hours" in ''|*[!0-9]*|0) die_usage "deploys notify check --hours takes a number of hours (1 or more)" ;; esac ;;
      -*) die_usage 'Usage: deploys notify "<text>" [--dry-run] | check [--hours N] [--dry-run] [--json] | status [--json]' ;;
      *) [ "$sub" = send ] && [ -z "$text" ] || die_usage 'Usage: deploys notify "<text>" [--dry-run] | check [--hours N] [--dry-run] [--json] | status [--json]'; text="$1" ;;
    esac
    shift
  done
  command -v jq >/dev/null 2>&1 || die "notify needs jq."
  case "$sub" in
    send)
      [ -n "$text" ] || die_usage 'Usage: deploys notify "<text>"'
      if [ "$dry" = 1 ]; then notify_text text "$text"; echo "(dry run) $text"; return 0; fi
      notify_send "$text" || return 1 ;;
    status)
      local hook=false hf="" perm=""
      notify_hook >/dev/null && hook=true
      f="$(notify_hook_file)"; [ -f "$f" ] && hf=true
      [ "$hf" = true ] && perm="$(ls -l "$f" 2>/dev/null | cut -c5-10)"
      if [ "${json:-0}" = 1 ]; then
        jq -nc --argjson hook "$hook" --arg src "$([ -n "${DEPLOYS_NOTIFY_URL:-}" ] && echo environment || { [ "$hf" = true ] && echo file || echo none; })" --argjson cmd "$([ -n "${DEPLOYS_NOTIFY_CMD:-}" ] && echo true || echo false)" --argjson desk "$([ "${DEPLOYS_NOTIFY:-1}" = 1 ] && echo true || echo false)" --arg perm "$perm" \
          '{desktop:$desk, command:$cmd, webhook:{set:$hook, source:$src, groupOrOtherCanRead:($perm != "" and $perm != "------")}}'
      else
        echo "Desktop notification: $([ "${DEPLOYS_NOTIFY:-1}" = 1 ] && echo on || echo "off (DEPLOYS_NOTIFY=0)")"
        echo "DEPLOYS_NOTIFY_CMD: $([ -n "${DEPLOYS_NOTIFY_CMD:-}" ] && echo set || echo "not set")"
        if [ "$hook" = true ]; then echo "Webhook: set ($([ -n "${DEPLOYS_NOTIFY_URL:-}" ] && echo "DEPLOYS_NOTIFY_URL" || echo "$f")); the URL is never shown."
        else echo "Webhook: not set. Put the https URL on the first line of $f (chmod 600), or set DEPLOYS_NOTIFY_URL."; fi
        [ -z "$perm" ] || [ "$perm" = "------" ] || echo "Warning: $f can be read by others; chmod 600 \"$f\"."
      fi ;;
    check)
      all="$(notify_findings "$hours")"
      st="$(jq -c 'if type == "object" then . else {} end' "$(notify_state)" 2>/dev/null || echo '{}')"
      # New: not told yet. The state keeps what is still true now (so a recovered thing may be told again) and what was told.
      new="$(jq -nc --argjson a "$all" --argjson s "$st" '$a | map(select(.key as $k | ($s.told // []) | index($k) | not))')"
      n="$(jq 'length' <<<"$new")"
      if [ "$dry" != 1 ] && declare -F vacation_now >/dev/null && vacation_now; then
        # Away (`deploys vacation`): as in quiet hours, nothing is sent and nothing is remembered as told.
        [ "${json:-0}" = 1 ] || echo "Away until $(jq -r .until "$(vacation_file)") (deploys vacation): nothing sent now."
      elif [ "$dry" != 1 ] && declare -F control_quiet >/dev/null && control_quiet; then
        # Quiet hours: send nothing and remember nothing as told, so it is told after them.
        [ "${json:-0}" = 1 ] || echo "Quiet hours ($DEPLOYS_CONTROL_QUIET): nothing sent now."
      elif [ "$dry" != 1 ]; then
        out="$(jq -nc --argjson a "$all" --argjson s "$st" '$a | map(.key)')"
        mkdir -p "$CONFIG_DIR" 2>/dev/null || true
        # What is no longer true drops out of the state (the next time it happens it is told again); what is told stays until then.
        # Per channel: desktop and own command count as said after one try; a failed webhook is the only thing tried again.
        local sent="[]" loc="[]" t k done_local
        while IFS= read -r t; do
          [ -n "$t" ] || continue
          k="$(jq -r .key <<<"$t")"
          done_local=0; jq -e --arg k "$k" '(.local // []) | index($k) != null' <<<"$st" >/dev/null 2>&1 && done_local=1
          if DEPLOYS_NOTIFY_LOCAL_DONE="$done_local" notify_send "$(jq -r .text <<<"$t")"; then sent="$(jq -c --arg k "$k" '. + [$k]' <<<"$sent")"
          else fails=$((fails + 1)); loc="$(jq -c --arg k "$k" '. + [$k]' <<<"$loc")"; fi
        done < <(jq -c '.[]' <<<"$new")
        jq -nc --argjson now "$out" --argjson s "$st" --argjson sent "$sent" --argjson loc "$loc" '{told: ((($s.told // []) + $sent) | map(select(. as $k | $now | index($k)))), local: ((($s.local // []) + $loc) | unique | map(select(. as $k | ($now | index($k)) and (($sent | index($k)) | not)))), checkedAt: (now | floor | todate)}' > "$(notify_state).new" \
          && mv -f "$(notify_state).new" "$(notify_state)"
      fi
      if [ "${json:-0}" = 1 ]; then jq -nc --argjson all "$all" --argjson new "$new" --argjson dry "$dry" '{found: ($all | length), toTell: $new, dryRun: ($dry == 1)}'
      elif [ "$n" = 0 ]; then echo "Nothing new to tell ($(jq 'length' <<<"$all") known)."
      else jq -r --argjson dry "$dry" '.[] | (if $dry == 1 then "(dry run) " else "" end) + .text' <<<"$new"; fi
      [ "$fails" = 0 ] || return 1 ;;
  esac
}
