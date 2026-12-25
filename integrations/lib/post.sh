#!/bin/bash
# Sourced by notify and digest: one message to one webhook (Discord, Slack-style, ntfy, Telegram,
# Microsoft Teams, Google Chat, Matrix hookshot, Pushover, Gotify, Webex, Feishu/Lark, DingTalk, Signal, Bark,
# PagerDuty).
#
#   format="$(webhook_format "$url")"                 DEPLOYS_NOTIFY_FORMAT, or guessed from the host
#   webhook_body "$format" "$text" [url] [label]      sets $WEBHOOK_BODY and $WEBHOOK_TYPE; with a
#                                                     url, a link button (Slack, Telegram, ntfy) or a link line
#   webhook_send "$url" "$format"                     posts $WEBHOOK_BODY
#
# The webhook URL is a secret (Telegram's carries the bot token): it goes to curl on stdin, never
# on the command line. So does an ntfy access token (DEPLOYS_NOTIFY_TOKEN).
#
# custom:   DEPLOYS_NOTIFY_FORMAT=custom and DEPLOYS_NOTIFY_TEMPLATE='{summary: .text, link: .url}' (jq; input {text, url, label})
# ntfy:     DEPLOYS_NOTIFY_PRIORITY (1-5 or min, low, default, high, urgent), DEPLOYS_NOTIFY_TAGS (a,b),
#           DEPLOYS_NOTIFY_TOKEN (a protected topic)
# json:     one stable shape for Zapier, Make, n8n, IFTTT or a receiver of your own (never guessed from the host):
#           {"schema":1, "event":"deploy|summary", "at":"<UTC>", "text":…, "url":…|null} and, for a deploy, its facts
#           (project, status, platform, commit …). integrations/notify/event.schema.json describes it.
# plain:    {"text": ...} only, no blocks (Mattermost, Rocket.Chat, Zulip-style hooks)
# Pushover: DEPLOYS_PUSHOVER_TOKEN (the app) and DEPLOYS_PUSHOVER_USER (you); the URL is
#           https://api.pushover.net/1/messages.json
# email:    an smtps:// (or smtp://, sent with STARTTLS) URL, with the login in it:
#           smtps://user:password@smtp.example.com:465. DEPLOYS_NOTIFY_MAIL_FROM (one address) and
#           DEPLOYS_NOTIFY_MAIL_TO (addresses, comma-separated). The URL goes to curl on stdin like a webhook's.
# gotify:   https://gotify.example.com/message?token=<app token>, or the URL without it and the token in
#           DEPLOYS_NOTIFY_TOKEN (sent as X-Gotify-Key on stdin). DEPLOYS_NOTIFY_PRIORITY as for ntfy, or 0-10.
# webex:    a Webex incoming webhook, https://webexapis.com/v1/webhooks/incoming/<id>
# feishu:   a Feishu or Lark custom bot, https://open.feishu.cn/open-apis/bot/v2/hook/<id> (or open.larksuite.com)
# dingtalk: a DingTalk custom robot, https://oapi.dingtalk.com/robot/send?access_token=<token>
#           Feishu and DingTalk answer HTTP 200 with an error code in the body: a code other than 0 is a failure.
# signal:   a signal-cli-rest-api server, https://signal.example.com/v2/send; DEPLOYS_SIGNAL_NUMBER (the account,
#           +491701234567) and DEPLOYS_SIGNAL_RECIPIENTS (numbers or group.<id>, comma-separated). Added in
#           webhook_send, so a dry run does not print them.
# mattermost: a Mattermost incoming webhook with a message attachment (DEPLOYS_NOTIFY_FORMAT=mattermost: your own
#           host cannot be guessed; without it the Slack format is sent, which Mattermost also reads).
# zulip:    Zulip's Slack-compatible hook, https://<org>.zulipchat.com/api/v1/external/slack_incoming?api_key=<key>&stream=<s>
# wecom:    a WeCom group robot, https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=<key>; refuses in a 200 like DingTalk.
# line:     the LINE Messaging API, https://api.line.me/v2/bot/message/broadcast (every follower), or .../push with
#           DEPLOYS_LINE_TO=<user or group id>; the channel access token in DEPLOYS_NOTIFY_TOKEN.
# bark:     Bark (iOS push), https://api.day.app/<device key> or your own bark-server with DEPLOYS_NOTIFY_FORMAT=bark.
#           DEPLOYS_NOTIFY_PRIORITY high/urgent (or 4, 5) is "timeSensitive", min/low (1, 2) "passive".
# pagerduty: PagerDuty Events API v2, https://events.pagerduty.com/v2/enqueue (or events.eu.pagerduty.com), with
#           the integration key in DEPLOYS_PAGERDUTY_KEY (added in webhook_send, never printed). A failed deploy
#           opens an incident (severity error) per project, the next live or rolled-back one resolves it;
#           other events and texts are severity info.

# The destination URLs, one per line: DEPLOYS_NOTIFY_URL, DEPLOYS_NOTIFY_URLS (comma-separated) and the
# first line of DEPLOYS_NOTIFY_URL_FILE; with none of the three set, the file `deploys notify` reads
# (notify-webhook). A file keeps the URL (a secret) out of a plist or crontab; it must not be readable
# by group or others (chmod 600). Returns 1 on a bad file.
webhook_hook_file() {
  [ -z "${DEPLOYS_NOTIFY_URL:-}${DEPLOYS_NOTIFY_URLS:-}${DEPLOYS_NOTIFY_URL_FILE:-}" ] || return 1
  local f="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/notify-webhook"
  [ -f "$f" ] && echo "$f"
}
webhook_urls() {
  local f="${DEPLOYS_NOTIFY_URL_FILE:-}" name=DEPLOYS_NOTIFY_URL_FILE mode u
  [ -z "${DEPLOYS_NOTIFY_URL:-}" ] || printf '%s\n' "$DEPLOYS_NOTIFY_URL"
  [ -z "${DEPLOYS_NOTIFY_URLS:-}" ] || printf '%s\n' "$DEPLOYS_NOTIFY_URLS" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sed '/^$/d'
  if [ -z "$f" ] && f="$(webhook_hook_file)"; then name=notify-webhook; fi
  if [ -n "$f" ]; then
    [ -f "$f" ] || { echo "$name: $f is not a file" >&2; return 1; }
    mode="$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f" 2>/dev/null)" || mode=""
    case "$mode" in *[1-7]?|*[1-7]) echo "$name: $f must not be readable by group or others (chmod 600)" >&2; return 1 ;; esac
    u="$(head -n 1 "$f" | tr -d '\r')"; [ -z "$u" ] || printf '%s\n' "$u"
  fi
  return 0
}

webhook_format() {
  local host f
  [ -n "${DEPLOYS_NOTIFY_FORMAT:-}" ] && { echo "$DEPLOYS_NOTIFY_FORMAT"; return; }
  # notify-webhook's second line `plain`: the bare text, which here is ntfy's format (`plain` would post JSON).
  if f="$(webhook_hook_file)" && [ "$(sed -n 1p "$f" | tr -d '\r')" = "$1" ] \
     && [ "$(sed -n 2p "$f" | tr -d '\r[:space:]')" = plain ]; then echo ntfy; return; fi
  case "$1" in smtp://*|smtps://*) echo email; return ;; esac
  # user:password@ before the host is not the host (https://user:pw@hooks.slack.com/... names Slack).
  host="$(printf '%s' "$1" | sed -E 's#^[a-zA-Z]+://([^/?#@]*@)?([^/:?#]+).*#\2#')"
  case "$host" in
    discord.com|*.discord.com|discordapp.com|*.discordapp.com) echo discord ;;
    api.telegram.org) echo telegram ;;
    ntfy.sh|*.ntfy.sh|ntfy.*) echo ntfy ;;
    *.webhook.office.com|*.logic.azure.com|*.powerplatform.com|*.powerautomate.com) echo teams ;;
    chat.googleapis.com) echo googlechat ;;
    api.pushover.net) echo pushover ;;
    webexapis.com) echo webex ;;
    open.feishu.cn|open.larksuite.com) echo feishu ;;
    oapi.dingtalk.com) echo dingtalk ;;
    api.day.app) echo bark ;;
    qyapi.weixin.qq.com) echo wecom ;;
    api.line.me) echo line ;;
    events.pagerduty.com|events.eu.pagerduty.com) echo pagerduty ;;
    *) case "$1" in https://*/message\?token=*|https://*/message\?*\&token=*) echo gotify ;;
         */api/v1/external/slack_incoming*) echo zulip ;;
         */v2/send) echo signal ;; *) echo slack ;; esac ;;
  esac
}

