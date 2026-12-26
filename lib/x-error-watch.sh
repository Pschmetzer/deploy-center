# shellcheck shell=bash
# lib/x-error-watch.sh — `deploys error-watch`: after a deploy, watch the running service's log for a while and count the
# error lines that appear (IDEEN-3 #48). `deploys verify` asks the address; this reads what the code itself says.
#
#   deploys error-watch <project> [--minutes 10] [--every 60] [--max 5] [--json]
#
# Every --every seconds it reads the end of the runtime log (deploys logs <p> 200 --runtime), keeps the lines it has
# not seen before and counts those that look like errors (error, exception, panic, fatal, 5xx, Traceback; "0 errors" and
# similar do not count). Exit 1 when more than --max new error lines appeared, so a script can roll back or alert; this
# command rolls back nothing. Exit 3 when no read after the first one worked: nothing was checked. Only for platforms with runtime logs. Keys are masked (af_mask).
# Sourced by deploys; uses SELF, af_mask, die, die_usage, json.
# x-command: error-watch | after a deploy, count new error lines in the runtime log for a while (exit 1 over --max; rolls back nothing) | deploys error-watch <project> [--minutes 10] [--every 60] [--max 5] [--json]

ERROR_WATCH_RE='(^|[^a-z])(error|exception|panic|fatal|traceback|unhandled)([^a-z]|$)|" 5[0-9][0-9] |status(=|: ?)5[0-9][0-9]'
ERROR_WATCH_NOT='(^|[^0-9])0 errors?|no errors?|error[_-]?(count|rate)=0'

# error_watch_new <seen file> <log>: the lines of the log not in the seen file (which then holds them too), in order.
error_watch_new() {
  local seen="$1" line
  [ -f "$seen" ] || : > "$seen"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if ! grep -qxF -- "$line" "$seen" 2>/dev/null; then printf '%s\n' "$line"; printf '%s\n' "$line" >> "$seen"; fi
  done <<<"$2"
}

# error_watch_errors: stdin lines, stdout the ones that count as errors.
error_watch_errors() { grep -i -E -- "$ERROR_WATCH_RE" | grep -v -i -E -- "$ERROR_WATCH_NOT" || true; }

x_error_watch_main() {
  local p="" minutes=10 every=60 max=5 seen log new errs total=0 sigs="[]" skipped=0 allerrs rounds n i=0 first=1 sample="" lost=0 gaps=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --minutes) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--minutes takes a number, 1 or more" ;; esac; minutes="$2"; shift ;;
      --every) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--every takes seconds, 1 or more" ;; esac; every="$2"; shift ;;
      --max) case "${2:-}" in ''|*[!0-9]*) die_usage "--max takes a number of error lines" ;; esac; max="$2"; shift ;;
      -*) die_usage "Usage: deploys error-watch <project> [--minutes 10] [--every 60] [--max 5] [--json]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys error-watch <project> [--minutes 10] [--every 60] [--max 5] [--json]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys error-watch <project> [--minutes 10] [--every 60] [--max 5] [--json]"
  rounds=$(( minutes * 60 / every )); [ "$rounds" -ge 1 ] || rounds=1
  seen="$(mktemp)" || die "Could not make a temp file"
  # Errors muted for the live commit (deploys mute-error) are skipped and counted; an unknown commit mutes nothing.
  sigs="$( ( resolve "$p" >/dev/null 2>&1 && mute_error_sigs "$p" "$PLAT" "$PNAME" ) 2>/dev/null )" || sigs=""; [ -n "$sigs" ] || sigs="[]"
  while [ "$i" -le "$rounds" ]; do
    if log="$("$SELF" logs "$p" 200 --runtime 2>/dev/null)"; then log="$(printf '%s\n' "$log" | af_mask)" || log=""
    else
      # A log that cannot be read at the start is no all clear (a platform without runtime logs, a wrong name).
      [ "$first" = 0 ] || { rm -f "$seen"; die "Could not read the runtime log of $p (deploys logs $p --runtime)"; }
      log=""; lost=$((lost + 1))
    fi
    new="$(error_watch_new "$seen" "$log")"
    # The first read is what was there before: it only fills the seen lines.
    if [ "$first" = 1 ]; then first=0
    else
      allerrs="$(printf '%s\n' "$new" | error_watch_errors)"
      errs="$allerrs"; [ -z "$errs" ] || errs="$(printf '%s\n' "$allerrs" | mute_error_drop "$sigs")"
      [ -z "$allerrs" ] || skipped=$((skipped + $(printf '%s\n' "$allerrs" | wc -l | tr -d ' ') - $([ -z "$errs" ] && echo 0 || printf '%s\n' "$errs" | wc -l | tr -d ' ')))
      n=0; [ -z "$errs" ] || n="$(printf '%s\n' "$errs" | wc -l | tr -d ' ')"
      total=$((total + n))
      [ -n "$sample" ] || sample="$(printf '%s\n' "$errs" | head -n 1 | cut -c1-200)"
      [ "${json:-0}" = 1 ] || [ "$n" = 0 ] || echo "$(date +%H:%M:%S) $n new error line(s), $total in all${sample:+ (first: $sample)}"
    fi
    i=$((i + 1))
    [ "$i" -gt "$rounds" ] || sleep "$every"
  done
  rm -f "$seen"
  # Only the first read worked: no new line was ever looked at, which is no all clear.
  [ "$lost" -lt "$rounds" ] || { echo "Could not read the runtime log of $p after the first read ($lost of $lost reads failed): nothing was checked." >&2; return 3; }
  [ "$lost" = 0 ] || gaps=" $lost of $rounds reads failed, so lines may be missing."
  [ "$skipped" = 0 ] || gaps="$gaps $skipped muted line(s) skipped."
  if [ "${json:-0}" = 1 ]; then
    jq -nc --argjson lost "$lost" --arg p "$p" --argjson m "$minutes" --argjson t "$total" --argjson max "$max" --argjson sk "$skipped" --arg s "$sample" '{project:$p, minutes:$m, errors:$t, max:$max, over:($t > $max), muted:$sk, failedReads:$lost, first:(if $s == "" then null else $s end)}'
  else
    echo "$p: $total new error line(s) in $minutes min$( [ "$total" -gt "$max" ] && echo ", more than $max: look at deploys logs $p --runtime, roll back with deploys rollback $p" || echo " (at most $max)").$gaps"
  fi
  [ "$total" -le "$max" ]
}
