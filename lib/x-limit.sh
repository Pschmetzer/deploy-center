# shellcheck shell=bash
# lib/x-limit.sh — `deploys limit <project> 3/h`: at most that many production starts of a project per hour (or per day,
# 10/d). Over it, `deploy`, `deploy-changed --yes` and autoship refuse the project like a lock (lock_denied in lib/locks.sh
# asks limit_denied), unless --force "why" is given; the forced start goes to the journal with the reason as always. It
# brakes a loop of deploys (a script, a hook, a bot) before it costs build minutes. Previews and rollbacks do not count.
#
#   deploys limit <project> <n>/h|<n>/d     e.g. limit shop 3/h
#   deploys limit '*' 20/d                   one cap for all projects together (IDEEN-21-cli-b #5): a start is refused when
#                                           either its own limit or this one is used up
#   deploys limit <project> off
#   deploys limit [list] [--json]           every limit with the starts counted now
#
# The starts are counted from the journal: each production start from the terminal (deploy, deploy-changed, autoship,
# deploy-at) writes one line ("Started ...", or "Deployed in the window ..." when forced); its outcome line is not counted
# again. Pushes that the host builds by itself are not starts of Deploy Center and do not count.
# limits.json: {"shop": {"max": 3, "per": "h"}}. Sourced by deploys; uses CONFIG_DIR, journal_file, lock_name,
# atomic_write, die, die_usage, json.
# x-command: limit | at most n production starts of a project per hour or day; over it a start needs --force | deploys limit <project> <n>/h|<n>/d | <project> off | [list] [--json]

limit_file() { echo "$CONFIG_DIR/limits.json"; }
# limit_write <jq filter> [jq args]: the limits through the filter, under a lock; a damaged file is kept as .bak (as pins.json).
limit_write() {
  local f l="" rc=0 flt="$1"; shift; f="$(limit_file)"
  config_lock "$f"; l=1
  if [ -s "$f" ] && ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then
    cp "$f" "$f.bak" || { [ -z "$l" ] || file_unlock "$f"; return 1; }
    echo "$f was damaged: it is kept as $f.bak, the limits start new." >&2
  fi
  { limit_load | jq "$@" "$flt" | atomic_write "$f"; } || rc=1
  [ -z "$l" ] || file_unlock "$f"
  return "$rc"
}
limit_load() { jq -c 'if type == "object" then with_entries(select((.value.max | type) == "number" and (.value.per == "h" or .value.per == "d"))) else {} end' "$(limit_file)" 2>/dev/null || echo '{}'; }

# limit_count <project> <seconds>: the starts of that project in the journal within the last <seconds>.
limit_count() {
  local jf; jf="$(journal_all_file)"
  [ -s "$jf" ] || { echo 0; return 0; }
  jq -Rn --arg n "$1" --argjson since "$(( $(date +%s) - $2 ))" '
    [inputs | fromjson? | select(type == "object" and ($n == "*" or .name == $n))
     | select((.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0) >= $since)
     | select((.result == "other" and ((.detail // "") | tostring | test("^Started"))) or (.result == "forced" and ((.detail // "") | tostring | test("^Deployed"))))]
    | length' "$jf" 2>/dev/null || echo 0
}

# limit_denied <project>: the reason when the project has used up its limit, nothing otherwise.
limit_denied() {
  local n k l max per c
  [ -s "$(limit_file)" ] || return 0
  n="$(lock_name "$1")"
  # the project's own limit first, then the one for all projects ("*")
  for k in "$n" "*"; do
    l="$(limit_load | jq -c --arg n "$k" '.[$n] // empty')"
    [ -n "$l" ] || continue
    max="$(jq -r .max <<<"$l")"; per="$(jq -r .per <<<"$l")"
    c="$(limit_count "$k" "$([ "$per" = h ] && echo 3600 || echo 86400)")"
    [ "$c" -ge "$max" ] || continue
    if [ "$k" = "*" ]; then echo "all projects together had $c production start(s) in the last $([ "$per" = h ] && echo hour || echo day), the limit for all is $max/$per (deploys limit '*' off)"
    else echo "$n had $c production start(s) in the last $([ "$per" = h ] && echo hour || echo day), its limit is $max/$per (deploys limit $n off)"; fi
    return 0
  done
}

x_limit_main() {
  local p="${1:-list}" v="${2:-}" f; f="$(limit_file)"
  case "$p" in
    list)
      [ "$#" -le 1 ] || die_usage "Usage: deploys limit [list] [--json]"
      local rows; rows="$(limit_load | jq -r 'to_entries[] | [.key, (.value.max | tostring), .value.per] | @tsv' | while IFS=$'\t' read -r n m per; do
        printf '%s\t%s\t%s\t%s\n' "$n" "$m" "$per" "$(limit_count "$n" "$([ "$per" = h ] && echo 3600 || echo 86400)")"; done)"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$rows" | jq -cRn '[inputs | select(length > 0) | split("\t") | {project:.[0], max:(.[1] | tonumber), per:.[2], now:(.[3] | tonumber)}]'; return 0; fi
      [ -n "$rows" ] || { echo "No limit (deploys limit <project> 3/h)."; return 0; }
      printf '%s\n' "$rows" | awk -F'\t' '{ printf "  %-28s %s/%s, %s now%s\n", ($1 == "*" ? "* (all projects)" : $1), $2, $3, $4, ($4 >= $2 ? "  (closed until older starts drop out)" : "") }' ;;
    -*) die_usage "Usage: deploys limit <project> <n>/h|<n>/d | <project> off | [list] [--json]" ;;
    *)
      [ "$#" = 2 ] || die_usage "Usage: deploys limit <project> <n>/h|<n>/d | <project> off"
      [ "$p" = "*" ] || [[ "$p" =~ ^[A-Za-z0-9._-]+(:[A-Za-z0-9._-]+)?$ ]] || die_usage "\"$p\" is no project name (or '*' for all)"
      [ "$p" = "*" ] || p="$(lock_name "$p")"
      if [ "$v" = off ]; then
        limit_load | jq -e --arg p "$p" 'has($p)' >/dev/null || die "$p has no limit (deploys limit)"
        limit_write 'del(.[$p])' --arg p "$p" || die "Could not write $f"
        echo "$p has no limit any more."; return 0
      fi
      [[ "$v" =~ ^([0-9]+)/([hd])$ ]] && [ "${BASH_REMATCH[1]}" -ge 1 ] && [ "${BASH_REMATCH[1]}" -le 1000 ] || die_usage "The limit is a number of starts per hour or day: 3/h or 10/d"
      require_write "limit $p"
      limit_write '. + {($p): {max:$m, per:$per}}' --arg p "$p" --argjson m "$((10#${BASH_REMATCH[1]}))" --arg per "${BASH_REMATCH[2]}" || die "Could not write $f"
      echo "$p: at most $((10#${BASH_REMATCH[1]})) production start(s) per $([ "${BASH_REMATCH[2]}" = h ] && echo hour || echo day); over it a start needs --force \"why\"." ;;
  esac
}