# Discord takes 2000 characters, Telegram 4096: a longer text is cut, with a note, instead of
# the whole message being refused (HTTP 400).
# The note says where the full list is: the caller sets WEBHOOK_CUT_HINT (the digest has an issue, notify has not).
cut_text() { jq -rn --arg t "$1" --argjson n "$2" --arg h "${WEBHOOK_CUT_HINT:-see the full list in the issue or with deploys changed}" '$t | if length > $n then .[0:$n] + "\n… (cut, \($h))" else . end'; }

# ntfy counts bytes, not characters: past 4096 it turns the message into a file, and the phone shows only its name.
cut_bytes() { jq -rn --arg t "$1" --argjson n "$2" --arg h "${WEBHOOK_CUT_HINT:-see the full list in the issue or with deploys changed}" '$t | if utf8bytelength > $n then (.[0:$n] | until(utf8bytelength <= $n; .[0:(length * $n / utf8bytelength | floor)])) + "\n… (cut, \($h))" else . end'; }

webhook_body() {
  local format="$1" text="$2" link="${3:-}" label="${4:-Open}"
  WEBHOOK_LINK="$link"; WEBHOOK_LABEL="$label"; WEBHOOK_EVENT=summary
  case "$format" in
    discord)  text="$(cut_text "$text" 1800)" ;;
    telegram) text="$(cut_text "$text" 3900)" ;;
    pushover) text="$(cut_text "$text" 1000)" ;;
    googlechat) text="$(cut_text "$text" 4000)" ;;
    # Teams takes a card of about 28 KB, Slack 40 000 characters (3000 per block, handled below; escaping
    # grows a text), Matrix hookshot a message of a few 10 KB: a long list is cut with a note, not refused.
    teams)    text="$(cut_text "$text" 15000)" ;;
    slack)    text="$(cut_text "$text" 25000)" ;;
    matrix)   text="$(cut_text "$text" 15000)" ;;
    plain|json) text="$(cut_text "$text" 15000)" ;;
    email)    text="$(cut_text "$text" 50000)" ;;
    # Webex takes about 7400 bytes, DingTalk 20 000, Feishu about 30 KB, Gotify has no fixed limit.
    webex)    text="$(cut_text "$text" 6000)" ;;
    dingtalk) text="$(cut_text "$text" 15000)" ;;
    feishu|gotify|signal) text="$(cut_text "$text" 15000)" ;;
    mattermost|zulip) text="$(cut_text "$text" 9000)" ;;   # Zulip takes 10 000, Mattermost 16 000
    wecom)    text="$(cut_bytes "$text" 1600)" ;;          # WeCom counts 2048 bytes, the link among them
    line)     text="$(cut_text "$text" 4000)" ;;           # LINE: 5000 characters
    bark)     text="$(cut_text "$text" 3500)" ;;   # an iOS push carries about 4 KB
    pagerduty) text="$(cut_text "$text" 8000)" ;;  # the summary is cut to 1024, the details carry the rest
  esac
  case "$format" in
    discord)  WEBHOOK_TYPE="application/json"
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{content:($t + (if $u != "" then "\n\($l): <\($u)>" else "" end)), allowed_mentions:{parse:[]}}')" ;;
    slack)    WEBHOOK_TYPE="application/json"
              # Slack reads <!channel>, <@U123> and <https://x|text> in any text: & < > are escaped
              # (Slack's own rule), so a project name or PR title cannot ping a channel or fake a link.
              # The block text is cut before escaping (to a length that still fits afterwards), so the cut
              # cannot fall inside "&amp;".
              WEBHOOK_BODY="$(jq -nc --arg raw "$text" --arg u "$link" --arg l "$label" '
                def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
                def fit($n): if $n <= 0 or (.[0:$n] | esc | length) <= 2899 then .[0:$n] else fit($n - 50) end;
                ($raw | esc) as $t
                | ($t + (if $u != "" then "\n\($l): \($u)" else "" end)) as $full
                | {text:$full}
                + (if $u == "" then {} else {blocks:[
                    {type:"section", text:{type:"mrkdwn", text:(if ($t | length) > 2900 then ($raw | fit(2900) | esc) + "…" else $t end)}},
                    {type:"actions", elements:[{type:"button", style:"primary", text:{type:"plain_text", text:$l}, url:$u}]}]} end)')" ;;
    telegram) WEBHOOK_TYPE="application/json"
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{text:$t, disable_web_page_preview:true}
                + (if $u != "" then {reply_markup:{inline_keyboard:[[{text:$l, url:$u}]]}} else {} end)')" ;;
    ntfy)     WEBHOOK_TYPE="text/plain; charset=utf-8"; WEBHOOK_BODY="$(cut_bytes "$text" 3900)" ;;
    plain)    WEBHOOK_TYPE="application/json"
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{text:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}')" ;;
    json)     WEBHOOK_TYPE="application/json"
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" '{schema:1, event:"summary", at:(now | floor | todate), text:$t, url:(if $u == "" then null else $u end)}')" ;;
    teams)    WEBHOOK_TYPE="application/json"
              # A Teams workflow ("Post to a channel when a webhook request is received") takes an
              # Adaptive Card; the link is a button.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{type:"message", attachments:[{
                contentType:"application/vnd.microsoft.card.adaptive", contentUrl:null, content:({
                  "$schema":"http://adaptivecards.io/schemas/adaptive-card.json", type:"AdaptiveCard", version:"1.4",
                  # A TextBlock reads Markdown: [x](url) in a commit text would be a link next to the button.
                  body:[{type:"TextBlock", text:($t | gsub("\\["; "(") | gsub("\\]"; ")")), wrap:true}]}
                  + (if $u != "" then {actions:[{type:"Action.OpenUrl", title:$l, url:$u}]} else {} end))}]}')" ;;
    googlechat) WEBHOOK_TYPE="application/json; charset=utf-8"
              # <url|text> is a link in Google Chat: angle brackets in the text itself are made harmless.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{text:(($t | gsub("<"; "\u2039") | gsub(">"; "\u203a")) + (if $u != "" then "\n<\($u)|\($l)>" else "" end))}')" ;;
    matrix)   WEBHOOK_TYPE="application/json"
              # A matrix-hookshot generic webhook: text, plus html for clients that show it.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{text:($t + (if $u != "" then "\n\($l): \($u)" else "" end)), username:"Deploy Center"}')" ;;
    pushover) WEBHOOK_TYPE="application/json"
              [ -n "${DEPLOYS_PUSHOVER_TOKEN:-}" ] && [ -n "${DEPLOYS_PUSHOVER_USER:-}" ] \
                || { echo "Pushover needs DEPLOYS_PUSHOVER_TOKEN and DEPLOYS_PUSHOVER_USER" >&2; return 1; }
              # The keys are added in webhook_send, so a dry run never prints them.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" \
                '{title:"Deploy Center", message:$t} + (if $u != "" then {url:$u, url_title:$l} else {} end)')" ;;
    gotify)   WEBHOOK_TYPE="application/json"
              # The link opens on a tap (client::notification); the priority is added in webhook_send.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{title:"Deploy Center",
                message:($t + (if $u != "" then "\n\($l): \($u)" else "" end)),
                extras:({"client::display":{contentType:"text/plain"}} + (if $u != "" then {"client::notification":{click:{url:$u}}} else {} end))}')" ;;
    webex)    WEBHOOK_TYPE="application/json"
              # text, not markdown: a project name or commit title cannot add a link or a mention.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{text:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}')" ;;
    feishu)   WEBHOOK_TYPE="application/json"
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{msg_type:"text", content:{text:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}}')" ;;
    dingtalk) WEBHOOK_TYPE="application/json"
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{msgtype:"text", text:{content:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}, at:{isAtAll:false}}')" ;;
    wecom)    WEBHOOK_TYPE="application/json"
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{msgtype:"text", text:{content:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}}')" ;;
    line)     WEBHOOK_TYPE="application/json"
              # The receiver is added in webhook_send (checked there), so a dry run does not print it.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{messages:[{type:"text", text:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}]}')" ;;
    mattermost|zulip) WEBHOOK_TYPE="application/json"
              # A project name or commit title must not call everybody: a zero-width space after the @ of the group words.
              WEBHOOK_BODY="$(jq -nc --arg f "$format" --arg t "$text" --arg u "$link" --arg l "$label" '
                ($t | gsub("@(?=\\**(all|channel|here|everyone|stream|topic)\\b)"; "@\u200b"; "i")) as $t
                | if $f == "zulip" then {text:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}
                  else {username:"Deploy Center", attachments:[{fallback:$t, text:$t} + (if $u != "" then {title:$l, title_link:$u} else {} end)]} end')" ;;
    signal)   WEBHOOK_TYPE="application/json"
              # The numbers are added in webhook_send (checked there), so a dry run does not print them.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{message:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}')" ;;
    bark)     WEBHOOK_TYPE="application/json; charset=utf-8"
              # A tap opens the link; the level is added in webhook_send.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" '{title:"Deploy Center", body:$t, group:"deploys"} + (if $u != "" then {url:$u} else {} end)')" ;;
    pagerduty) WEBHOOK_TYPE="application/json"
              # The integration key is added in webhook_send. A text is one info event: its first line is the summary.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{event_action:"trigger",
                payload:{summary:($t | split("\n")[0] | .[0:1024]), source:"deploy-center", severity:"info", custom_details:{text:$t}}}
                + (if $u != "" then {links:[{href:$u, text:$l}]} else {} end)')" ;;
    mattermost) WEBHOOK_TYPE="application/json"
              # A zero-width space after every @ keeps @channel or a package name from pinging anyone; [x](url)
              # in a commit text would be a link of its own, so the brackets go.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '($t | gsub("@"; "@\u200b") | gsub("\\["; "(") | gsub("\\]"; ")")) as $s
                | {attachments:[{fallback:$s, color:"#3b82f6", text:$s} + (if $u != "" then {title:$l, title_link:$u} else {} end)]}')" ;;
    zulip)    WEBHOOK_TYPE="application/json"
              # The same for Zulip (@**all**). The link is plain text: the hook shows no buttons.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{text:(($t | gsub("@"; "@\u200b") | gsub("\\["; "(") | gsub("\\]"; ")")) + (if $u != "" then "\n\($l): \($u)" else "" end))}')" ;;
    wecom)    WEBHOOK_TYPE="application/json"
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{msgtype:"text", text:{content:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}}')" ;;
    line)     WEBHOOK_TYPE="application/json"
              # "to" (DEPLOYS_LINE_TO) is added in webhook_send, so a dry run does not print the id.
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" '{messages:[{type:"text", text:($t + (if $u != "" then "\n\($l): \($u)" else "" end))}]}')" ;;
    custom)   WEBHOOK_TYPE="application/json"
              # Your own body for Opsgenie or a Lambda:
              # DEPLOYS_NOTIFY_TEMPLATE is a jq program. Its input is {text, url, label}; what it prints is the body.
              [ -n "${DEPLOYS_NOTIFY_TEMPLATE:-}" ] \
                || { echo "DEPLOYS_NOTIFY_FORMAT=custom needs DEPLOYS_NOTIFY_TEMPLATE (a jq program: input {text, url, label}, output the JSON body)" >&2; return 1; }
              WEBHOOK_BODY="$(jq -nc --arg t "$text" --arg u "$link" --arg l "$label" "{text:\$t, url:\$u, label:\$l} | ${DEPLOYS_NOTIFY_TEMPLATE}")" \
                || { echo "DEPLOYS_NOTIFY_TEMPLATE is not a valid jq program, or it failed on {text, url, label}" >&2; return 1; }
              [ -n "$WEBHOOK_BODY" ] || { echo "DEPLOYS_NOTIFY_TEMPLATE printed nothing" >&2; return 1; } ;;
    email)    WEBHOOK_TYPE="message/rfc822"
              mail_message "$text" "$link" "$label" || return 1 ;;
    *) echo "Unknown DEPLOYS_NOTIFY_FORMAT: $format (discord, slack, ntfy, telegram, teams, googlechat, matrix, pushover, gotify, webex, feishu, dingtalk, signal, bark, mattermost, zulip, wecom, line, pagerduty, plain, json, email, custom)" >&2; return 1 ;;
  esac
}

