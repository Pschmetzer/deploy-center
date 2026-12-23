# shellcheck shell=bash
# lib/locks.sh — `deploys lock <project> "why"`, `deploys unlock <project>`, `deploys lock [list] [--json]`: one project is closed
# for starts until someone opens it again, with no time window (`freeze` closes every project at set times). A start of a locked
# project is refused like one inside a deploy window: only --force "why" goes ahead, and the journal says so.
# The locks are in project-locks.json in the config folder: {"<project>": {"reason", "at", "by", "until"?}}. `lock <p> "why" --for 2h`
# opens itself again after that time ("until" is the epoch second); an ended lock no longer closes anything and is shown as ended.
# Sourced by deploys; uses CONFIG_DIR, die, journal_add, atomic_write, is_provider, table.

LOCKS_FILE="${DEPLOYS_LOCKS:-$CONFIG_DIR/project-locks.json}"

# lock_name <project or platform:project>: the bare project name.
lock_name() { local n="$1"; if [ "${n#*:}" != "$n" ] && is_provider "${n%%:*}"; then n="${n#*:}"; fi; printf '%s' "$n"; }

# lock_denied <project>: the lock's text when that project is locked, nothing otherwise. A project over its own limit of
# starts (deploys limit, lib/x-limit.sh) is closed the same way, so every path that asks for a lock asks for the limit too.
lock_denied() {
  # A damaged file must not open every locked project: it closes, as a half written rules.json does.
  if [ -s "$LOCKS_FILE" ] && ! jq -e 'type == "object"' "$LOCKS_FILE" >/dev/null 2>&1; then
    echo "$LOCKS_FILE is damaged, so which projects are locked is unknown. Fix it or move it away"; return 0
  fi
  if [ ! -s "$LOCKS_FILE" ]; then ! declare -F limit_denied >/dev/null || limit_denied "$1"; return 0; fi
  jq -r --arg n "$(lock_name "$1")" 'if type == "object" and (.[$n] | type) == "object" and ((.[$n].until | type) != "number" or .[$n].until > now) then "\($n) is locked: \(.[$n].reason // "no reason")" + (if .[$n].at then " (since \(.[$n].at[0:10]))" else "" end) + (if (.[$n].until | type) == "number" then " (until \(.[$n].until | todate))" else "" end) + ". Open it with: deploys unlock \($n)" else empty end' "$LOCKS_FILE" 2>/dev/null | grep . || { ! declare -F limit_denied >/dev/null || limit_denied "$1"; }
  return 0
}

