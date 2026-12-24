# shellcheck shell=bash
# lib/x-besttime.sh — `deploys besttime`: the weekday and hour (UTC) when deploys went best, and when worst, and the
# next good slot that the deploy window leaves open.
#
#   deploys besttime [--days 90] [--min 5] [--next] [--json]
#
# From the journal: every start and failure is put in a slot (weekday and hour, UTC). A slot with at least --min of them
# is rated by its share of failures. The good slots (none failed) come first, the busiest of them first; the worst are
# listed to avoid. `--next` names the next date and time a good slot begins, within 15 days, skipping those that the
# deploy window (window.json, read in its own clock) closes. A hint from your own history, not a rule; the shared window
# of deploy-center.json and `deploys lock` are not read. Sourced by deploys; uses journal_file, INSIGHTS_JQ
# (lib/insights.sh), WINDOW, WINDOW_RULE, now_parts, die and die_usage.
# x-command: besttime | the weekday and hour when your deploys went best (and worst), and the next good slot the deploy window leaves open | deploys besttime [--days 90] [--min 5] [--next] [--json]

# besttime_from <now> <days> <min> [<window json or null> <window clock now "fri 08:49 2026-12-11">]: stdin is the journal.
# {days, min, samples, best:[slot…], worst:[slot…], next:{at, label, local}|null, closedSkipped, window}
# slot = {weekday:1-7 (Mon=1), hour, label, deploys, failures, failureRate}
besttime_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson min "$3" --argjson win "${4:-null}" --arg wnow "${5:-}" "$INSIGHTS_JQ"'
    def wat($day; $time; $date): '"$WINDOW_RULE"';
    ["Mon","Tue","Wed","Thu","Fri","Sat","Sun"] as $wn
    | lines($now; $days) as $l
    # a failure within 2 h after a start of the same project is that start failing, not a second deploy
    | [ [ $l[] | select(started or .result == "failed") ] | group_by([.platform, .name])[]
        | reduce (sort_by(.t)[]) as $e ({out: [], open: null};
            if $e.result != "failed" then .open = (.out | length) | .out += [{t: $e.t, f: false}]
            elif .open != null and $e.t - .out[.open].t <= 7200 then .out[.open].f = true | .open = null
            else .out += [{t: $e.t, f: true}] end)
        | .out[] | {wd: ((((.t / 86400 | floor) + 3) % 7) + 1), h: ((.t % 86400) / 3600 | floor), f} ] as $ev
    | ($ev | group_by([.wd, .h]) | map({weekday: .[0].wd, hour: .[0].h, label: ($wn[.[0].wd - 1] + " " + (.[0].h | tostring | if length < 2 then "0" + . else . end) + ":00"),
          deploys: (length), failures: (map(select(.f)) | length)}
          | . + {failureRate: ((.failures * 1000 / .deploys | round) / 10)})
      | map(select(.deploys >= $min))
      # the same slot on this Mac: clock at its next time
      | map(. + {local: (((($now / 86400 | floor) as $d0 | $d0 + ((.weekday - 1 - (($d0 + 3) % 7) + 7) % 7)) * 86400 + .hour * 3600) | strflocaltime("%a %H:%M"))})) as $slots
    | ($slots | sort_by([.failureRate, -.deploys, .weekday, .hour])) as $sorted
    | ($sorted | map(select(.failures == 0)) | .[0:5]) as $best
    | ($sorted | map(select(.failures > 0)) | sort_by([-.failureRate, -.deploys, .weekday, .hour]) | .[0:3]) as $worst
    # the window clock: its "now" against UTC now gives the offset (in quarter hours), so a slot can be read in that clock
    | (if $win == null or $wnow == "" then null
       else ($wnow | split(" ")) as $p | ((($p[2] + "T" + $p[1] + ":00Z") | fromdateiso8601) - $now) as $d
         | ((($d / 900) | round) * 900) end) as $off
    | def closed($t): if $off == null then false
        else (($t + $off + (($t | strflocaltime("%Y-%m-%dT%H:%M:%SZ") | fromdateiso8601) - $t) - (($now | strflocaltime("%Y-%m-%dT%H:%M:%SZ") | fromdateiso8601) - $now)) | {d: (strftime("%a") | ascii_downcase), h: strftime("%H:%M"), y: strftime("%Y-%m-%d")}) as $q
          | ($win | wat($q.d; $q.h; $q.y) | .denied) end;
      ($now / 86400 | floor) as $today
    | [ range(0; 15) as $o | $best[] | . as $s | ($today + $o) as $d | ($d * 86400 + $s.hour * 3600) as $at
          | select(((($d + 3) % 7) + 1) == $s.weekday and $at > $now) | {t: $at, label: $s.label} ] | sort_by(.t) as $cand
    | ($cand | map(select(closed(.t) | not))) as $open
    | {days: $days, min: $min, samples: ($ev | length), best: $best, worst: $worst,
       next: ($open[0] // null | if . == null then null else {at: (.t | todate), label: .label, local: (.t | strflocaltime("%a %H:%M"))} end),
       closedSkipped: (if $open[0] == null then ($cand | length) else ($cand | map(select(.t < $open[0].t)) | length) end),
       window: ($win != null)}'
}

