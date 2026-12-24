# shellcheck shell=bash
# lib/x-new-errors.sh — `deploys new-errors`: after a release, only the runtime errors that were never seen before.
#
#   deploys new-errors <project> [--json]     the error kinds in the runtime log that are new since the live deploy
#
# Each error line is reduced to its shape (times, ids, addresses and numbers taken out) and remembered in
# errors-seen/<project>.json with the moment it was first seen. New = first seen at or after the last deploy of the
# journal and not known before it. The very first run only records: run it before a deploy too. Exit 1 when something
# is new. Keys are masked. Sourced by deploys; uses SELF, resolve, safe_name, journal_file, INSIGHTS_JQ,
# error_watch_errors (lib/x-error-watch.sh), af_mask, atomic_write, CONFIG_DIR, die, die_usage, json.
# x-command: new-errors | runtime errors that never appeared before the live release (exit 1 when there are) | deploys new-errors <project> [--json]

# newerr_shapes: stdin error lines, stdout [{shape, sample, n}].
newerr_shapes() {
  jq -cRs '[split("\n")[] | select(test("\\S"))
    | {sample: (gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:300]),
       shape: (ascii_downcase
         | gsub("[0-9]{4}-[0-9]{2}-[0-9]{2}[t ][0-9:.,]+(z|[+-][0-9:]+)?"; "") | gsub("\\b[0-9]{1,2}:[0-9]{2}:[0-9]{2}([.,][0-9]+)?\\b"; "")
         | gsub("https?://[^ \"]+"; "<url>") | gsub("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"; "<id>")
         | gsub("\\b(0x)?[0-9a-f]*[0-9][0-9a-f]{7,}\\b"; "<hex>") | gsub("[0-9]+"; "N") | gsub("\\s+"; " ") | sub("^ "; "") | .[0:200])}]
    | group_by(.shape) | map({shape: .[0].shape, sample: .[0].sample, n: length})'
}

# newerr_judge <shapes> <store> <now> <live epoch or 0>: {store, first, new:[…]}. A shape keeps the moment it was first seen;
# the store holds the 500 last seen.
newerr_judge() {
  jq -nc --argjson s "$1" --argjson st "$2" --argjson now "$3" --argjson live "$4" '
    (if ($st | type) == "object" then $st else {} end) as $st
    | (($st.shapes // {}) ) as $old
    | ($st.since // $now) as $since
    | (reduce $s[] as $x ($old; .[$x.shape] = {first: (.[$x.shape].first // $now), last: $now})) as $all
    | {first: ($st.since == null),
       new: (if $st.since == null or $live == 0 then [] else [$s[] | select($all[.shape].first >= $live and $live > $since) | {sample, n}] end),
       store: {since: $since, shapes: ($all | to_entries | sort_by(-.value.last) | .[0:500] | from_entries)}}'
}

x_new_errors_main() {
  local p="" log shapes file st now live res sigs
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "Usage: deploys new-errors <project> [--json]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys new-errors <project> [--json]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys new-errors <project> [--json]"
  safe_name "$p"; resolve "$p"; p="$PNAME"
  log="$("$SELF" logs "$p" 500 --runtime 2>/dev/null)" || die "Could not read the runtime log of $p (deploys logs $p --runtime)"
  shapes="$(printf '%s\n' "$log" | error_watch_errors | af_mask | newerr_shapes)" || die "Could not read the log of $p"
  now="${DEPLOYS_NOW:-}"; [ -n "$now" ] && [ "${DEPLOYS_TESTING:-}" = 1 ] || now="$(date +%s)"
  live="$(jq -Rsr --arg p "$p" "$INSIGHTS_JQ"'[split("\n")[] | fromjson? | select(type == "object" and .name == $p and started) | ts | select(. != null)] | max // 0' "$(journal_all_file)" 2>/dev/null)" || live=0
  file="$CONFIG_DIR/errors-seen/$(printf '%s' "$PLAT-$p" | tr -c 'A-Za-z0-9._-' '_').json"
  st="$(jq -c . "$file" 2>/dev/null)" || st='{}'
  [ -n "$st" ] || st='{}'
  res="$(newerr_judge "$shapes" "$st" "$now" "${live:-0}")" || die "Could not compare the errors of $p"
  mkdir -p "$CONFIG_DIR/errors-seen" && jq -c .store <<<"$res" | atomic_write "$file" || die "Cannot write $file"
  # A muted error (deploys mute-error, same commit) is not reported; its count is said.
  sigs="$(mute_error_sigs "$p" "$PLAT" "$PNAME")"
  res="$(jq -c --arg p "$p" --argjson sg "$sigs" '(.new | length) as $n | (.new |= map(select(. as $x | all($sg[]; . as $m | ($x.sample | index($m)) == null)))) | {project: $p, firstRun: .first, new: .new, muted: ($n - (.new | length))}' <<<"$res")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$res"
  else
    jq -r 'if .firstRun then "\(.project): first look, the errors of now are remembered. Run it again after the next deploy."
      elif (.new | length) == 0 then "\(.project): no error that was not there before the live deploy.\(if .muted > 0 then " (\(.muted) muted, skipped)" else "" end)"
      else "\(.project): \(.new | length) new kind(s) of error since the live deploy:", (.new[] | "  \(.n)×  \(.sample)"), (if .muted > 0 then "  (\(.muted) muted, skipped)" else empty end) end' <<<"$res"
  fi
  [ "$(jq '.new | length' <<<"$res")" = 0 ]
}
