# shellcheck shell=bash
# lib/x-team-chat.sh — `deploys team-chat`: deploys that went live, failed or were rolled back, posted to Slack, Teams or
# Discord by a background job. The app's Settings > Team chat use it; off until turned on.
#
#   deploys team-chat [status] [--json]     on or off, whether an address is saved and its kind (never the address)
#   deploys team-chat url                   reads the webhook address from standard input into a file (chmod 600)
#   deploys team-chat url --clear           removes it and switches the job off
#   deploys team-chat test                  one test message to it
#   deploys team-chat on [--lang en|de] | off
#   deploys team-chat run [--lang en|de]    what the job runs: integrations/notify/watch.sh once
#
# The address is a secret: it comes from standard input, lies in one file and is never printed or put on a command line.
# Sourced by deploys; uses CONFIG_DIR, SELF_DIR, job_on, job_off, job_plist, require_write, die, die_usage and json.
# x-command: team-chat | deploys posted to Slack, Teams or Discord by a background job (off until turned on) | deploys team-chat [status|url|test|on|off]
TEAMCHAT_LABEL="app.deploycenter.teamchat"

teamchat_file() { echo "$CONFIG_DIR/team-chat-url"; }

teamchat_script() {  # teamchat_script <notify.sh|watch.sh>
  local f
  for f in "${DEPLOYS_DIR:-}/integrations/notify/$1" "${SELF_DIR:-}/integrations/notify/$1"; do
    [ -f "$f" ] && { echo "$f"; return 0; }
  done
  die "integrations/notify/$1 is not next to deploys."
}

teamchat_on() {
  [ -f "$(job_plist "$TEAMCHAT_LABEL")" ] || return 1
  ! command -v launchctl >/dev/null 2>&1 || launchctl print "gui/$(id -u)/$TEAMCHAT_LABEL" >/dev/null 2>&1
}

# The kind of the saved address by its host, for the status. Nothing of the address itself.
teamchat_kind() {
  case "$(head -n 1 "$(teamchat_file)" 2>/dev/null)" in
    https://hooks.slack.com/*) echo slack ;;
    https://discord.com/*|https://discordapp.com/*|https://*.discord.com/*) echo discord ;;
    https://*.webhook.office.com/*|https://*.logic.azure.com*|https://*.powerplatform.com*|https://*.powerautomate.com*) echo teams ;;
    *) echo other ;;
  esac
}

teamchat_need_url() { [ -s "$(teamchat_file)" ] || die "No webhook address is saved. Save one: deploys team-chat url (it reads standard input)."; }

# teamchat_env <command...>: with only this address, whatever else the environment names.
teamchat_env() {
  env -u DEPLOYS_NOTIFY_URL -u DEPLOYS_NOTIFY_URLS -u DEPLOYS_NOTIFY_FORMAT -u DEPLOYS_NOTIFY_ROUTES DEPLOYS_NOTIFY_URL_FILE="$(teamchat_file)" DEPLOYS_CONFIG="$CONFIG_DIR" "$@"
}

x_team_chat_main() {
  local cmd="status" lang="${DEPLOYS_LANG:-en}" clear=0 url="" extra="" f script
  local usage="Usage: deploys team-chat [status|url [--clear]|test|on|off|run] [--lang en|de] [--json]"
  case "${1:-}" in status|url|test|on|off|run) cmd="$1"; shift ;; esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --lang) lang="${2:-}"; shift ;;
      --clear) clear=1 ;;
      --json) json=1 ;;
      *) die_usage "$usage" ;;   # an address given as a word is refused, and not repeated
    esac
    shift
  done
  case "$lang" in en|de) ;; *) die_usage "--lang takes en or de. $usage" ;; esac
  f="$(teamchat_file)"
  case "$cmd" in
    status)
      local set=false on=false kind=null
      [ ! -s "$f" ] || { set=true; kind="\"$(teamchat_kind)\""; }
      ! teamchat_on || on=true
      if [ "${json:-0}" = 1 ]; then printf '{"set":%s,"kind":%s,"on":%s}\n' "$set" "$kind" "$on"; return 0; fi
      echo "Team chat: $([ "$on" = true ] && echo on || echo off); $([ "$set" = true ] && echo "address saved ($(teamchat_kind))" || echo "no address saved")" ;;
    url)
      require_write "team-chat url"
      if [ "$clear" = 1 ]; then
        ! teamchat_on || job_off "$TEAMCHAT_LABEL" || return 1
        rm -f "$f"; echo "The address is removed and nothing is posted."; return 0
      fi
      IFS= read -r url || true
      IFS= read -r extra || true
      url="${url%$'\r'}"
      # (A regex repeat stops at 255 here, so the length is checked by itself.)
      [[ "$url" =~ ^https://[^[:space:][:cntrl:]\",\\]+$ ]] && [ "${#url}" -le 2000 ] && [ -z "$extra" ] || die "That is not a webhook address: one line, starting with https://, without spaces."
      mkdir -p "$CONFIG_DIR"
      rm -f "$f.new"
      ( umask 077; printf '%s\n' "$url" > "$f.new" ) && mv -f "$f.new" "$f" || { rm -f "$f.new"; die "Could not write $f"; }
      echo "Saved ($(teamchat_kind))." ;;
    test)
      require_write "team-chat test"
      teamchat_need_url
      script="$(teamchat_script notify.sh)" || return 1
      DEPLOYS_LANG="$lang" teamchat_env bash "$script" --test ;;
    on)
      require_write "team-chat on"
      teamchat_need_url
      teamchat_script watch.sh >/dev/null || return 1
      # Switched on anew: it starts from now, never with what happened while it was off.
      teamchat_on || rm -f "$CONFIG_DIR/team-chat-state.json"
      job_on "$TEAMCHAT_LABEL" 300 DeployCenter-teamchat team-chat run --lang "$lang"
      ! command -v launchctl >/dev/null 2>&1 || { x_team_chat_main run --lang "$lang" >/dev/null 2>&1 || true; echo "New deploys are posted every 5 minutes while this Mac is awake."; } ;;
    off) job_off "$TEAMCHAT_LABEL" && echo "Nothing is posted any more." ;;
    run)
      teamchat_need_url
      script="$(teamchat_script watch.sh)" || return 1
      log_rotate DeployCenter-teamchat
      printf '{"routes":[{"to":"TEAM_CHAT_URL"}]}\n' > "$CONFIG_DIR/team-chat-routes.json" || die "Could not write $CONFIG_DIR/team-chat-routes.json"
      # The address goes to watch.sh in its environment, never on a command line.
      DEPLOYS_LANG="$lang" TEAM_CHAT_URL="$(head -n 1 "$f")" teamchat_env bash "$script" \
        --routes "$CONFIG_DIR/team-chat-routes.json" --state "$CONFIG_DIR/team-chat-state.json" ;;
  esac
}
