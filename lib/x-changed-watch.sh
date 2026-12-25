# shellcheck shell=bash
# lib/x-changed-watch.sh — `deploys changed --watch [--every 5m]`: looks again and again, and says (with a notification) which
# project got new commits that are not live, and which one no longer waits (live, being built or taken out of the list). Ctrl-C ends it. It starts no deploy.
# A look that fails changes nothing: the projects it could not read are not called done.
# Sourced by deploys; uses SELF, af_notify, duration_s, die, die_usage.

# changed_news <before JSON> <now JSON>: one line per news: "+<name><TAB><commits>" or "-<name>".
changed_news() {
  jq -nr --argjson a "$1" --argjson b "$2" '
    def ix: map({key:"\(.platform):\(.name)", value:{n:(.pendingCommits // null), h:(.headSha // "")}}) | from_entries;
    ($a | ix) as $x | ($b | ix) as $y
    | ($y | to_entries[] | select($x[.key] == null or $x[.key].h != .value.h) | "+\(.key)\t\(.value.n // "?")"),
      ($x | keys[] | select($y[.] == null) | "-\(.)")'
}
changed_watch() {  # changed_watch [the filters of changed] [--every 5m]
  local every=300 args=() old="" new l n c rounds="${DEPLOYS_WATCH_ROUNDS:-0}" i=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --every) every="$(duration_s "${2:-}")" || die_usage "--every takes a time like 5m or 1h"; shift ;;
      --watch) ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  [ "$every" -ge 60 ] || [ "${DEPLOYS_TESTING:-}" = 1 ] || die_usage "--every is 1m at least (each look asks every platform and GitHub)"
  while :; do
    if new="$("$SELF" changed ${args[@]+"${args[@]}"} --json 2>/dev/null)" && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$new"; then
      if [ -z "$old" ]; then echo "$(date +%H:%M)  $(jq length <<<"$new") with commits that are not live. Looking every $((every / 60)) min; Ctrl-C ends it."
      else
        while IFS= read -r l; do
          [ -n "$l" ] || continue
          n="${l#?}"; c="${n#*$'\t'}"; n="${n%%$'\t'*}"
          if [ "${l:0:1}" = + ]; then af_notify "$(date +%H:%M)  $n: $c commit$([ "$c" = 1 ] || echo s) not live"; else echo "$(date +%H:%M)  $n: no longer waiting (live, or being built)"; fi
        done <<< "$(changed_news "$old" "$new")"
      fi
      old="$new"
    elif [ -z "$old" ]; then "$SELF" changed ${args[@]+"${args[@]}"} --json >/dev/null || die "Could not read what has changes; nothing to watch."
    fi
    i=$((i + 1)); [ "$rounds" = 0 ] || [ "$i" -lt "$rounds" ] || return 0
    sleep "$every"
  done
}