# An e-mail address list as SMTP takes it: one address per line. Plain addresses only (no names, no
# quotes), so nothing in DEPLOYS_NOTIFY_MAIL_FROM / _TO can add a header or a recipient of its own.
mail_addresses() {  # mail_addresses <variable name> <value> [one]
  local name="$1" v="$2" one="${3:-}" a n=0 out=""
  [ -n "$v" ] || { echo "E-mail needs $name" >&2; return 1; }
  case "$v" in *[[:cntrl:]]*) echo "$name has a line break or another control character" >&2; return 1 ;; esac
  while IFS= read -r a; do
    a="$(printf '%s' "$a" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    [ -n "$a" ] || continue
    printf '%s' "$a" | grep -Eq '^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$' \
      || { echo "$name: \"$a\" is not a plain e-mail address (name@example.com)" >&2; return 1; }
    n=$((n + 1)); out="$out$a
"
  done <<EOT
$(printf '%s' "$v" | tr ',' '\n')
EOT
  [ "$n" -gt 0 ] || { echo "E-mail needs $name" >&2; return 1; }
  [ -z "$one" ] || [ "$n" = 1 ] || { echo "$name takes one address" >&2; return 1; }
  [ "$n" -le 20 ] || { echo "$name: at most 20 addresses" >&2; return 1; }
  printf '%s' "$out"
}

