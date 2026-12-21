# shellcheck shell=bash
# lib/x-snooze.sh — `deploys snooze <project> <2d|6h|30m>`: leave a project out of `changed` and `deploy-changed` for a
# while; it comes back by itself when the time is up (`ignore` is for good). The times live in snoozed.json as
# {"<name>": <until, epoch seconds>}; a time that is over counts as nothing and is dropped at the next write.
#
#   deploys snooze <project> <duration>     duration: 30m, 6h, 2d (at most 30 days)
#   deploys snooze <project> --until <YYYY-MM-DD[THH:MM]>   until that local time (00:00 without a time)
#   deploys snooze <project> --undo         counted again now
#   deploys snooze [--list] [--json]        what is snoozed and until when
#
# Nothing is deployed. changed_json (deploys) adds the names from snooze_names to the ignored ones.
# Sourced by deploys; uses CONFIG_DIR, duration_s, file_lock, file_unlock, atomic_write, is_provider, die, die_usage, json.
# x-command: snooze | leave a project out of changed for hours or days; it comes back by itself | deploys snooze <project> <30m|6h|2d> | <project> --until <YYYY-MM-DD[THH:MM]> | <project> --undo | --list [--json]

snooze_file() { echo "$CONFIG_DIR/snoozed.json"; }
snooze_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# snooze_live: the snoozes still running as {name: until}; {} without a file or with a damaged one.
snooze_live() {
  local f now; f="$(snooze_file)"; now="$(snooze_now)"
  [ -s "$f" ] || { echo '{}'; return 0; }
  jq -c --argjson now "$now" 'if type == "object" then with_entries(select((.value | type) == "number" and .value > $now)) else {} end' "$f" 2>/dev/null || echo '{}'
}

# snooze_names <ignored list JSON>: that list plus every name snoozed right now (for changed_json).
snooze_names() {
  local base="${1:-[]}"
  jq -c --argjson s "$(snooze_live)" '(if type == "array" then . else [] end) + ($s | keys) | unique' <<<"$base" 2>/dev/null || printf '%s\n' "$base"
}

# snooze_when <epoch>: a local date and time (BSD date -r, GNU date -d @).
snooze_when() { LC_ALL=C date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null || LC_ALL=C date -d "@$1" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "$1"; }

snooze_list() {
  local live now; live="$(snooze_live)"; now="$(snooze_now)"
  if [ "${json:-0}" = 1 ]; then
    jq -c --argjson now "$now" '[to_entries[] | {name:.key, until:.value, left:(.value - $now)}] | sort_by(.until)' <<<"$live"; return 0
  fi
  if [ "$(jq 'length' <<<"$live")" = 0 ]; then echo "Nothing is snoozed."; return 0; fi
  jq -r --argjson now "$now" 'to_entries | sort_by(.value)[] | "\(.key)\t\(.value)\t\(((.value - $now) / 3600) | floor)"' <<<"$live" |
    while IFS=$'\t' read -r n u h; do
      if [ "$h" -ge 48 ]; then h="$((h / 24)) days"; elif [ "$h" -ge 1 ]; then h="$h h"; else h="under 1 h"; fi
      printf '  %-28s until %s (%s left)\n' "$n" "$(snooze_when "$u")" "$h"
    done
}

# snooze_write <name> <until|""> : sets or clears one name and drops the ones that are over, under a lock.
snooze_write() {
  local f now l="" rc=0; f="$(snooze_file)"; now="$(snooze_now)"
  config_lock "$f"; l=1
  if [ -s "$f" ] && ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then
    cp "$f" "$f.bak" || { [ -z "$l" ] || file_unlock "$f"; return 1; }
    echo "$f was damaged: it is kept as $f.bak, the snoozes start new." >&2
  fi
  { snooze_live | jq -c --arg n "$1" --arg u "$2" 'if $u == "" then del(.[$n]) else . + {($n): ($u | tonumber)} end' | atomic_write "$f"; } || rc=1
  [ -z "$l" ] || file_unlock "$f"
  return "$rc"
}