besttime_print() {
  jq -r '
    def here: if .local != null and .local != .label then " (here \(.local))" else "" end;
    "Best times for a deploy (UTC), from \(.samples) starts and failures in the last \(.days) days; a slot needs \(.min) or more",
    (if (.best | length) == 0 then "  No slot has enough history without a failure yet." else "  Went best:", (.best[] | "    \(.label)\(here)  \(.deploys) deploy\(if .deploys == 1 then "" else "s" end), none failed") end),
    (if (.worst | length) > 0 then "  Failed most often:", (.worst[] | "    \(.label)\(here)  \(.failures) of \(.deploys) failed (\(.failureRate)%)") else empty end),
    (if .next then "  Next good slot: \(.next.label) (\(.next.at))\(.next | here)\(if .closedSkipped > 0 then ", \(.closedSkipped) earlier one(s) closed by the deploy window" else "" end)"
     elif (.best | length) > 0 and .closedSkipped > 0 then "  Next good slot: none in the next 15 days, the deploy window closes them all"
     else empty end),
    (if .window then "  The deploy window (window.json) is taken into account; deploys lock and the shared window are not."
     else "  No deploy window is set (window.json); deploys freeze says what is closed." end)'
}

x_besttime_main() {
  local days=90 min=5 next=0 jf now win=null wnow="" tz out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--days takes a number of days, 1 or more"; days="$2"; shift ;;
      --min) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--min takes a number, 1 or more" ;; esac; [ -n "${2//0/}" ] || die_usage "--min takes a number, 1 or more"; min="$2"; shift ;;
      --next) next=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys besttime [--days 90] [--min 5] [--next] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "${#min}" -le 6 ] || die_usage "--min: too large"
  local tz=""
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  if [ -f "$WINDOW" ]; then
    win="$(jq -c 'select(type == "object")' "$WINDOW" 2>/dev/null)" || win=""
    if [ -z "$win" ]; then echo "Warning: $WINDOW could not be read; the deploy window is left out" >&2; win=null
    else
      tz="$(jq -r '.tz // empty | select(test("^[A-Za-z0-9_+/-]+$")) | select(test("\\.\\.") | not) | select(startswith("/") | not)' <<<"$win")" || tz=""
      wnow="$(now_parts "$tz")"
    fi
  fi
  # In the window's zone, so a slot after a clock change is read with that day's offset.
  if [ -n "${tz:-}" ]; then out="$(TZ="$tz" besttime_from "$now" "$days" "$min" "$win" "$wnow" < "$jf")" || die "Could not read the journal"
  else out="$(besttime_from "$now" "$days" "$min" "$win" "$wnow" < "$jf")" || die "Could not read the journal"; fi
  if [ "$next" = 1 ] && [ "${json:-0}" != 1 ]; then
    jq -r 'if .next then "\(.next.label) (\(.next.at))" elif (.best | length) > 0 then "no good slot in the next 15 days: the deploy window closes them" else "no good slot yet: not enough history" end' <<<"$out"
  elif [ "${json:-0}" = 1 ]; then jq . <<<"$out"
  else besttime_print <<<"$out"; fi
}
