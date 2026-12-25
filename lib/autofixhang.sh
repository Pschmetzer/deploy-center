# shellcheck shell=bash
# lib/autofixhang.sh — a build that hangs: longer than 3x the median of the last green builds (at least
# 10 minutes) it is cancelled by the autofix run and handed over like a failed one. Only with the switch `autofix hang`
# (on unless turned off). Uses from deploys and lib/autofixcfg.sh: af_history, af_hang_on, af_stopped,
# af_notify, af_classify, atomic_write; from autofix_run: all, now, dry, AUTOFIX_FAILED.

af_hang_file() { echo "$CONFIG_DIR/autofix-hangs.json"; }
af_cancel() { "$SELF" cancel "$1:$2" "$3" --yes; }  # <platform> <project> <deploy id>

# Seconds a build of this project may run (history on stdin), nothing without a green build to compare.
af_hang_limit() {
  jq -r '[.[] | select((.target // "production") == "production" and (.state | IN("READY", "live", "deactivated")))
           | (.build // .took // "") | select(test("^[0-9]+s$")) | rtrimstr("s") | tonumber][:10] | sort
         | if length == 0 then empty else [3 * .[(length - 1) / 2 | floor], 600] | max end'
}

# Cancelled hangs count as failed builds: their ids join AUTOFIX_FAILED.
af_hang_rule() {
  local ids
  [ -s "$(af_hang_file)" ] || return 0
  ids="$(jq -c '[keys[] | select(test("^[A-Za-z0-9_-]+$"))]' "$(af_hang_file)" 2>/dev/null)" || return 0
  [ "$ids" = "[]" ] || case "$AUTOFIX_FAILED" in *"IN(${ids}[])"*) ;; *) AUTOFIX_FAILED="($AUTOFIX_FAILED or (.latestId | IN(${ids}[])))" ;; esac
}

af_hang_sweep() {
  local plat p did h limit start age cur err
  af_hang_on || return 0
  while IFS=$'\t' read -r plat p did; do
    [ -n "$did" ] || continue
    af_stopped "$plat" "$p" && continue
    h="$(af_history "$plat" "$p" 2>/dev/null </dev/null)" || continue
    limit="$(af_hang_limit <<<"$h" 2>/dev/null)"; [ -n "$limit" ] || continue
    # The newest production deploy must be the one that still builds (a queued one has not started).
    start="$(jq -r '[.[] | select((.target // "production") == "production")][0]
      | select(.state | IN("BUILDING", "build_in_progress")) | .at // empty' <<<"$h" 2>/dev/null)"
    [ -n "$start" ] || continue
    age=$(( ${now:?} - start )); [ "$age" -gt "$limit" ] || continue
    if [ -n "${dry:-}" ]; then echo "autofix (dry run): would cancel the build of $p, running $((age / 60)) min (limit $((limit / 60)))."; continue; fi
    err="$(af_cancel "$plat" "$p" "$did" 2>&1 >/dev/null </dev/null)" || { echo "autofix: the hanging build of $p could not be cancelled: $(tail -n 1 <<<"$err")" >&2; continue; }
    cur='{}'; [ ! -s "$(af_hang_file)" ] || cur="$(jq -c . "$(af_hang_file)" 2>/dev/null || echo '{}')"
    jq -c --arg d "$did" --argjson t "$now" --argjson a "$age" --argjson l "$limit" \
      '.[$d] = {at:$t, seconds:$a, limit:$l} | to_entries | sort_by(.value.at) | .[-50:] | from_entries' <<<"$cur" | atomic_write "$(af_hang_file)"
    af_notify "Autofix: the build of $p hung for $((age / 60)) min and was cancelled; it goes to Claude."
  done < <(jq -r '.[] | select((.platform | IN("vercel", "render")) and .phase == "building" and .latestId != null)
    | [.platform, .name, .latestId] | @tsv' <<<"${all:?}")
  af_hang_rule
}

# The class of a failure for the record: a cancelled hang is its own, else read from the log block.
af_class() {  # <payload file>
  if grep -q '^failure: hang/timeout' "$1"; then printf 'hang\tbuild hang/timeout\n'
  else sed -n '/^```$/,/^```$/p' "$1" | af_classify; fi
}

# The payload line for a cancelled hang.
af_hang_note() {  # <deploy id> <payload file>
  [ -s "$(af_hang_file)" ] || return 0
  jq -r --arg d "$1" '.[$d] // empty | "failure: hang/timeout (cancelled after \(.seconds / 60 | floor) min; green builds allow \(.limit / 60 | floor) min)"' "$(af_hang_file)" >> "$2" 2>/dev/null || true
}
