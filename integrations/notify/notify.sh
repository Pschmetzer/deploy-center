#!/bin/bash
# notify.sh — post one daily summary ("live today / waiting") to one webhook. Deploys nothing.
#
#   DEPLOYS_NOTIFY_URL=… integrations/notify/notify.sh              read through `deploys`, post
#   integrations/notify/notify.sh --dry-run [list.json|-]            print what would be posted
#   DEPLOYS_NOTIFY_URL=… integrations/notify/notify.sh list.json     post from a saved list
#
# Options may stand before or after the list: `notify.sh list.json --dry-run` is a dry run too.
#   --dry-run  --quiet-when-empty  --link <url>   (--link: a button or link line, e.g. the status page)
#   --only-changes           post the summary only when it differs from the last one posted (notify-last.json)
#   --event <event.json|->   one finished deploy instead of the daily summary, as Slack blocks, a Discord embed or a
#                            Teams Adaptive Card (other formats: the same facts as text). The event is
#                            {"project":"web","status":"live|failed|building|rolledback","platform":"vercel",
#                             "duration":125,"commit":"abc1234","url":"https://…"}; project and status are required.
#                            A live or failed event carries a rollback hint (text only: nothing is rolled back).
#   --digest [--days 7]      the digest of the journal instead (`deploys digest`: deploys, failures, the projects,
#                            the latest failures, who is on call, the savings), for a weekly post. --no-savings leaves
#                            the savings out (they ask GitHub and the platforms); --quiet-when-empty posts nothing
#                            for days without a journal line.
#   --ask <project>          ask the team to approve a production deploy (`deploys team ask`): the commit, how many
#                            approvals it has and needs, and the pull request to approve as the button. Posts
#                            nothing when the approvals are there. It deploys nothing; a person does, afterwards.
#
# Env:
#   DEPLOYS_NOTIFY_URL     where to post. A secret (Telegram's carries the bot token): it goes to
#                          curl on stdin, never on the command line.
#   DEPLOYS_NOTIFY_URLS    more targets, comma-separated (Slack and ntfy at once). One that fails does not
#                          stop the others; the exit code is 1 if any failed.
#   DEPLOYS_NOTIFY_URL_FILE a file (chmod 600) whose first line is the URL, for launchd and cron: the
#                          secret stays out of a plist or crontab.
#   DEPLOYS_NOTIFY_LINK    the same as --link.
#   DEPLOYS_NOTIFY_FAILED_DAYS how long a failed newest build is named under "Failed" (default 7 days).
#   DEPLOYS_NOTIFY_FORMAT  discord | slack | ntfy | telegram | teams | googlechat | matrix | pushover |
#                          gotify | webex | feishu (also Lark) | dingtalk | signal | bark | wecom |
#                          line (DEPLOYS_LINE_TO, DEPLOYS_NOTIFY_TOKEN) | mattermost | zulip |
#                          pagerduty (DEPLOYS_PAGERDUTY_KEY: a failed deploy opens an incident, live resolves it) |
#                          plain ({"text":…} only, for Rocket.Chat and other plain hooks) |
#                          json (one stable shape for Zapier, Make, n8n: event.schema.json) |
#                          custom (your own jq program in DEPLOYS_NOTIFY_TEMPLATE). Default: guessed from
#                          the host, anything unknown is sent Slack-style (with blocks when there is a link).
#   DEPLOYS                the CLI to call (default: deploys on PATH)
#   DEPLOYS_NOTIFY_TZ      the time zone of "today", e.g. Europe/Berlin. Default: DEPLOYS_TZ
#                          (shared with the digest), else UTC.
#   DEPLOYS_LANG           en (default) or de: the language of the message.
#   --quiet-when-empty     post nothing when no project went live, waits or failed (for cron).
#   --test                 send one test message to every target and say ok or failed for each (format and
#                          host only, never the URL); deploys is not called. With --dry-run: the bodies.
# A failed build sets ntfy's priority to high with the tag rotating_light, unless you set
# DEPLOYS_NOTIFY_PRIORITY or DEPLOYS_NOTIFY_TAGS yourself.
#
# "Today" is the day in that zone, so a deploy just after local midnight is not counted on the
# day before. Telegram: put the chat in the URL,
#   https://api.telegram.org/bot<token>/sendMessage?chat_id=<chat>
set -euo pipefail
DEPLOYS="${DEPLOYS:-deploys}"
# shellcheck source=../lib/projects.sh
. "$(dirname "$0")/../lib/projects.sh"
# shellcheck source=../lib/post.sh
. "$(dirname "$0")/../lib/post.sh"
tz="${DEPLOYS_NOTIFY_TZ:-${DEPLOYS_TZ:-UTC}}"
[[ "$tz" =~ ^[A-Za-z0-9/_+-]+$ ]] || { echo "DEPLOYS_NOTIFY_TZ / DEPLOYS_TZ must be a zone name like Europe/Berlin" >&2; exit 1; }
# An unknown zone would silently be read as UTC while the heading names it: refused when the zone folder is there to ask.
case "$tz" in *..*|/*) echo "DEPLOYS_NOTIFY_TZ / DEPLOYS_TZ must be a zone name like Europe/Berlin" >&2; exit 1 ;; esac
if [ -d /usr/share/zoneinfo ] && [ "$tz" != UTC ] && [ ! -f "/usr/share/zoneinfo/$tz" ]; then echo "DEPLOYS_NOTIFY_TZ / DEPLOYS_TZ: \"$tz\" is not a time zone known here (like Europe/Berlin)" >&2; exit 1; fi
dry=0 quiet=0 onlych=0 test=0 from="" event="" link="${DEPLOYS_NOTIFY_LINK:-}" digest=0 days=7 nosav="" ask=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --quiet-when-empty) quiet=1 ;;
    --only-changes) onlych=1 ;;
    --link) link="${2:?--link <url>}"; shift ;;
    --event) event="${2:?--event <event.json|->}"; shift ;;
    --digest) digest=1 ;;
    --ask) ask="${2:?--ask <project>}"; shift ;;
    --days) days="${2:?--days <n>}"; shift; case "$days" in *[!0-9]*|0) echo "--days takes a number of days, 1 or more" >&2; exit 1 ;; esac ;;
    --no-savings) nosav=--no-savings ;;
    --test) test=1 ;;
    -) from=- ;;
    -*) echo "Unknown option $1 (--dry-run, --quiet-when-empty, --only-changes, --link <url>, --event <file|->, --digest [--days 7] [--no-savings], --ask <project>, --test)" >&2; exit 1 ;;
    *) [ -z "$from" ] || { echo "Only one list file, got $from and $1" >&2; exit 1; }; from="$1" ;;
  esac
  shift
done
# --digest and --ask are messages of their own: refused with an event, a list or each other before anything is posted.
if [ "$digest" = 1 ] && { [ -n "$event" ] || [ -n "$from" ] || [ -n "$ask" ]; }; then
  echo "--digest reads the journal: no --event, --ask or list file with it" >&2; exit 1
fi
if [ "$test" = 1 ] && { [ "$digest" = 1 ] || [ -n "$event" ] || [ -n "$from" ] || [ -n "$ask" ]; }; then
  echo "--test sends only a test message: no --event, --digest, --ask or list file with it" >&2; exit 1
fi
if [ -n "$ask" ] && { [ -n "$event" ] || [ -n "$from" ]; }; then echo "--ask names one project: no --event and no list file with it" >&2; exit 1; fi
# The link becomes a button and an "Open:" line: https only (http only to this machine), no javascript: and no quotes or spaces.
case "$link" in
  ""|https://*|http://localhost|http://localhost[:/]*|http://127.0.0.1|http://127.0.0.1[:/]*) ;;
  *) echo "--link / DEPLOYS_NOTIFY_LINK must be an https:// address" >&2; exit 1 ;;
esac
case "$link" in *[[:space:]\"\\\<\>]*) echo "--link / DEPLOYS_NOTIFY_LINK has characters a link cannot have" >&2; exit 1 ;; esac
lang="${DEPLOYS_LANG:-en}"; case "$lang" in en|de) ;; *) echo "DEPLOYS_LANG must be en or de" >&2; exit 1 ;; esac
urls="$(webhook_urls)" || exit 1
[ "$dry" = 1 ] || [ -n "$urls" ] || { echo "Set DEPLOYS_NOTIFY_URL, DEPLOYS_NOTIFY_URLS or DEPLOYS_NOTIFY_URL_FILE (or use --dry-run)." >&2; exit 1; }
export WEBHOOK_CUT_HINT="see deploys changed"

# --test: one short message to every target, to check a new URL, token or format. deploys is not called.
# Each target is named by its format and host only (the rest of a URL can hold a token), with ok or failed.
if [ "$test" = 1 ]; then
  if [ "$lang" = de ]; then text="Deploy Center: Testnachricht (notify.sh --test). Benachrichtigungen kommen hier an. Nichts wurde deployt."
  else text="Deploy Center: test message (notify.sh --test). Notifications arrive here. Nothing was deployed."; fi
  rc=0 n=0
  [ -n "$urls" ] || urls="(no url)"
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    n=$((n + 1))
    format="$(webhook_format "$url")"
    host="$(printf '%s' "$url" | sed -E 's#^[a-zA-Z]+://##; s#[/?#].*$##; s#^.*@##')"
    webhook_body "$format" "$text" "$link" "Open" || { echo "target $n ($format, $host): failed" >&2; rc=1; continue; }
    if [ "$dry" = 1 ]; then printf 'format: %s\n%s\n' "$format" "$WEBHOOK_BODY"; continue; fi
    if webhook_send "$url" "$format"; then echo "target $n ($format, $host): ok"; else echo "target $n ($format, $host): failed" >&2; rc=1; fi
  done <<<"$urls"
  exit "$rc"
fi

# One deploy as an event: no list, no summary. The same targets, formats and checks as the summary.
if [ -n "$event" ]; then
  if [ "$event" = - ]; then evjson="$(cat)"; else evjson="$(cat "$event")" || exit 1; fi
  evstatus="$(jq -r '.status // empty' <<<"$evjson" 2>/dev/null)" || evstatus=""
  if [ "$evstatus" = failed ]; then
    export DEPLOYS_NOTIFY_PRIORITY="${DEPLOYS_NOTIFY_PRIORITY:-high}" DEPLOYS_NOTIFY_TAGS="${DEPLOYS_NOTIFY_TAGS:-rotating_light}"
  fi
  rc=0
  [ -n "$urls" ] || urls="(no url)"   # a dry run without a URL: one pass with the default format
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    format="$(webhook_format "$url")"
    webhook_event_body "$format" "$evjson" "$link" "Open" || { rc=1; continue; }
    if [ "$dry" = 1 ]; then printf 'format: %s\n%s\n' "$format" "$WEBHOOK_BODY"; continue; fi
    if webhook_send "$url" "$format"; then echo "Posted ($format)."; else rc=1; fi
  done <<<"$urls"
  exit "$rc"
fi

# The digest of the journal (`deploys digest`), as it prints it. A CLI that cannot answer posts nothing (exit 1),
# so a broken setup never looks like a quiet week.
if [ -n "$ask" ]; then
  # What a production deploy of the project still needs (`deploys team ask`), with the pull request to approve as the
  # button. An approval given there counts for the next deploy, by a person; this message starts nothing.
  aj="$("$DEPLOYS" team ask "$ask" --json </dev/null 2>/dev/null)" && jq -e '.project' >/dev/null 2>&1 <<<"$aj" \
    || { echo "deploys team ask $ask gave no answer; nothing posted." >&2; exit 1; }
  # DEPLOYS_ASK_SHA (deploys approval-wait): only for this commit. Exit 3: nothing posted, it is ready or the branch moved on.
  if [ -n "${DEPLOYS_ASK_SHA:-}" ] && [ "$(jq -r '.ready == true or .sha != env.DEPLOYS_ASK_SHA' <<<"$aj")" = true ]; then
    echo "$ask does not wait for an approval of ${DEPLOYS_ASK_SHA:0:7} any more; nothing posted."; exit 3
  fi
  if [ "$(jq -r '.ready' <<<"$aj")" = true ]; then
    echo "$ask needs no more approvals$(jq -r 'if (.have // []) | length > 0 then " (" + ([.have[].user] | join(", ")) + ")" else "" end' <<<"$aj"); nothing posted."; exit 0
  fi
  # The link is GitHub's own page: the pull request, else the commit (names checked, so no odd URL is built).
  link="$(jq -r '(.approveUrl // "") as $u | if ($u | test("^https://github\\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[0-9]+$")) then $u
    elif (.repo | test("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")) and (.sha | test("^[0-9a-f]{7,40}$")) then "https://github.com/\(.repo)/commit/\(.sha)" else "" end' <<<"$aj")"
  text="$(jq -r --arg lang "$lang" '(.prs[0].number // null) as $pr | (.have | length) as $n
    | if $lang == "de" then
        "Deploy Center: Freigabe gesucht für \(.project) (\(.platform // "?")), Commit \(.sha[0:7]) auf \(.repo) \(.branch). \($n) von \(.need) Freigabe(n), angefragt von \(.by).\n"
        + (if $pr then "Freigeben: ein zustimmendes Review auf PR #\($pr)" else "Freigeben: das Label deploy-approved-by:dein-login auf einem offenen Issue, das \(.sha[0:12]) nennt" end)
        + " (eigene Reviews zählen nicht). Deployt wird danach von einer Person, nicht von dieser Nachricht."
        + (if ((.changesRequested // []) | length) > 0 then "\nÄnderungen angefordert von " + ([.changesRequested[].user] | join(", ")) + ": erst klären, dann geht es live." else "" end)
      else
        "Deploy Center: approval wanted for \(.project) (\(.platform // "?")), commit \(.sha[0:7]) on \(.repo) \(.branch). \($n) of \(.need) approval(s), asked by \(.by).\n"
        + (if $pr then "Approve: an approving review on PR #\($pr)" else "Approve: the label deploy-approved-by:your-login on an open issue that names \(.sha[0:12])" end)
        + " (your own reviews do not count). A person deploys it afterwards, not this message."
        + (if ((.changesRequested // []) | length) > 0 then "\nChanges requested by " + ([.changesRequested[].user] | join(", ")) + ": resolve them first, then it goes live." else "" end) end' <<<"$aj")"
  btn="Approve"; [ "$lang" != de ] || btn="Freigeben"
fi
if [ "$digest" = 1 ]; then
  btn="Open"
  if [ "$quiet" = 1 ]; then
    entries="$("$DEPLOYS" digest --days "$days" --no-savings --json </dev/null 2>/dev/null | jq -r '.entries // empty' 2>/dev/null)" \
      || entries=""
    [ -n "$entries" ] || { echo "deploys digest gave no answer; nothing posted." >&2; exit 1; }
    [ "$entries" != 0 ] || { echo "Nothing in the journal for these days; nothing posted."; exit 0; }
  fi
  text="$("$DEPLOYS" digest --days "$days" ${nosav:+"$nosav"} </dev/null 2>/dev/null)" && [ -n "$text" ] \
    || { echo "deploys digest gave no answer; nothing posted." >&2; exit 1; }
  # Its lines are indented for a terminal; a chat shows them as they are.
  text="Deploy Center: $(printf '%s\n' "$text" | sed 's/^  //')"
fi
if [ "$digest" = 1 ] || [ -n "$ask" ]; then
  rc=0
  if [ -z "$urls" ]; then format="$(webhook_format "")"; webhook_body "$format" "$text" "$link" "$btn"; printf 'format: %s\n%s\n' "$format" "$WEBHOOK_BODY"; exit 0; fi
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    format="$(webhook_format "$url")"
    webhook_body "$format" "$text" "$link" "$btn" || { rc=1; continue; }
    if [ "$dry" = 1 ]; then printf 'format: %s\n%s\n' "$format" "$WEBHOOK_BODY"; continue; fi
    if webhook_send "$url" "$format"; then echo "Posted ($format)."; else rc=1; fi
  done <<<"$urls"
  exit "$rc"
fi

chg=null
if [ -z "$from" ]; then
  list="$(all_projects)"
  # What waits is what `deploys changed` says (its ignore rules, the team's list and overrides),
  # not a copy of those rules here. A saved list has no such answer: then ignored.json is used.
  chg="$(changed_projects | jq -c 'map(.name)')"
elif [ "$from" = - ]; then list="$(cat)"
else list="$(cat "$from")"
fi

# A failed newest build counts for DEPLOYS_NOTIFY_FAILED_DAYS (default 7): a project that failed a year ago and was
# never built again is not "Failed" in every summary since. Without a time (lastAt) it still counts.
fdays="${DEPLOYS_NOTIFY_FAILED_DAYS:-7}"; case "$fdays" in ''|*[!0-9]*|0) echo "DEPLOYS_NOTIFY_FAILED_DAYS must be a number of days, 1 or more" >&2; exit 1 ;; esac
res="$(echo "$list" | TZ="$tz" jq -c --argjson ign "$(ignored_names)" --argjson chg "$chg" --arg lang "$lang" --arg tz "$tz" --argjson fdays "$fdays" '
  # A name on two platforms is shown as platform:name, so "web" is one project, not two.
  def lbl($twice): if (.name as $n | $twice | index($n)) and .platform then "\(.platform):\(.name)" else .name end;
  (now | strflocaltime("%Y-%m-%d")) as $today
  | map(select(.name)) as $all
  | ($all | map(.name) | group_by(.) | map(select(length > 1) | .[0])) as $twice
  # Live today: the commit that went live (liveAt), or the last attempt when it did not fail
  # (a platform without liveAt must not count a failed attempt as live).
  | ($all | map(select(((.liveAt // (if ((.lastState // "") | ascii_downcase | test("fail|error|crash|unhealthy|degraded|abandon|reject")) or (.phase // "") == "failed" then 0 else .lastAt end) // 0)
        | if . > 0 then strflocaltime("%Y-%m-%d") else "" end) == $today)) | map(lbl($twice))) as $live
  # The newest build failed (Render: an older one may still be live).
  | ($all | map(select((((.lastState // "") | ascii_downcase | test("fail|error|crash|unhealthy|degraded|abandon|reject")) or (.phase // "") == "failed")
        and ((.lastAt // 0) as $at | ($at | type) != "number" or $at <= 0 or $at >= (now - $fdays * 86400))))
      | map(lbl($twice))) as $failed
  | ($all | map(select(.changed and ((.name as $n | $ign | index($n)) | not) and (if $chg == null then true else (.name as $n | $chg | index($n)) != null end)))
      | map(lbl($twice) + (if .pendingCommits then " (\(.pendingCommits) \(if $lang == "de" then "Commits" else "commits" end))" else "" end))) as $wait
  | (if $lang == "de" then {live: "Heute live", wait: "Wartend", fail: "Fehlgeschlagen", none: "keine"} else {live: "Live today", wait: "Waiting", fail: "Failed", none: "none"} end) as $t
  | {failed: ($failed | length), live: ($live | length), wait: ($wait | length),
     text: ([ "Deploy Center, \($today) (\($tz))",
    "\($t.live) (\($live | length)): \(if ($live | length) > 0 then $live | join(", ") else $t.none end)",
    "\($t.wait) (\($wait | length)): \(if ($wait | length) > 0 then $wait | join(", ") else $t.none end)",
    (if ($failed | length) > 0 then "\($t.fail) (\($failed | length)): \($failed | join(", "))" else empty end) ] | join("\n"))}')"
# From the data, not from the finished text: a changed wording cannot turn the priority off.
text="$(jq -r '.text' <<<"$res")"
failed_any=0; [ "$(jq '.failed' <<<"$res")" = 0 ] || failed_any=1
if [ "$quiet" = 1 ] && [ "$failed_any" = 0 ] && [ "$(jq '.live + .wait' <<<"$res")" = 0 ]; then
  echo "Nothing to report; nothing posted."; exit 0
fi
# --only-changes: the same summary as the last one posted (the date line aside) is not posted again, for a cron
# every 30 minutes. A hash of the text per target (the target as a hash of its URL, never the URL), kept in
# $DEPLOYS_CONFIG/notify-last.json; written only for a target whose post went out, so one dead webhook does not
# make the others get the same summary again.
last_file="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/notify-last.json"
hash="" last='{}'
sha() { { shasum -a 256 2>/dev/null || sha256sum; } | cut -c1-64; }
if [ "$onlych" = 1 ]; then
  hash="$(printf '%s' "$text" | sed 1d | sha)"
  last="$(cat "$last_file" 2>/dev/null)" || true; jq -e 'type == "object"' >/dev/null 2>&1 <<<"$last" || last='{}'
fi
if [ "$failed_any" = 1 ]; then
  export DEPLOYS_NOTIFY_PRIORITY="${DEPLOYS_NOTIFY_PRIORITY:-high}" DEPLOYS_NOTIFY_TAGS="${DEPLOYS_NOTIFY_TAGS:-rotating_light}"
fi

rc=0
if [ -z "$urls" ]; then   # a dry run without a URL: the format comes from DEPLOYS_NOTIFY_FORMAT or the Slack default
  format="$(webhook_format "")"
  webhook_body "$format" "$text" "$link" "Open"
  printf 'format: %s\n%s\n' "$format" "$WEBHOOK_BODY"; exit 0
fi
has="" posted="" tried=0   # the targets that have this summary; whether one got it now; how many were due
while IFS= read -r url; do
  [ -n "$url" ] || continue
  if [ -n "$hash" ]; then
    key="$(printf '%s' "$url" | sha)"
    # .hash: the one hash for all targets an older version wrote
    if [ "$(jq -r --arg k "$key" '.targets[$k] // .hash // empty' <<<"$last")" = "$hash" ]; then has="$has $key"; continue; fi
  fi
  tried=$((tried + 1))
  format="$(webhook_format "$url")"
  webhook_body "$format" "$text" "$link" "Open" || { rc=1; continue; }
  if [ "$dry" = 1 ]; then printf 'format: %s\n%s\n' "$format" "$WEBHOOK_BODY"; continue; fi
  # webhook_send and curl say why on stderr; one target failing does not stop the next.
  if webhook_send "$url" "$format"; then echo "Posted ($format)."; posted=1; [ -z "$hash" ] || has="$has $key"; else rc=1; fi
done <<<"$urls"
if [ -n "$hash" ] && [ "$tried" = 0 ]; then echo "Nothing new since the last post; nothing posted."; exit 0; fi
if [ -n "$hash" ] && [ -n "$posted" ]; then
  mkdir -p "$(dirname "$last_file")" 2>/dev/null
  jq -c --arg h "$hash" --arg has "$has" --argjson at "$(date +%s)" \
    '{targets: ((.targets // {}) + ([$has | splits(" +") | select(. != "") | {key: ., value: $h}] | from_entries)), at: $at}' \
    <<<"$last" > "$last_file.tmp" 2>/dev/null && mv "$last_file.tmp" "$last_file" || rm -f "$last_file.tmp"
fi
exit "$rc"