# The whole message (headers and text, CRLF line ends) in $WEBHOOK_BODY. The subject is the first line of the
# text (120 characters at most): plain when it is printable ASCII, else encoded (RFC 2047) in words of 11 characters,
# each under the 75 an encoded word may have, so an umlaut cannot break the header.
mail_message() {
  local text="$1" link="${2:-}" label="${3:-Open}" from to subj dom mid
  from="$(mail_addresses DEPLOYS_NOTIFY_MAIL_FROM "${DEPLOYS_NOTIFY_MAIL_FROM:-}" one)" || return 1
  to="$(mail_addresses DEPLOYS_NOTIFY_MAIL_TO "${DEPLOYS_NOTIFY_MAIL_TO:-}")" || return 1
  from="$(printf '%s' "$from" | head -n 1)"; dom="${from#*@}"
  subj="$(jq -rn --arg t "$text" '($t | split("\n")[0] | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:120]) as $s
    | (if $s == "" then "Deploy Center" else $s end)
    | if test("^[\\x20-\\x7e]*$") then . else [range(0; length; 11) as $i | .[$i:$i + 11] | "=?UTF-8?B?\(@base64)?="] | join("\n ") end')"
  mid="$(date -u +%Y%m%d%H%M%S).$$.${RANDOM}@$dom"
  [ -z "$link" ] || text="$text

$label: $link"
  WEBHOOK_BODY="$(
    printf 'From: Deploy Center <%s>\n' "$from"
    printf 'To: %s\n' "$(printf '%s' "$to" | paste -sd, - | sed 's/,/, /g')"
    printf 'Subject: %s\n' "$subj"
    printf 'Date: %s\n' "$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
    printf 'Message-ID: <%s>\n' "$mid"
    printf 'MIME-Version: 1.0\nContent-Type: text/plain; charset=UTF-8\nContent-Transfer-Encoding: 8bit\nAuto-Submitted: auto-generated\n\n'
    printf '%s\n' "$text"
  )"
  # CRLF line ends, as SMTP wants them (awk: BSD sed on macOS reads \r in a replacement as a plain r).
  WEBHOOK_BODY="$(printf '%s\n' "$WEBHOOK_BODY" | awk '{ printf "%s\r\n", $0 }')"
}

# Sends $WEBHOOK_BODY (a whole message from mail_message) over SMTP. smtps:// is TLS from the start;
# smtp:// must switch to TLS (STARTTLS, --ssl-reqd), except to this machine (a local relay). The URL with
# the login, sender and recipients go to curl on stdin, never on its command line.
mail_send() {
  local url="$1" f h tls="" rc=0 from to a
  case "$url" in
    smtps://*) ;;
    smtp://*) h="${url#smtp://}"; h="${h%%[/?#]*}"; h="${h##*@}"
      case "$h" in localhost|localhost:*|127.0.0.1|127.0.0.1:*|\[::1\]|\[::1\]:*) ;; *) tls='ssl-reqd' ;; esac ;;
    *) echo "E-mail: the URL must start with smtps:// or smtp://" >&2; return 1 ;;
  esac
  case "$url" in *'"'*|*'\'*|*$'\n'*|*[[:space:]]*) echo "The SMTP URL has characters a URL cannot have" >&2; return 1 ;; esac
  from="$(mail_addresses DEPLOYS_NOTIFY_MAIL_FROM "${DEPLOYS_NOTIFY_MAIL_FROM:-}" one)" || return 1
  to="$(mail_addresses DEPLOYS_NOTIFY_MAIL_TO "${DEPLOYS_NOTIFY_MAIL_TO:-}")" || return 1
  f="$(umask 077; mktemp)" || return 1
  # Ctrl-C or a timeout kill must not leave the message in $TMPDIR (as in webhook_send); the caller's traps come back after.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  WEBHOOK_TMP="$f"
  trap 'rm -f "$WEBHOOK_TMP" "$WEBHOOK_TMP.err"; exit 130' INT
  trap 'rm -f "$WEBHOOK_TMP" "$WEBHOOK_TMP.err"; exit 143' TERM
  printf '%s' "$WEBHOOK_BODY" > "$f"
  { printf 'url = "%s"\n' "$url"; [ -z "$tls" ] || printf '%s\n' "$tls"
    printf 'mail-from = "%s"\n' "$from"
    while IFS= read -r a; do [ -z "$a" ] || printf 'mail-rcpt = "%s"\n' "$a"; done <<<"$to"; } \
    | curl -g -sS -K - --connect-timeout 10 --max-time 30 -T "$f" 2>"$f.err" || rc=$?
  # -g: a [ or { in the URL is no curl range. And curl may name the URL in an error: what it says is shown without a login (user:password@) in it.
  if [ -s "$f.err" ]; then sed -E 's#(smtps?://)[^@/[:space:]]*@#\1[login hidden]@#g' "$f.err" | head -n 3 >&2; fi
  rm -f "$f" "$f.err"
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  [ "$rc" = 0 ] || echo "E-mail not sent (curl exit $rc): check the SMTP URL, the login and the addresses" >&2
  return "$rc"
}

# One finished deploy as a rich message: Slack blocks, a Discord embed, a Teams Adaptive Card; every other format
# gets the same facts as text. The event is JSON:
#   {"project":"web", "status":"live|failed|building|rolledback", "platform":"vercel", "duration":125,
#    "commit":"abc1234", "by":"dev-one", "url":"https://…"}   (project and status are required; duration in
#    seconds; "by" is who started it: a login or a name; optional "failedInARow" (a count) and "usualDuration"
#    (seconds) add the facts "In a row" and "Usually ... slower"; "failingMinutes" (an escalation of watch.sh) adds
#    "Still failing after"; "owner" (from owners.json) adds "Owner"; "forcedReason" (watch.sh) adds "Forced": why a
#    gate was passed. Status "forced": only known to have been started that way, no result yet)
#    Status "approval" (a deploy refused until someone approves it) takes "approvalsHave" and "approvalsNeeded"
#    (the fact "Approvals: 0 of 1"); its url is the pull request to approve.
#    A live event may carry "prs" ([{"n":12, "title":"…"}], listed under "Now live": 10 at most, then "+N more"),
#    "prsMore" (how many were left out before) and "prsPartial" (there are more than anyone could list).
# Its link ("url") wins over the link argument. Nothing here deploys or rolls back: for a live or failed deploy the
# message carries a rollback HINT (the commands to look and decide), as text. DEPLOYS_LANG=de for German.
# Sets $WEBHOOK_BODY and $WEBHOOK_TYPE like webhook_body; returns 1 with a message for a bad event.
# shipped($lang): the pull requests a live event took out, as lines; used here and under the burst list of watch.sh.
WEBHOOK_SHIPPED_DEF='def shipped($lang): . as $e
  | [(if $e.status == "live" and ($e.prs | type) == "array" then $e.prs[] else empty end)
      | select(type == "object" and (.n | type) == "number" and (.title | type) == "string")] as $p
  | (([($p | length) - 10, 0] | max) + (if ($e.prsMore | type) == "number" and $e.prsMore > 0 then ($e.prsMore | floor) else 0 end)) as $more
  | if ($p | length) == 0 then [] else
      [$p[0:10][] | "#\(.n | floor) \(.title | gsub("[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069]+"; " ") | .[0:80])"]
      + (if $more > 0 then ["+\($more) " + (if $lang == "de" then "weitere" else "more" end)] else [] end)
      + (if $e.prsPartial == true then [if $lang == "de" then "(Liste unvollständig)" else "(list incomplete)" end] else [] end)
    end;'

