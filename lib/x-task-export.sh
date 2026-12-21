# shellcheck shell=bash
# lib/x-task-export.sh — `deploys task-export`: turn a problem line into a task for Reminders, Things, Linear or plain text.
#
#   deploys task-export "<line>" [--to text|reminders|things|linear] [--link <https url>] [--json]
#
# Prints what to run or open; it creates nothing itself: `reminders` gives an osascript command, `things` a things:/// URL,
# `linear` a linear.app new-issue URL, `text` a Markdown checkbox. The link back (--link, https only) goes into the notes.
# Sourced by deploys; uses die, die_usage.
# x-command: task-export | a problem line as a task for Reminders, Things, Linear or text, printed only | deploys task-export "<line>" [--to text|reminders|things|linear] [--link <url>] [--json]

x_task_export_main() {
  local usage='Usage: deploys task-export "<line>" [--to text|reminders|things|linear] [--link <https url>] [--json]' line="" to=text link="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --to) case "${2:-}" in text|reminders|things|linear) to="$2" ;; *) die_usage "--to: text, reminders, things or linear" ;; esac; shift ;;
      --link) case "${2:-}" in https://*) link="$2" ;; *) die_usage "--link takes an https:// URL" ;; esac; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$line" ] || die_usage "$usage"; line="$1" ;;
    esac
    shift
  done
  [ -n "$line" ] || die_usage "$usage"
  out="$(jq -nr --arg to "$to" --arg line "$line" --arg link "$link" '
    ($line | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:200]) as $t
    | (if $link == "" then "" else "Back to it: \($link)" end) as $n
    | if $to == "things" then "things:///add?title=\($t | @uri)\(if $n == "" then "" else "&notes=\($n | @uri)" end)"
      elif $to == "linear" then "https://linear.app/new?title=\($t | @uri)\(if $n == "" then "" else "&description=\($n | @uri)" end)"
      elif $to == "reminders" then
        def q: gsub("\\\\"; "\\\\") | gsub("\""; "\\\"") | gsub("\u0027"; "\u0027\\\u0027\u0027");
        "osascript -e \u0027tell application \"Reminders\" to make new reminder with properties {name:\"\($t | q)\", body:\"\($n | q)\"}\u0027"
      else "- [ ] \($t)\(if $n == "" then "" else " (\($link))" end)" end')"
  if [ "${json:-0}" = 1 ]; then jq -cn --arg to "$to" --arg o "$out" '{target:$to, output:$o, created:false}'
  else printf '%s\n' "$out"; fi
}
