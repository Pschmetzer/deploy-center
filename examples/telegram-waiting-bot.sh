#!/bin/bash
# telegram-waiting-bot.sh — a read-only Telegram bot: ask "/waiting" in a chat, get what is
# waiting to go live (deploys changed --json). It never deploys and has no command that could.
#
#   TELEGRAM_BOT_TOKEN=… DEPLOYS_BOT_CHATS=12345,-100678 examples/telegram-waiting-bot.sh
#   examples/telegram-waiting-bot.sh --reply '<update JSON>'   the answer to one update (for tests)
#
# Only chats in DEPLOYS_BOT_CHATS get an answer; every other message is ignored. In a group,
# every member of the chat could ask: DEPLOYS_BOT_USERS=111,222 (Telegram user ids) narrows it to
# those people. Commands:
# /waiting (what has commits that are not live), /failed (newest build failed), /help.
# Each allowed chat may ask DEPLOYS_BOT_RATE commands a minute (default 10); the first one over gets one "slow down",
# the rest nothing. Every command from an allowed chat is noted in <DEPLOYS_BOT_DIR>/audit.log (time, chat, user id,
# the command word; never the text after it), default ~/.local/state/deploys-telegram-bot/.
# Runs where `deploys` and its logins are (your Mac, a small server). Long polling: no webhook,
# no open port. The token goes to curl on stdin, never on the command line.
set +x   # also under `bash -x`: a trace would print the token
set -euo pipefail
umask 077   # the state file and its folder are the owner's only
DEPLOYS="${DEPLOYS:-deploys}"

botdir="${DEPLOYS_BOT_DIR:-$HOME/.local/state/deploys-telegram-bot}"
# rate_ok <chat>: 0 while the chat is under its limit, 1 once over, 2 for the one message that says so.
rate_ok() {
  local chat="$1" limit="${DEPLOYS_BOT_RATE:-10}" now f n
  case "$chat" in -[0-9]*|[0-9]*) ;; *) return 1 ;; esac
  case "$chat" in *[!0-9-]*) return 1 ;; esac
  case "$limit" in ''|*[!0-9]*) limit=10 ;; esac
  [ "$limit" -gt 0 ] || return 0
  mkdir -p "$botdir"; now="$(date +%s)"; f="$botdir/rate$chat"
  # The times of the last minute, then this one.
  { awk -v n="$now" '$1 > n - 60' "$f" 2>/dev/null || true; echo "$now"; } > "$f.new" && mv "$f.new" "$f"
  n="$(wc -l < "$f" | tr -d ' ')"
  [ "$n" -le "$limit" ] && return 0
  [ "$n" -eq $((limit + 1)) ] && return 2
  return 1
}
# The reply to one Telegram update, or nothing. Pure apart from the deploys call.
reply_to() {
  local u="$1" chat text allowed
  chat="$(jq -r '.message.chat.id // empty' <<<"$u")"; text="$(jq -r '.message.text // empty' <<<"$u")"
  [ -n "$chat" ] && [ -n "$text" ] || return 0
  allowed="$(printf '%s' "${DEPLOYS_BOT_CHATS:-}" | tr ',' ' ' | tr -s ' ' '\n' | grep -cxF -- "$chat" || true)"
  [ "$allowed" -gt 0 ] || return 0
  if [ -n "${DEPLOYS_BOT_USERS:-}" ]; then
    local from
    from="$(jq -r '.message.from.id // empty' <<<"$u")"
    [ -n "$from" ] && [ "$(printf '%s' "$DEPLOYS_BOT_USERS" | tr ',' ' ' | tr -s ' ' '\n' | grep -cxF -- "$from" || true)" -gt 0 ] || return 0
  fi
  case "${text%%[ @]*}" in /waiting|/failed|/help|/start) ;; *) return 0 ;; esac
  # Noted for the owner, before the answer: who asked what (the command word only).
  mkdir -p "$botdir"
  printf '%s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$chat" "$(jq -r '.message.from.id // "-"' <<<"$u" | tr -cd '0-9-')" "${text%%[ @]*}" >> "$botdir/audit.log"
  local rc=0; rate_ok "$chat" || rc=$?
  [ "$rc" != 2 ] || { echo "Too many requests from this chat. Try again in a minute."; return 0; }
  [ "$rc" = 0 ] || return 0
  case "${text%%[ @]*}" in
    /waiting)
      "$DEPLOYS" changed --json </dev/null 2>/dev/null | jq -r 'if type != "array" then "Could not read the projects."
        elif length == 0 then "Nothing is waiting: every project is live."
        else "Waiting to go live (\(length)):\n" + (map("• \(.name) (\(.platform // "?")): \(if (.pendingCommits | type) == "number" then "\(.pendingCommits) commit(s)" else "changes" end)") | join("\n")) end' \
        || echo "Could not read the projects." ;;
    /failed)
      "$DEPLOYS" status --json --no-github </dev/null 2>/dev/null | jq -r 'if type != "array" then "Could not read the projects."
        else map(select(.phase == "failed")) | if length == 0 then "No newest build failed."
        else "Newest build failed (\(length)):\n" + (map("• \(.name) (\(.platform // "?")): \(.state)") | join("\n")) end end' \
        || echo "Could not read the projects." ;;
    /help|/start) echo "Read-only Deploy Center bot. /waiting: what is not live yet. /failed: failed builds. It never deploys." ;;
    *) return 0 ;;
  esac
}