webhook_event_body() {
  local format="$1" ev="$2" link="${3:-}" label="${4:-Open}" norm text
  WEBHOOK_EVENT=deploy
  norm="$(jq -c --arg lang "${DEPLOYS_LANG:-en}" --arg u "$link" "$WEBHOOK_SHIPPED_DEF"'
    def pad: tostring | if length < 2 then "0" + . else . end;
    def dur: floor as $s | if $s >= 3600 then "\($s / 3600 | floor) h \(($s % 3600) / 60 | floor | pad)"
      elif $s >= 60 then "\($s / 60 | floor) min \($s % 60 | pad) s" else "\($s) s" end;
    (if $lang == "de" then {live:"Live", failed:"Fehlgeschlagen", building:"Baut", rolledback:"Zurückgerollt", waiting:"Wartet", approval:"Freigabe gesucht", forced:"Erzwungen", forcedtitle:"Deploy erzwungen",
        waits:"wartet", waitfor:"Wartet seit", awaits:"wartet auf Freigabe", approvals:"Freigaben", approvalsv:"%s von %s", hours:"%s h", commits:"Commits",
        project:"Projekt", status:"Status", duration:"Dauer", commit:"Commit", platform:"Plattform", by:"Gestartet von",
        nowlive:"Jetzt live", row:"In Folge", rowv:"%s Fehlschläge", usual:"Sonst", slower:"langsamer", still:"Nicht behoben seit", stillv:"%s min", owner:"Zuständig",
        is:"ist", hint:"Rollback nur nach Prüfung: deploys history %s, dann deploys rollback %s --yes. Diese Nachricht rollt nichts zurück."}
     else {live:"Live", failed:"Failed", building:"Building", rolledback:"Rolled back", waiting:"Waiting", approval:"Approval wanted", forced:"Forced", forcedtitle:"deploy forced",
        waits:"is waiting", waitfor:"Waiting for", awaits:"waits for approval", approvals:"Approvals", approvalsv:"%s of %s", hours:"%s h", commits:"Commits",
        project:"Project", status:"Status", duration:"Duration", commit:"Commit", platform:"Platform", by:"Started by",
        nowlive:"Now live", row:"In a row", rowv:"%s failures", usual:"Usually", slower:"slower", still:"Still failing after", stillv:"%s min", owner:"Owner",
        is:"is", hint:"Roll back only after checking: deploys history %s, then deploys rollback %s --yes. This message rolls nothing back."} end) as $t
    | if type != "object" then error("the event must be a JSON object") else . end
    | if (.project | type) != "string" or (.project | test("^(?=.{1,100}$)[A-Za-z0-9._:-]+(/[A-Za-z0-9._-]+)?$") | not) then error("event.project must be a project name") else . end
    | if ([.status] | inside(["live", "failed", "building", "rolledback", "waiting", "approval", "forced"]) | not) then error("event.status must be live, failed, building, rolledback, waiting, approval or forced") else . end
    | if .forcedReason != null and (.forcedReason | type) != "string" then error("event.forcedReason must be text") else . end
    | if .duration != null and ((.duration | type) != "number" or .duration < 0) then error("event.duration must be seconds (a number)") else . end
    | if .commit != null and ((.commit | type) != "string" or (.commit | test("^[0-9a-fA-F]{4,40}$") | not)) then error("event.commit must be a commit id") else . end
    | if .platform != null and ((.platform | type) != "string" or (.platform | test("^[a-z0-9]{1,30}$") | not)) then error("event.platform must be a platform id like vercel") else . end
    | if .by != null and ((.by | type) != "string" or (.by | test("^[A-Za-z0-9][A-Za-z0-9._@ +-]{0,63}$") | not)) then error("event.by must be a name or login (letters, digits, . _ @ + - and spaces)") else . end
    | if .failedInARow != null and ((.failedInARow | type) != "number" or .failedInARow < 1) then error("event.failedInARow must be a count") else . end
    | if .owner != null and ((.owner | type) != "string" or (.owner | length) < 1 or (.owner | length) > 60 or (.owner | test("[\u0000-\u001f]"))) then error("event.owner must be a short name") else . end
    | if .failingMinutes != null and ((.failingMinutes | type) != "number" or .failingMinutes < 0) then error("event.failingMinutes must be a number") else . end
    | if .waitingHours != null and ((.waitingHours | type) != "number" or .waitingHours < 0) then error("event.waitingHours must be a number") else . end
    | if .pendingCommits != null and ((.pendingCommits | type) != "number" or .pendingCommits < 0) then error("event.pendingCommits must be a number") else . end
    | if .approvalsHave != null and ((.approvalsHave | type) != "number" or .approvalsHave < 0) then error("event.approvalsHave must be a count") else . end
    | if .approvalsNeeded != null and ((.approvalsNeeded | type) != "number" or .approvalsNeeded < 1) then error("event.approvalsNeeded must be a count, 1 or more") else . end
    | if .usualDuration != null and ((.usualDuration | type) != "number" or .usualDuration < 0) then error("event.usualDuration must be seconds (a number)") else . end
    | (.url // $u) as $link
    | (if $link == null or $link == "" then ""
       elif ($link | test("^https://[^ \"\\\\<>]+$")) or ($link | test("^http://(localhost|127\\.0\\.0\\.1)([:/][^ \"\\\\<>]*)?$")) then $link
       else error("event.url must be an https:// address") end) as $url
    | {shipped: shipped($lang), shippedTitle: $t.nowlive, project, status, title: (if .status == "forced" then "\(.project): \($t.forcedtitle)" elif .status == "waiting" then "\(.project) \($t.waits)" elif .status == "approval" then "\(.project) \($t.awaits)" else "\(.project) \($t.is) \($t[.status])" end),
       color: ({live: 3066993, failed: 15158332, building: 15844367, rolledback: 9807270, waiting: 3447003, approval: 10181046, forced: 15105570}[.status]),
       fields: ([[$t.project, .project], [$t.status, $t[.status]]]
         + (if .platform then [[$t.platform, .platform]] else [] end)
         + (if .duration != null then [[$t.duration, (.duration | dur)]] else [] end)
         + (if .commit then [[$t.commit, .commit[0:7]]] else [] end)
         + (if .by then [[$t.by, .by]] else [] end)
         + (if .owner then [[$t.owner, .owner]] else [] end)
         + (if .forcedReason then [[$t.forced, (.forcedReason | gsub("[\u0000-\u001f\u007f]+"; " ") | .[0:240])]] else [] end)
         + (if .waitingHours != null then (.waitingHours | floor | tostring) as $h | [[$t.waitfor, ($t.hours | sub("%s"; $h))]] else [] end)
         + (if .approvalsNeeded != null then ((.approvalsHave // 0) | floor | tostring) as $h | (.approvalsNeeded | floor | tostring) as $n
             | [[$t.approvals, ($t.approvalsv | sub("%s"; $h) | sub("%s"; $n))]] else [] end)
         + (if .pendingCommits != null then [[$t.commits, (.pendingCommits | floor | tostring)]] else [] end)
         + (if .failedInARow then (.failedInARow | floor | tostring) as $n | [[$t.row, ($t.rowv | sub("%s"; $n))]] else [] end)
         + (if .failingMinutes != null then (.failingMinutes | floor | tostring) as $n | [[$t.still, ($t.stillv | sub("%s"; $n))]] else [] end)
         + (if .usualDuration != null then [[$t.usual, (.usualDuration | dur) + (if .duration != null and .usualDuration > 0 and .duration > .usualDuration
             then " (+\(((.duration / .usualDuration - 1) * 100) | round) %, \($t.slower))" else "" end)]] else [] end)),
       hint: (if .status == "live" or .status == "failed" then ($t.hint | sub("%s"; $ev) | sub("%s"; $ev)) else "" end),
       url: $url}' --arg ev "$(jq -r '.project // empty' <<<"$ev" 2>/dev/null)" <<<"$ev" 2>&1)" \
    || { echo "Bad event: $(printf '%s' "$norm" | sed -n 's/^jq: error (at [^)]*): //p' | head -n 1)" >&2; return 1; }
  WEBHOOK_LINK="$(jq -r '.url' <<<"$norm")"; WEBHOOK_LABEL="$label"
  case "$format" in
    slack)   WEBHOOK_TYPE="application/json"
             # & < > escaped (Slack's own rule), so a name cannot ping a channel or fake a link.
             WEBHOOK_BODY="$(jq -c --arg l "$label" '
               def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
               {text: (.title | esc), blocks: ([
                 {type:"header", text:{type:"plain_text", text:(.title | .[0:150])}},
                 {type:"section", fields: (.fields | map({type:"mrkdwn", text:"*\(.[0] | esc)*\n\(.[1] | esc)"}))}]
                + (if .shipped != [] then [{type:"section", text:{type:"mrkdwn", text:((["*\(.shippedTitle)*"] + (.shipped | map(esc)) | join("\n")) | .[0:2900])}}] else [] end)
                + (if .hint != "" then [{type:"context", elements:[{type:"mrkdwn", text:(.hint | esc)}]}] else [] end)
                + (if .url != "" then [{type:"actions", elements:[{type:"button", style:(if .status == "failed" then "danger" else "primary" end), text:{type:"plain_text", text:$l}, url:.url}]}] else [] end))}' <<<"$norm")" ;;
    discord) WEBHOOK_TYPE="application/json"
             # A field value takes 1024 characters; [ ] would make a link of a pull request title.
             WEBHOOK_BODY="$(jq -c '{allowed_mentions:{parse:[]}, embeds:[{title:.title, color:.color,
               fields: ((.fields | map({name:.[0], value:(.[1] | gsub("\\["; "(") | gsub("\\]"; ")")), inline:true}))
                 + (if .shipped != [] then [{name:.shippedTitle, value:(.shipped | join("\n") | gsub("\\["; "(") | gsub("\\]"; ")") | .[0:1024]), inline:false}] else [] end))}
               + (if .hint != "" then {footer:{text:.hint}} else {} end)
               + (if .url != "" then {url:.url} else {} end)]}' <<<"$norm")" ;;
    teams)   WEBHOOK_TYPE="application/json"
             WEBHOOK_BODY="$(jq -c --arg l "$label" '{type:"message", attachments:[{contentType:"application/vnd.microsoft.card.adaptive", contentUrl:null, content:({
               "$schema":"http://adaptivecards.io/schemas/adaptive-card.json", type:"AdaptiveCard", version:"1.4",
               body: ([{type:"TextBlock", text:.title, weight:"Bolder", size:"Medium", wrap:true,
                         color:({live:"Good", failed:"Attention", building:"Warning", rolledback:"Default", waiting:"Accent", approval:"Accent", forced:"Warning"}[.status])},
                       {type:"FactSet", facts:(.fields | map({title:.[0], value:(.[1] | gsub("\\["; "(") | gsub("\\]"; ")"))}))}]
                      + (if .shipped != [] then [{type:"TextBlock", text:.shippedTitle, weight:"Bolder", wrap:true}]
                          + (.shipped | map({type:"TextBlock", text:(gsub("\\["; "(") | gsub("\\]"; ")")), spacing:"None", wrap:true})) else [] end)
                      + (if .hint != "" then [{type:"TextBlock", text:.hint, isSubtle:true, wrap:true, size:"Small"}] else [] end))}
               + (if .url != "" then {actions:[{type:"Action.OpenUrl", title:$l, url:.url}]} else {} end))}]}' <<<"$norm")" ;;
    pagerduty) WEBHOOK_TYPE="application/json"
             # One incident per project: failed opens it (or adds to the open one), live or rolled back resolves it.
             # The other states are info events of their own, so they never resolve or reopen anything.
             WEBHOOK_BODY="$(jq -c --arg l "$label" '
               if .status == "failed" then {event_action:"trigger", dedup_key:"deploy-center/\(.project)"}
               elif .status == "live" or .status == "rolledback" then {event_action:"resolve", dedup_key:"deploy-center/\(.project)"}
               else {event_action:"trigger"} end
               + {payload:{summary:(.title | .[0:1024]), source:"deploy-center", component:.project,
                   severity:(if .status == "failed" then "error" else "info" end),
                   custom_details:((.fields | map({key:.[0], value:.[1]}) | from_entries)
                     + (if .shipped != [] then {(.shippedTitle): (.shipped | join("\n"))} else {} end) + (if .hint != "" then {hint:.hint} else {} end))}}
               + (if .url != "" then {links:[{href:.url, text:$l}]} else {} end)' <<<"$norm")" ;;
    json)    WEBHOOK_TYPE="application/json"
             # The checked facts under fixed names, always in English, and only these: an unknown key of the event is not passed on.
             WEBHOOK_BODY="$(jq -c --argjson n "$norm" '. as $e
               | {schema:1, event:"deploy", at:(now | floor | todate),
                  text:([$n.title] + ($n.fields | map("\(.[0]): \(.[1])")) | join("\n")), url:(if $n.url == "" then null else $n.url end),
                  project:$e.project, status:$e.status}
                 + ({platform, duration, commit, by, owner, forcedReason, failedInARow, failingMinutes, usualDuration, waitingHours, pendingCommits, approvalsHave, approvalsNeeded}
                    | with_entries(select(.value != null)))
                 + (if $n.shipped != [] then {shipped:$n.shipped} else {} end)' <<<"$ev")" ;;
    *)       text="$(jq -r '[.title] + (.fields | map("\(.[0]): \(.[1])")) + (if .shipped != [] then ["\(.shippedTitle):"] + .shipped else [] end) + (if .hint != "" then [.hint] else [] end) | join("\n")' <<<"$norm")"
             webhook_body "$format" "$text" "$WEBHOOK_LINK" "$label"; local rc=$?; WEBHOOK_EVENT=deploy; return "$rc" ;;
  esac
}

