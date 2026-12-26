# shellcheck shell=bash
# lib/x-sleep-session.sh — `deploys sleep-session`: "ask me tomorrow at 9".
#
#   deploys sleep-session <id> --until 09:00 | --until 2026-12-14[T07:30] | --for 30m|2h|3d
#   deploys sleep-session --wake <id>
#   deploys sleep-session [--json]                the sessions that sleep
#
# A sleeping session is left out of `deploys questions` until its time; it comes back by itself. Nothing is sent to the
# session. Kept in session-sleep.json. Sourced by deploys; uses CONFIG_DIR, atomic_write, json_keep, die, die_usage, json.
# x-command: sleep-session | put a waiting session aside until a time: it leaves `deploys questions` till then | deploys sleep-session <id> --until 09:00 | --for 2h | --wake <id> [--json]

# sleep_session_map: {id: until (epoch)} of the sessions that still sleep.
sleep_session_map() {
  local f="$CONFIG_DIR/session-sleep.json" m='{}'
  [ ! -f "$f" ] || m="$(cat "$f")"
  jq -c 'with_entries(select(.value > now))' <<<"$m" 2>/dev/null || echo '{}'
}

# sleep_session_epoch <HH:MM | YYYY-MM-DD[THH:MM]>: local time; a time of day is the next one.
sleep_session_epoch() {
  perl -MTime::Local -e '
    my $v = shift; my @n = localtime;
    if ($v =~ /^([01]\d|2[0-3]):([0-5]\d)$/) {
      my $t = timelocal(0, $2, $1, @n[3,4], $n[5] + 1900);
      if ($t <= time) { my @m = localtime(timelocal(0, 0, 12, @n[3,4], $n[5] + 1900) + 86400); $t = timelocal(0, $2, $1, @m[3,4], $m[5] + 1900) }
      print $t
    } elsif ($v =~ /^(\d{4})-(\d\d)-(\d\d)(?:T(\d\d):(\d\d))?$/) { print timelocal(0, $5 || 0, $4 || 0, $3, $2 - 1, $1) }
    else { exit 1 }' "$1" 2>/dev/null
}

x_sleep_session_main() {
  local usage="Usage: deploys sleep-session <id> --until <HH:MM|date> | --for <30m|2h|3d> | --wake <id> [--json]" id="" wake="" at="" m out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --wake) [ -n "${2:-}" ] || die_usage "$usage"; wake="$2"; shift ;;
      --until) at="$(sleep_session_epoch "${2:-}")" || die_usage "$usage"; shift ;;
      --for)
        [[ "${2:-}" =~ ^([1-9][0-9]{0,3})([mhd])$ ]] || die_usage "$usage"
        case "${BASH_REMATCH[2]}" in m) at=60 ;; h) at=3600 ;; d) at=86400 ;; esac
        at=$(( $(date +%s) + BASH_REMATCH[1] * at )); shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$id" ] && [[ "$1" =~ ^[A-Za-z0-9_-]+$ ]] || die_usage "$usage"; id="$1" ;;
    esac
    shift
  done
  m="$(sleep_session_map)"
  if [ -n "$id$wake" ]; then
    [ -n "$wake" ] || [ -n "$at" ] || die_usage "$usage"
    mkdir -p "$CONFIG_DIR"
    # A damaged file reads as empty above: never write over it, the other sleep times would be gone.
    json_keep "$CONFIG_DIR/session-sleep.json"
    jq -c --arg i "$id" --arg w "$wake" --argjson a "${at:-0}" 'del(.[$w]) | if $i != "" then .[$i] = $a else . end' <<<"$m" \
      | atomic_write "$CONFIG_DIR/session-sleep.json" || die "Could not save the sleep list."
    if [ -n "$wake" ]; then echo "Awake: $wake"; else echo "$id sleeps until $(jq -nr --argjson a "$at" '$a | strflocaltime("%Y-%m-%d %H:%M")')."; fi
    return 0
  fi
  out="$(jq -c '{sleeping: (to_entries | sort_by(.value) | map({id: .key, until: (.value | todateiso8601)}))}' <<<"$m")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.sleeping | length) == 0 then "No session sleeps." else .sleeping[] | "\(.id)  until \(.until | fromdateiso8601 | strflocaltime("%Y-%m-%d %H:%M"))" end' <<<"$out"
  fi
}
