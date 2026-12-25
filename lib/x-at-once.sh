# shellcheck shell=bash
# lib/x-at-once.sh — `deploys deploy-changed --at-once <n>`: never more than n builds of this run at the same time, on all hosts
# together (a plan with one build slot, a small server for Coolify). Before each start it waits until one of the builds it
# started is over; a build that cannot be asked for 30 minutes no longer counts. Sourced by deploys; uses <p>_status, SELF.

AT_ONCE=0; AT_ONCE_RUN=()
# at_once_add <platform> <project id> <answer of the start>: remembers the build.
at_once_add() {
  [ "$AT_ONCE" -gt 0 ] || return 0
  local d; d="$(jq -r '.id // empty' <<<"$3" 2>/dev/null)" || d=""
  [ -z "$d" ] || AT_ONCE_RUN+=("$1"$'\037'"$2"$'\037'"$d"$'\037'"$(date +%s)")
}
# at_once_wait: returns when there is room for one more.
at_once_wait() {
  [ "$AT_ONCE" -gt 0 ] || return 0
  local left r p id d t ph said=""
  while :; do
    left=()
    for r in ${AT_ONCE_RUN[@]+"${AT_ONCE_RUN[@]}"}; do
      IFS=$'\037' read -r p id d t <<<"$r"
      ph="$( ("${p}_status" "$id" "$d") 2>/dev/null </dev/null | head -n 1 | cut -f2)" || ph=""
      case "$ph" in ready|failed|canceled) ;; *) if [ "$(( $(date +%s) - t ))" -lt 1800 ] || [ "$ph" = building ] || [ "$ph" = queued ]; then left+=("$r"); fi ;; esac
    done
    AT_ONCE_RUN=(${left[@]+"${left[@]}"})
    [ "${#AT_ONCE_RUN[@]}" -ge "$AT_ONCE" ] || return 0
    [ -n "$said" ] || { said=1; echo "Waiting: ${#AT_ONCE_RUN[@]} of at most $AT_ONCE builds are running." >&2; }
    sleep "${DEPLOYS_WATCH_EVERY:-10}"
  done
}