webhook_send() {
  local url="$1" format="$2" f extra=() h
  if [ "$format" = email ]; then mail_send "$url"; return; fi
  # http:// only to this machine (a local ntfy, a test server): elsewhere a token in the URL
  # (Telegram, Slack, Discord) would cross the network in clear text.
  case "$url" in
    https://*) ;;
    http://*)
      # The host is what stands between http:// and the first / ? #, after a user name: "http://localhost:x@other/"
      # goes to "other". A user name or password in an http:// URL is refused (it would cross the network in clear text).
      h="${url#http://}"; h="${h%%[/?#]*}"
      case "$h" in *@*) echo "DEPLOYS_NOTIFY_URL: an http:// URL with a user name or password is refused (use https://)" >&2; return 1 ;; esac
      case "$h" in
        localhost|localhost:*|127.0.0.1|127.0.0.1:*|\[::1\]|\[::1\]:*) ;;
        *)
          # A ntfy or Matrix server in your own network: allowed by name, only for the hosts you list.
          h="${h%%:*}"
          case ",${DEPLOYS_NOTIFY_ALLOW_HTTP_HOSTS:-}," in *",$h,"*) [ -n "$h" ] || { echo "DEPLOYS_NOTIFY_URL has no host" >&2; return 1; } ;;
            *) echo "DEPLOYS_NOTIFY_URL must start with https:// (http:// only for localhost)${DEPLOYS_NOTIFY_ALLOW_HTTP_HOSTS:+, or a host in DEPLOYS_NOTIFY_ALLOW_HTTP_HOSTS}" >&2; return 1 ;; esac ;;
      esac ;;
    *) echo "DEPLOYS_NOTIFY_URL must start with https:// (http:// only for localhost)" >&2; return 1 ;;
  esac
  case "$url" in *'"'*|*'\'*|*$'\n'*) echo "DEPLOYS_NOTIFY_URL has characters a URL cannot have" >&2; return 1 ;; esac
  f="$(umask 077; mktemp)" || return 1
  # Ctrl-C or a timeout kill must not leave the message text in $TMPDIR; the caller's own traps come back after.
  local old_int old_term; old_int="$(trap -p INT)"; old_term="$(trap -p TERM)"
  WEBHOOK_TMP="$f"
  trap 'rm -f "$WEBHOOK_TMP" "$WEBHOOK_TMP.resp"; exit 130' INT
  trap 'rm -f "$WEBHOOK_TMP" "$WEBHOOK_TMP.resp"; exit 143' TERM
  # Every early way out: the message file goes and the caller's own INT/TERM traps come back (a bare return left ours).
  webhook_give_up() { rm -f "$f"; trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"; echo "$*" >&2; }
  if [ "$format" = pushover ]; then
    # The keys from the environment inside jq, never as its arguments (ps would show them).
    DEPLOYS_PUSHOVER_TOKEN="${DEPLOYS_PUSHOVER_TOKEN:-}" DEPLOYS_PUSHOVER_USER="${DEPLOYS_PUSHOVER_USER:-}" \
      jq -c '{token:env.DEPLOYS_PUSHOVER_TOKEN, user:env.DEPLOYS_PUSHOVER_USER} + .' <<<"$WEBHOOK_BODY" > "$f"
  elif [ "$format" = gotify ]; then
    # ntfy's names (and 1-5) on Gotify's scale of 0-10; 0-10 as they are. Unset: Gotify's default for the app.
    local gp=""
    case "${DEPLOYS_NOTIFY_PRIORITY:-}" in
      "") ;; min) gp=1 ;; low) gp=3 ;; default) gp=5 ;; high) gp=8 ;; max|urgent) gp=10 ;;
      [0-9]|10) gp="$DEPLOYS_NOTIFY_PRIORITY" ;;
      *) webhook_give_up "DEPLOYS_NOTIFY_PRIORITY must be 0-10 or min, low, default, high, urgent for Gotify"; return 1 ;;
    esac
    jq -c --arg p "$gp" 'if $p != "" then . + {priority:($p | tonumber)} else . end' <<<"$WEBHOOK_BODY" > "$f"
  elif [ "$format" = signal ]; then
    # A number is + and 6-15 digits; a group is group.<base64 id>. Checked here, from the environment, not argv.
    local sn="${DEPLOYS_SIGNAL_NUMBER:-}" sr="${DEPLOYS_SIGNAL_RECIPIENTS:-}" r
    printf '%s' "$sn" | grep -Eq '^\+[0-9]{6,15}$' \
      || { webhook_give_up "Signal needs DEPLOYS_SIGNAL_NUMBER, the account's number like +491701234567"; return 1; }
    [ -n "$sr" ] || { webhook_give_up "Signal needs DEPLOYS_SIGNAL_RECIPIENTS (numbers or group.<id>, comma-separated)"; return 1; }
    for r in $(printf '%s' "$sr" | tr ',' ' '); do
      printf '%s' "$r" | grep -Eq '^(\+[0-9]{6,15}|group\.[A-Za-z0-9+/=_-]{8,200})$' \
        || { webhook_give_up "DEPLOYS_SIGNAL_RECIPIENTS: \"$r\" is not a number (+491701234567) or group.<id>"; return 1; }
    done
    DC_SN="$sn" DC_SR="$sr" jq -c '. + {number:env.DC_SN, recipients:(env.DC_SR | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != "")))}' <<<"$WEBHOOK_BODY" > "$f"
  elif [ "$format" = line ]; then
    printf '%s' "${DEPLOYS_LINE_TO:-}" | grep -Eq '^[UCR][0-9a-f]{32}$' \
      || { webhook_give_up "LINE needs DEPLOYS_LINE_TO, the id of a user, group or room (U, C or R and 32 characters)"; return 1; }
    [ -n "${DEPLOYS_NOTIFY_TOKEN:-}" ] || { webhook_give_up "LINE needs DEPLOYS_NOTIFY_TOKEN, the channel access token"; return 1; }
    DC_TO="$DEPLOYS_LINE_TO" jq -c '{to:env.DC_TO} + .' <<<"$WEBHOOK_BODY" > "$f"
  elif [ "$format" = pagerduty ]; then
    # From the environment inside jq, never as an argument. A routing key is 32 letters and digits.
    printf '%s' "${DEPLOYS_PAGERDUTY_KEY:-}" | grep -Eq '^[A-Za-z0-9]{20,64}$' \
      || { webhook_give_up "PagerDuty needs DEPLOYS_PAGERDUTY_KEY, the integration (routing) key of an Events API v2 integration"; return 1; }
    DEPLOYS_PAGERDUTY_KEY="$DEPLOYS_PAGERDUTY_KEY" jq -c '{routing_key:env.DEPLOYS_PAGERDUTY_KEY} + .' <<<"$WEBHOOK_BODY" > "$f"
  elif [ "$format" = bark ]; then
    local bl=""
    case "${DEPLOYS_NOTIFY_PRIORITY:-}" in
      ""|3|default) ;; 4|5|high|max|urgent) bl=timeSensitive ;; 1|2|min|low) bl=passive ;;
      *) webhook_give_up "DEPLOYS_NOTIFY_PRIORITY must be 1-5 or min, low, default, high, urgent"; return 1 ;;
    esac
    jq -c --arg l "$bl" 'if $l != "" then . + {level:$l} else . end' <<<"$WEBHOOK_BODY" > "$f"
  elif [ "$format" = line ]; then
    [ -n "${DEPLOYS_NOTIFY_TOKEN:-}" ] \
      || { webhook_give_up "LINE needs DEPLOYS_NOTIFY_TOKEN, the channel access token"; return 1; }
    case "$url" in
      */push) [ -n "${DEPLOYS_LINE_TO:-}" ] || { webhook_give_up "LINE push needs DEPLOYS_LINE_TO, the user or group id (or use .../broadcast)"; return 1; }
              DC_TO="$DEPLOYS_LINE_TO" jq -c '{to:env.DC_TO} + .' <<<"$WEBHOOK_BODY" > "$f" ;;
      *) printf '%s' "$WEBHOOK_BODY" > "$f" ;;
    esac
  else printf '%s' "$WEBHOOK_BODY" > "$f"; fi
  local secret_header=""
  if [ "$format" = gotify ] && [ -n "${DEPLOYS_NOTIFY_TOKEN:-}" ]; then
    case "$DEPLOYS_NOTIFY_TOKEN" in *[!A-Za-z0-9_.-]*) webhook_give_up "DEPLOYS_NOTIFY_TOKEN has characters a token cannot have"; return 1 ;; esac
    # On stdin with the URL, not as -H: the token stays out of the process list.
    secret_header="$(printf 'header = "X-Gotify-Key: %s"\n' "$DEPLOYS_NOTIFY_TOKEN")"
  fi
  if [ "$format" = line ]; then
    # A LINE token is base64: + / = too. Nothing that could end the config line.
    case "$DEPLOYS_NOTIFY_TOKEN" in *[!A-Za-z0-9_.+/=-]*) webhook_give_up "DEPLOYS_NOTIFY_TOKEN has characters a token cannot have"; return 1 ;; esac
    secret_header="$(printf 'header = "Authorization: Bearer %s"\n' "$DEPLOYS_NOTIFY_TOKEN")"
  fi
  if [ "$format" = ntfy ]; then
    extra=(-H "Title: Deploy Center")
    # The Actions header is "view, label, url" separated by , and ;: a , or ; in the label becomes a
    # space, in the URL it is percent-encoded, or the action would silently be dropped.
    # Click: a tap on the message opens the link (without it, the default tap does nothing).
    case "${WEBHOOK_LINK:-}" in https://*) extra+=(-H "Click: ${WEBHOOK_LINK}") ;; esac
    if [ -n "${WEBHOOK_LINK:-}" ]; then
      ntfy_label="${WEBHOOK_LABEL//[,;]/ }"; ntfy_url="${WEBHOOK_LINK//,/%2C}"; ntfy_url="${ntfy_url//;/%3B}"
      extra+=(-H "Actions: view, ${ntfy_label}, ${ntfy_url}")
    fi
    if [ -n "${DEPLOYS_NOTIFY_PRIORITY:-}" ]; then
      case "$DEPLOYS_NOTIFY_PRIORITY" in [1-5]|min|low|default|high|max|urgent) extra+=(-H "Priority: $DEPLOYS_NOTIFY_PRIORITY") ;;
        *) webhook_give_up "DEPLOYS_NOTIFY_PRIORITY must be 1-5 or min, low, default, high, urgent"; return 1 ;; esac
    fi
    if [ -n "${DEPLOYS_NOTIFY_TAGS:-}" ]; then
      case "$DEPLOYS_NOTIFY_TAGS" in *[!A-Za-z0-9_,-]*) webhook_give_up "DEPLOYS_NOTIFY_TAGS: letters, digits, _ and - separated by commas"; return 1 ;; esac
      extra+=(-H "Tags: $DEPLOYS_NOTIFY_TAGS")
    fi
    if [ -n "${DEPLOYS_NOTIFY_TOKEN:-}" ]; then
      case "$DEPLOYS_NOTIFY_TOKEN" in *[!A-Za-z0-9_.-]*) webhook_give_up "DEPLOYS_NOTIFY_TOKEN has characters a token cannot have"; return 1 ;; esac
      # On stdin with the URL, not as -H: the token stays out of the process list.
      secret_header="$(printf 'header = "Authorization: Bearer %s"\n' "$DEPLOYS_NOTIFY_TOKEN")"
    fi
  fi
  # An optional signature for receivers of your own (n8n, a Lambda, a Worker): HMAC-SHA256 over
  # "<timestamp>.<body>" with DEPLOYS_NOTIFY_SECRET, in X-Deploy-Center-Signature, with the time in
  # X-Deploy-Center-Timestamp (reject old ones to stop replays). The secret goes to perl through
  # the environment, never through argv; the headers go to curl on stdin, like the token.
  # Rotation without an outage: DEPLOYS_NOTIFY_SECRET_PREV (the old secret) adds the header
  # X-Deploy-Center-Signature-Previous, and DEPLOYS_NOTIFY_KEY_ID (letters, digits, . _ -) names the
  # current key in X-Deploy-Center-Key-Id. The receiver accepts either signature, then drops the old one.
  local sig_headers=""
  if [ -n "${DEPLOYS_NOTIFY_SECRET:-}" ]; then
    local ts sig sigp=""
    ts="$(date -u +%s)"
    sig="$(DC_SECRET="$DEPLOYS_NOTIFY_SECRET" DC_TS="$ts" perl -MDigest::SHA=hmac_sha256_hex -e 'local $/; my $b = <STDIN>; print hmac_sha256_hex("$ENV{DC_TS}.$b", $ENV{DC_SECRET})' < "$f")" \
      || { webhook_give_up "DEPLOYS_NOTIFY_SECRET: could not sign (perl with Digest::SHA is needed)"; return 1; }
    sig_headers="$(printf 'header = "X-Deploy-Center-Timestamp: %s"\nheader = "X-Deploy-Center-Signature: sha256=%s"' "$ts" "$sig")"
    if [ -n "${DEPLOYS_NOTIFY_SECRET_PREV:-}" ]; then
      sigp="$(DC_SECRET="$DEPLOYS_NOTIFY_SECRET_PREV" DC_TS="$ts" perl -MDigest::SHA=hmac_sha256_hex -e 'local $/; my $b = <STDIN>; print hmac_sha256_hex("$ENV{DC_TS}.$b", $ENV{DC_SECRET})' < "$f")" \
        || { webhook_give_up "DEPLOYS_NOTIFY_SECRET_PREV: could not sign"; return 1; }
      sig_headers="$sig_headers
