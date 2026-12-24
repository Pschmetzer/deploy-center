# shellcheck shell=bash
# lib/x-since.sh — `deploys since`: what happened since you last looked, from the journal (offline, quick).
#
#   deploys since [--peek] [--json]     since the last look (the first time: the last 24 hours); then the mark moves to now
#   deploys since --hours 8 [--json]    the last 8 hours instead (the mark stays)
#
# Counts the deploys that went live, were started from a terminal without an outcome in the journal, failed, were rolled back, forced, cancelled, and the notes and acks, names the
# projects, and lists what fails right now (failing_from). `--peek` looks without moving the mark. The mark is the file
# since-mark in the config folder (epoch seconds). Nothing else is written, nothing is asked online. Sourced by deploys;
# uses CONFIG_DIR, journal_file, INSIGHTS_JQ (lib/insights.sh), failing_from (lib/x-failing.sh), atomic_write, die_usage,
# json.
# x-command: since | what happened since you last looked: deploys, failures, rollbacks, notes, what fails now (journal) | deploys since [--peek] [--hours N] [--json]

since_file() { echo "$CONFIG_DIR/since-mark"; }
since_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# since_from <from> <now>: stdin is the journal; the summary as JSON.
since_from() {
  jq -cRs --argjson from "$1" --argjson now "$2" "$INSIGHTS_JQ"'
    [ split("\n")[] | fromjson? | select(type == "object") | select(prmerge_failed | not) | . + {t: ts} | select(.t != null and .t > $from and .t <= $now)
      | select((.result == "live" and (.platform | IN("cli", "claude", "disk"))) | not) ] as $l   # a cleanup is no deploy
    | def n($r): [$l[] | select(.result == $r)] | length;
      def names($r): [$l[] | select(.result == $r) | (.name // "" | clean)] | unique;
    {from:$from, now:$now, hours:((($now - $from) / 360 | floor) / 10), lines:($l | length),
     live:n("live"), started:($l | open_starts | length), startedProjects:($l | open_starts | map(.name // "" | clean) | unique), failed:n("failed"), rollbacks:n("rollback"), forced:n("forced"), cancelled:n("cancelled"),
     notes:(n("note") + n("ack")), deployed:names("live"), failedProjects:names("failed"), rolledBack:names("rollback")}'
}

since_print() {
  jq -r '
    def when: strflocaltime("%a %H:%M");
    def list: if length > 6 then (.[0:6] | join(", ")) + " and \(length - 6) more" else join(", ") end;
    "Since \(.from | when) (\(.hours) h ago):",
    (if .lines == 0 then "  nothing happened (no deploy, failure or note in the journal)." else
      (if .live > 0 then "  \(.live) deploy(s) went live: \(.deployed | list)" else empty end),
      (if .started > 0 then "  \(.started) deploy(s) started, no outcome in the journal: \(.startedProjects | list)" else empty end),
      (if .failed > 0 then "  \(.failed) failed: \(.failedProjects | list)" else empty end),
      (if .rollbacks > 0 then "  \(.rollbacks) rollback(s): \(.rolledBack | list)" else empty end),
      (if .forced > 0 then "  \(.forced) forced into a closed window" else empty end),
      (if .cancelled > 0 then "  \(.cancelled) cancelled" else empty end),
      (if .notes > 0 then "  \(.notes) note(s) and acknowledgements (deploys timeline)" else empty end) end),
    (if (.failingNow | length) > 0 then "Fails now: \(.failingNow | list) (deploys failing)" else "Nothing fails now." end)'
}

x_since_main() {
  local peek=0 hours="" now from f jf out fail
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --peek) peek=1 ;;
      --hours) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--hours takes a number of hours, 1 or more" ;; ?????*) die_usage "--hours: 8760 at most" ;; esac; [ -n "${2//0/}" ] || die_usage "--hours takes a number of hours, 1 or more"; hours=$((10#$2)); shift ;;
      *) die_usage "Unknown option $1. Usage: deploys since [--peek] [--hours N] [--json]" ;;
    esac
    shift
  done
  now="$(since_now)"; f="$(since_file)"
  if [ -n "$hours" ]; then [ "$hours" -le 8760 ] || die_usage "--hours: 8760 at most"; from=$((now - hours * 3600)); peek=1
  else
    from=""; [ ! -s "$f" ] || from="$(tr -cd '0-9' < "$f")" || from=""
    case "$from" in ''|0) from=$((now - 86400)) ;; esac
    [ "$from" -le "$now" ] || from=$((now - 86400))   # a mark in the future (a clock that jumped) counts as none
  fi
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  out="$(since_from "$from" "$now" < "$jf")" || die "Could not read the journal"
  fail='[]'
  if declare -F failing_from >/dev/null; then fail="$(failing_from "$now" < "$jf" 2>/dev/null | jq -c '[.projects[].project]' 2>/dev/null)" || fail='[]'; fi
  out="$(jq -c --argjson f "${fail:-[]}" '. + {failingNow:$f}' <<<"$out")"
  [ "$peek" = 1 ] || printf '%s\n' "$now" | atomic_write "$f" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else since_print <<<"$out"; fi
}