# snooze_epoch <YYYY-MM-DD[THH:MM]>: that local time as epoch seconds (00:00 without a time); nothing for no such time.
snooze_epoch() {
  local d="${1%%T*}" t="00:00" e
  case "$1" in *T*) t="${1#*T}" ;; esac
  [[ "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ && "$t" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || return 1
  e="$(LC_ALL=C date -j -f '%Y-%m-%d %H:%M:%S' "$d $t:00" '+%s' 2>/dev/null || LC_ALL=C date -d "$d $t:00" '+%s' 2>/dev/null)" || return 1
  # BSD date rolls 02-30 over into March: the time must read back the same
  [ "$(LC_ALL=C date -r "$e" '+%Y-%m-%d %H:%M' 2>/dev/null || LC_ALL=C date -d "@$e" '+%Y-%m-%d %H:%M' 2>/dev/null)" = "$d $t" ] || return 1
  echo "$e"
}

x_snooze_main() {
  local p="" dur="" undo=0 secs until bare at="" now
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --list) ;;
      --undo) undo=1 ;;
      --until) [ -n "${2:-}" ] || die_usage "--until takes a time: YYYY-MM-DD or YYYY-MM-DDTHH:MM"; at="$2"; shift ;;
      -*) die_usage "Unknown option $1. Usage: deploys snooze <project> <30m|6h|2d> | <project> --until <YYYY-MM-DD[THH:MM]> | <project> --undo | --list" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$dur" ]; then dur="$1"; else die_usage "Usage: deploys snooze <project> <30m|6h|2d>"; fi ;;
    esac
    shift
  done
  if [ -z "$p" ]; then snooze_list; return 0; fi
  if [ "$undo" = 1 ]; then
    [ -z "$dur" ] || die_usage "Usage: deploys snooze <project> --undo"
    local was=""; jq -e --arg p "$p" 'has($p)' <<<"$(snooze_live)" >/dev/null 2>&1 && was=1
    snooze_write "$p" "" || die "Could not write $(snooze_file)"
    if [ -n "$was" ]; then echo "$p is counted again"; else echo "$p was not snoozed."; fi
    return 0
  fi
  now="$(snooze_now)"
  if [ -n "$at" ]; then
    # --until <YYYY-MM-DD[THH:MM]>: a fixed end in local time instead of a length (IDEEN-23-cli-b #7)
    [ -z "$dur" ] || die_usage "Give a duration or --until, not both"
    until="$(snooze_epoch "$at")" || die_usage "\"$at\" is no time. Use YYYY-MM-DD (00:00) or YYYY-MM-DDTHH:MM, local time."
    secs=$(( until - now ))
    [ "$secs" -gt 0 ] || die_usage "\"$at\" is in the past."
  else
    [ -n "$dur" ] || die_usage "Usage: deploys snooze <project> <30m|6h|2d> | --until <YYYY-MM-DD[THH:MM]> (how long, or until when)"
    secs="$(duration_s "$dur")" || die_usage "\"$dur\" is no duration. Use 30m, 6h or 2d."
  fi
  [ "$secs" -ge 60 ] || die_usage "Snooze for a minute at least (30m, 6h, 2d)."
  [ "$secs" -le 2592000 ] || die_usage "Snooze for 30 days at most; to leave a project out for good: deploys ignore $p"
  # A typo would be snoozed silently: a name never seen in a list read is refused (as with ignore).
  bare="$p"; case "$p" in *:*) if is_provider "${p%%:*}"; then bare="${p#*:}"; fi ;; esac
  if [ -s "$CONFIG_DIR/names" ] && ! grep -qxF -- "$bare" "$CONFIG_DIR/names"; then
    die "No project or service named \"$p\" was seen yet (deploys changed reads the names)"
  fi
  # The clock read once: --until stores exactly that time, not a second later when the clock ticked in between.
  until=$(( now + secs ))
  snooze_write "$p" "$until" || die "Could not write $(snooze_file)"
  echo "$p is left out of changed and deploy-changed until $(snooze_when "$until"); back sooner: deploys snooze $p --undo"
}