$(printf 'header = "X-Deploy-Center-Signature-Previous: sha256=%s"' "$sigp")"
    fi
    # One id per message (the same on curl's retries) and what kind it is: a receiver can drop a message it already has.
    local did
    did="$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen 2>/dev/null || od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
    did="$(printf '%s' "$did" | tr 'A-Z' 'a-z' | tr -cd '0-9a-f-')"
    sig_headers="$sig_headers
$(printf 'header = "X-Deploy-Center-Delivery: %s"\nheader = "X-Deploy-Center-Event: %s"' "$did" "${WEBHOOK_EVENT:-summary}")"
    if [ -n "${DEPLOYS_NOTIFY_KEY_ID:-}" ]; then
      case "$DEPLOYS_NOTIFY_KEY_ID" in *[!A-Za-z0-9._-]*) webhook_give_up "DEPLOYS_NOTIFY_KEY_ID: letters, digits, . _ - only"; return 1 ;; esac
      sig_headers="$sig_headers
$(printf 'header = "X-Deploy-Center-Key-Id: %s"' "$DEPLOYS_NOTIFY_KEY_ID")"
    fi
  fi
  # curl reads the URL from its config on stdin (-K -), so the token is not in the process list.
  # Bounded: a hanging webhook must not hold a cron job or workflow until its limit. Retried up to 3 times only when
  # the message surely did not arrive: 408, 429, 5xx, or no connection. Not curl's --retry, which also sends again
  # after a timeout, when the receiver may have it already. `|| rc=$?` so a caller's set -e still reaches the rm.
  local rc=0 fail_opt=(-f) try=1 out code sent wait
  # --fail-with-body (curl 7.76, macOS ships 8.x) keeps the answer text of an error; older curl only fails.
  if curl --help all 2>/dev/null </dev/null | grep -q -- '--fail-with-body'; then fail_opt=(--fail-with-body); fi
  while :; do
    rc=0; rm -f "$f.resp"
    out="$({ printf 'url = "%s"\n' "$url"; [ -z "$secret_header" ] || printf '%s\n' "$secret_header"; [ -z "$sig_headers" ] || printf '%s\n' "$sig_headers"; } \
      | curl "${fail_opt[@]}" -g -sS -K - --connect-timeout 5 --max-time 20 -w '%{http_code} %{size_upload} %header{retry-after}' \
          -X POST -H "Content-Type: $WEBHOOK_TYPE" ${extra[@]+"${extra[@]}"} --data-binary "@$f" -o "$f.resp")" || rc=$?
    [ "$rc" != 0 ] && [ "$try" -le 3 ] || break
    code="" sent="" wait=""; read -r code sent wait <<<"$out" || true
    case "$code:$rc" in
      408:*|429:*|500:*|502:*|503:*|504:*|*:6|*:7) ;;
      *:28) [ "${sent:-1}" = 0 ] || break ;;
      *) break ;;
    esac
    # The server's Retry-After in seconds (at most 60), else 1, 2, 4.
    case "$wait" in ''|*[!0-9]*) wait=$((1 << (try - 1))) ;; esac
    [ "$wait" -le 60 ] || wait=60
    sleep "$wait"; try=$((try + 1))
  done
  # Slack ("invalid_blocks"), Discord and Teams say what is wrong in the body: the first line, short, without anything that looks like a token.
  # Feishu/Lark, DingTalk and WeCom answer 200 even when they refuse (a wrong keyword, a signature that is required,
  # a rate limit): {"code": 19024, "msg": …} or {"errcode": 310000, "errmsg": …}. Anything but 0 is a failure.
  if [ "$rc" = 0 ] && { [ "$format" = feishu ] || [ "$format" = dingtalk ] || [ "$format" = wecom ]; }; then
    jq -e '((.code // .StatusCode // .errcode // 0) | tostring) == "0"' "$f.resp" >/dev/null 2>&1 || rc=22
  fi
  if [ "$rc" != 0 ] && [ -s "$f.resp" ]; then
    echo "response: $(head -n 1 "$f.resp" | cut -c1-200 | sed -E 's/[A-Za-z0-9_-]{24,}/[masked]/g')" >&2
  fi
  rm -f "$f" "$f.resp"
  trap - INT TERM; [ -z "$old_int" ] || eval "$old_int"; [ -z "$old_term" ] || eval "$old_term"
  return "$rc"
}
