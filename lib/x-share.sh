# shellcheck shell=bash
# lib/x-share.sh — `deploys share`: what is red, what waits and what is up to date as one Markdown block for a chat or a
# ticket (IDEEN-13 #5). Keys and tokens are masked (af_mask), `--demo` puts made-up names in place of the projects, so a
# screenshot or a public issue shows no real name.
#
#   deploys share [--project <p>]... [--demo] [--offline] [--copy] [--json]
#
# Red is what `deploys failing` says (the journal, offline). What waits comes from `deploys changed` (the platforms and
# GitHub); `--offline` leaves it out and says so. Reads only: nothing is sent anywhere, the text goes to stdout.
# Sourced by deploys; uses changed_json, SELF, af_mask, die, die_usage, json.
# x-command: share | what fails, what waits and what is live as one masked Markdown block for a chat or ticket (--demo: made-up names) | deploys share [--project <p>]... [--demo] [--offline] [--copy] [--json]

# clip_copy: stdin to the clipboard (pbcopy, wl-copy or xclip), also used by issue-report --copy. 1 without a tool.
clip_copy() {
  if command -v pbcopy >/dev/null 2>&1; then pbcopy
  elif command -v wl-copy >/dev/null 2>&1; then wl-copy
  elif command -v xclip >/dev/null 2>&1; then xclip -selection clipboard
  else cat >/dev/null; return 1; fi
}

# share_from <failing json> <changed json or null> <projects json list> <demo true|false> <now epoch>:
# {at, failing:[{name, sinceHours}], waiting:[{name, commits}]|null, complete}
share_from() {
  jq -nc --argjson f "$1" --argjson c "$2" --argjson only "$3" --argjson demo "$4" --argjson now "$5" '
    def keep: ($only | length) == 0 or (. as $n | $only | index($n) != null);
    ([ ($f.projects // [])[] | {name:(.name // .project // "?"), sinceHours:(.sinceHours // null)} | select(.name | keep) ]) as $red
    | (if $c == null then null else [ $c[] | {name:(.name // "?"), commits:(.pendingCommits // null)} | select(.name | keep) ] end) as $wait
    # one made-up name per real name, the same in both lists
    | ([ $red[].name, ($wait // [])[].name ] | unique) as $names
    | def alias: . as $n | if $demo then "project-\(($names | index($n)) + 1)" else $n end;
    {at:($now | strftime("%Y-%m-%d %H:%M UTC")),
     failing:($red | map(.name |= alias)),
     waiting:(if $wait == null then null else ($wait | map(.name |= alias)) end),
     complete:($c != null)}'
}

share_print() {  # stdin: share_from's JSON
  jq -r '
    def hrs: if . == null then "" elif . < 1 then " (under 1 h)" elif . < 48 then " (\(. | floor) h)" else " (\(. / 24 | floor) days)" end;
    "**Deploy status** – \(.at)",
    "",
    (if (.failing | length) == 0 then "- Red: none" else "- Red (\(.failing | length)): " + (.failing | map("`\(.name)`\(.sinceHours | hrs)") | join(", ")) end),
    (if .waiting == null then "- Waiting: \(if .waitingUnread then "could not be read" else "not read (--offline)" end)"
     elif (.waiting | length) == 0 then (if .waitingUnread then "- Waiting: could not be read" else "- Waiting: nothing, all live" end)
     else "- Waiting (\(.waiting | length)): " + (.waiting | map("`\(.name)`" + (if .commits == null then "" else " (\(.commits) commit\(if .commits == 1 then "" else "s" end))" end)) | join(", ")) + (if .waitingUnread then " (not all could be read)" else "" end) end)'
}

x_share_main() {
  local only='[]' demo=false offline=0 copy=0 f c now out text partial=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; only="$(jq -c --arg p "$2" '. + [$p]' <<<"$only")"; shift ;;
      --demo) demo=true ;;
      --offline) offline=1 ;;
      --copy) copy=1 ;;
      *) die_usage "Usage: deploys share [--project <p>]... [--demo] [--offline] [--copy] [--json]" ;;
    esac
    shift
  done
  f="$("$SELF" failing --all --json 2>/dev/null)" || true
  jq -e 'type == "object"' <<<"${f:-x}" >/dev/null 2>&1 || f='{"projects":[]}'
  c=null
  if [ "$offline" = 0 ]; then
    # changed_json fails when one project could not be read but still prints the others: they are kept.
    c="$(changed_json 2>/dev/null)" || partial=1
    jq -e 'type == "array"' <<<"${c:-x}" >/dev/null 2>&1 || c=null
  fi
  now="$(date +%s)"
  out="$(share_from "$f" "$c" "$only" "$demo" "$now")" || die "Could not build the status"
  [ "$c" != null ] || [ "$offline" = 1 ] || out="$(jq -c '. + {waitingUnread: true}' <<<"$out")"
  [ "$partial" = 0 ] || out="$(jq -c '. + {complete: false, waitingUnread: true}' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then text="$(printf '%s\n' "$out" | af_mask)"; else text="$(share_print <<<"$out" | af_mask)"; fi
  [ -n "$text" ] || die "Could not mask the status"
  printf '%s\n' "$text"
  if [ "$copy" = 1 ]; then printf '%s\n' "$text" | clip_copy && echo "(copied)" >&2 || die "No clipboard tool (pbcopy, wl-copy or xclip): copy the text above by hand."; fi
}