locks_main() {  # locks_main lock|unlock [args...]
  local cmd="$1"; shift
  local cur='{}' n reason by
  json_keep "$LOCKS_FILE"
  [ ! -s "$LOCKS_FILE" ] || cur="$(jq -c . "$LOCKS_FILE")"
  if [ "$cmd" = lock ] && { [ "$#" = 0 ] || [ "$1" = list ] || [ "$1" = --json ]; }; then
    if [ "${json:-0}" = 1 ] || [ "${1:-}" = --json ]; then echo "$cur"; return 0; fi
    if [ "$cur" = '{}' ]; then echo "No project is locked."; return 0; fi
    # Days since the lock was made (a lock forgotten for months shows) and, for a timed one, when it ends.
    echo "$cur" | jq -r 'to_entries[] | [.key, (.value.at // "")[0:10], (if .value.at then "\(((now - (.value.at | fromdateiso8601? // now)) / 86400) | floor) d" else "-" end), (.value.by // "-"),
        (if (.value.until | type) == "number" then (if .value.until > now then "until \(.value.until | todate)" else "ended" end) else "-" end), (.value.reason // "")] | @tsv' \
      | (printf 'PROJECT\tSINCE\tAGE\tBY\tUNTIL\tREASON\n'; cat) | table
    return 0
  fi
  n="${1:-}"; shift || true
  # An option in the place of the name (`lock --for 2h web "why"`) locked a project called --for and left web open.
  # Such a lock from before can still be opened.
  case "$n" in -*) [ "$cmd" = unlock ] && [ "$(jq -r --arg n "$n" 'has($n)' <<<"$cur")" = true ] || die_usage "Unknown option $n in the place of the project; nothing was changed. Usage: deploys lock <project> \"why\" [--for 30m|2h|1d] | deploys unlock <project> | deploys lock [list] [--json]" ;; esac
  # Spaces inside are fine (a Render service name may hold them), not at either end.
  [[ "$n" =~ ^[A-Za-z0-9._:-]([A-Za-z0-9._:\ -]{0,98}[A-Za-z0-9._:-])?$ ]] || die "Usage: deploys lock <project> \"why\" | deploys unlock <project> | deploys lock [list] [--json]"
  n="$(lock_name "$n")"
  # Before the file lock: a die while holding it left the next lock or unlock waiting 5 s, then writing without it.
  [ "$cmd" != lock ] || [ -n "$*" ] || die "Usage: deploys lock <project> \"why\" (a lock without a reason is no use to the next person)"
  # Read again under a lock: two lock or unlock calls at once must not lose one of them.
  local held=""; config_lock "$LOCKS_FILE"; held=1
  cur='{}'; [ ! -s "$LOCKS_FILE" ] || cur="$(jq -c . "$LOCKS_FILE" 2>/dev/null)" || { [ -z "$held" ] || file_unlock "$LOCKS_FILE"; die "$LOCKS_FILE could not be read (damaged JSON): fix it or move it away; nothing was changed."; }
  case "$cmd" in
    lock)
      # --for <time> (30m, 2h, 1d) at the end: the lock ends by itself.
      local lk_until="" a args=("$@") i=0
      for a in ${args[@]+"${args[@]}"}; do
        if [ "$a" = --for ]; then
          local d; d="$(duration_s "${args[$((i + 1))]:-}")" && [ "$d" -gt 0 ] || { [ -z "$held" ] || file_unlock "$LOCKS_FILE"; die "Usage: deploys lock <project> \"why\" --for 30m|2h|1d"; }
          lk_until=$(( $(date +%s) + d )); args=("${args[@]:0:$i}" "${args[@]:$((i + 2))}"); break
        fi
        i=$((i + 1))
      done
      reason="${args[*]:-}"
      [ -n "$reason" ] || die "Usage: deploys lock <project> \"why\" (a lock without a reason is no use to the next person)"
      by="${USER:-$(id -un 2>/dev/null || echo unknown)}"
      printf '%s' "$cur" | jq --arg n "$n" --arg r "$reason" --arg by "$by" --arg u "$lk_until" '. + {($n): ({reason:$r, at:(now | floor | todate), by:$by} + (if $u == "" then {} else {until:($u | tonumber)} end))}' | atomic_write "$LOCKS_FILE" \
        || { [ -z "$held" ] || file_unlock "$LOCKS_FILE"; die "Could not write $LOCKS_FILE."; }
      [ -z "$held" ] || file_unlock "$LOCKS_FILE"
      journal_add local "$n" locked "Locked: $reason" || true
      if [ -n "$lk_until" ]; then echo "$n is locked: $reason. Starts are refused for $(( (lk_until - $(date +%s) + 30) / 60 )) minutes (or until: deploys unlock $n)"
      else echo "$n is locked: $reason. Starts are refused until: deploys unlock $n"; fi ;;
    unlock)
      [ "$(printf '%s' "$cur" | jq --arg n "$n" 'has($n)')" = true ] || { [ -z "$held" ] || file_unlock "$LOCKS_FILE"; echo "$n was not locked."; return 0; }
      printf '%s' "$cur" | jq --arg n "$n" 'del(.[$n])' | atomic_write "$LOCKS_FILE" || { [ -z "$held" ] || file_unlock "$LOCKS_FILE"; die "Could not write $LOCKS_FILE."; }
      [ -z "$held" ] || file_unlock "$LOCKS_FILE"
      journal_add local "$n" unlocked "Unlocked" || true
      echo "$n is open again." ;;
  esac
  return 0
}