if [ "${1:-}" = --reply ]; then reply_to "${2:?--reply needs an update}"; exit 0; fi

: "${TELEGRAM_BOT_TOKEN:?set TELEGRAM_BOT_TOKEN}"; : "${DEPLOYS_BOT_CHATS:?set DEPLOYS_BOT_CHATS (the chat ids that may ask)}"
case "$TELEGRAM_BOT_TOKEN" in *[!A-Za-z0-9:_-]*) echo "TELEGRAM_BOT_TOKEN has characters a token cannot have" >&2; exit 1 ;; esac
api() {  # api <method> [JSON body]: the URL (with the token) on curl's stdin
  # The empty body on a line of its own: `${2:-{\}}` keeps its backslash under bash 3.2 (macOS).
  local body="${2:-}" out code wait
  [ -n "$body" ] || body='{}'
  # No -f: on an error Telegram's answer says why (and, for a 429, how long to wait); the code is read here.
  out="$(printf 'url = "https://api.telegram.org/bot%s/%s"\n' "$TELEGRAM_BOT_TOKEN" "$1" \
    | curl -sS --proto =https --proto-redir =https -K - --max-time 70 -H 'Content-Type: application/json' --data-binary "$body" -w '\n%{http_code}')" || return 1
  code="${out##*$'\n'}"; out="${out%$'\n'*}"
  case "$code" in
    2*) printf '%s\n' "$out" ;;
    # Too many requests: the seconds Telegram asks for go to stdout, status 2.
    429) wait="$(jq -r '.parameters.retry_after // empty' <<<"$out" 2>/dev/null)"
         case "$wait" in ''|*[!0-9]*) wait=10 ;; esac
         printf '%s' "$wait"; return 2 ;;
    *) echo "Telegram answered HTTP $code: $(jq -r '.description // empty' <<<"$out" 2>/dev/null | cut -c1-200)" >&2; return 1 ;;
  esac
}
# The next update id is kept in a file: after a restart Telegram would otherwise send the
# unconfirmed updates of the last 24 hours again, and every one would be answered twice.
state="${DEPLOYS_BOT_STATE:-$HOME/.local/state/deploys-telegram-bot.offset}"
mkdir -p "$(dirname "$state")"
offset="$(cat "$state" 2>/dev/null || echo 0)"; case "$offset" in ''|*[!0-9]*) offset=0 ;; esac
# Ctrl-C or a service stop ends the bot; the offset on disk keeps what was answered.
trap 'exit 130' INT
trap 'exit 143' TERM
while :; do
  updates="$(api getUpdates "$(jq -nc --argjson o "$offset" '{offset:$o, timeout:50, allowed_updates:["message"]}')")" || { case "$updates" in ''|*[!0-9]*) updates=10 ;; esac; [ "$updates" -le 120 ] || updates=120; sleep "$updates"; continue; }
  while IFS= read -r u; do
    offset="$(( $(jq -r '.update_id' <<<"$u") + 1 ))"
    r="$(reply_to "$u")"
    # Telegram refuses more than 4096 characters (HTTP 400): a longer answer is cut, with a note.
    r="$(jq -rn --arg t "$r" '$t | if length > 3900 then .[0:3900] + "\n… (cut, ask deploys changed for the rest)" else . end')"
    [ -n "$r" ] || { printf '%s' "$offset" > "$state"; continue; }
    api sendMessage "$(jq -nc --argjson c "$(jq '.message.chat.id' <<<"$u")" --arg t "$r" '{chat_id:$c, text:$t, disable_web_page_preview:true}')" >/dev/null || true
    # Only now: a crash before the answer was sent gets the command again after the restart.
    printf '%s' "$offset" > "$state"
    sleep 1   # Telegram allows about one message a second per chat
  done < <(jq -c '.result[]?' <<<"$updates")
done
