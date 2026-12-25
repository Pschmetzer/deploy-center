# shellcheck shell=bash
# lib/x-cache.sh — `deploys cache`: what the CLI keeps to be quicker, how big it is, and a way to throw it away.
#
#   deploys cache [ls] [--json]            each cache: name, size, age and the files in it
#   deploys cache clear <name>... [--yes]  remove those caches (without --yes: only says what would go)
#   deploys cache clear --all [--yes]      every cache in the list
#
# The caches are copies of what a host or GitHub said (ETags and answers of GitHub, the shared team files, the kept
# completion script, the answer files of a few extra commands): all of it is made again by the next call that needs it,
# at the price of a few calls. The list is fixed (see cache_items): no setting, no key, no history, no name list of
# yours is in it, and a name that is not in the list is refused. Sourced by deploys; uses CONFIG_DIR, die, die_usage, json.
# x-command: cache | what the CLI keeps to be quicker: size and age of each cache, and removing it | deploys cache [ls] [--json] | clear <name>...|--all [--yes]

# cache_items: "<name>|<path relative to the settings folder>", one per line.
cache_items() {
  cat <<'ITEMS'
etag|etag
team-cache|team-cache
backoff|backoff
completions|completions
cost-days|cost-days
render-names|render-names.json
actions-audit|actions-audit-cache.json
deps|deps-cache.json
dora|dora-cache.json
kev|kev-cache.json
merges|merges-cache.json
pr-size|pr-size-cache.json
prs|prs-cache
rdap|rdap-cache.json
runtimes|runtimes-cache.json
savings|savings-cache
stale-branches|stale-branches-cache.json
ITEMS
}

# cache_stat <path>: "<bytes> <files> <newest mtime>" of a file or folder; nothing when it is not there.
cache_stat() {
  local p="$1" b=0 n=0 m=0 f t
  [ -e "$p" ] || return 0
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    n=$((n + 1)); b=$((b + $(wc -c < "$f" 2>/dev/null | tr -d ' ' || echo 0)))
    t="$(mtime "$f" 2>/dev/null || echo 0)"; [ "$t" -le "$m" ] || m="$t"
  done < <(find "$p" -type f 2>/dev/null)
  echo "$b $n $m"
}

x_cache_main() {
  local act=ls all="" yes="" names="" name rel st b n m now rows="" usage="Usage: deploys cache [ls] [--json] | clear <name>...|--all [--yes]"
  case "${1:-}" in ls|clear) act="$1"; shift ;; esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --all) all=1 ;;
      --yes) yes=1 ;;
      -h|--help) echo "  $usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names="$names $1" ;;
    esac
    shift
  done
  [ "$act" = clear ] || [ -z "$names$all$yes" ] || die_usage "$usage"
  now="$(date +%s)"
  if [ "$act" = ls ]; then
    while IFS='|' read -r name rel; do
      st="$(cache_stat "$CONFIG_DIR/$rel")"; [ -n "$st" ] || continue
      read -r b n m <<<"$st"
      rows="$rows$name	$b	$n	$(( (now - m) / 86400 ))"$'\n'
    done < <(cache_items)
    if [ "${json:-0}" = 1 ]; then
      printf '%s' "$rows" | jq -R -s -c 'split("\n") | map(select(. != "") | split("\t") | {name:.[0], bytes:(.[1] | tonumber), files:(.[2] | tonumber), ageDays:(.[3] | tonumber)})'
    elif [ -z "$rows" ]; then echo "Nothing is kept: no cache yet."
    else
      printf '%s' "$rows" | awk -F'\t' 'BEGIN { printf "%-16s %10s %6s  %s\n", "CACHE", "SIZE", "FILES", "AGE" } { s += $2; printf "%-16s %10s %6s  %s\n", $1, ($2 >= 1048576 ? sprintf("%.1f MB", $2 / 1048576) : sprintf("%.1f KB", $2 / 1024)), $3, ($4 == 0 ? "today" : $4 " d") }
        END { printf "%-16s %10s\n", "all", (s >= 1048576 ? sprintf("%.1f MB", s / 1048576) : sprintf("%.1f KB", s / 1024)) }'
      echo "Remove: deploys cache clear <name>|--all --yes"
    fi
    return 0
  fi
  # clear
  [ -n "$all" ] || [ -n "$names" ] || die_usage "$usage"
  [ -z "$all" ] || names="$(cache_items | cut -d'|' -f1 | tr '\n' ' ')"
  local gone=0
  for name in $names; do
    case "$name" in *[!a-z-]*) die_usage "No cache named \"$name\" (deploys cache lists them)." ;; esac
    rel="$(cache_items | sed -n "s/^$name|//p" | head -n 1)"
    [ -n "$rel" ] || die_usage "No cache named \"$name\" (deploys cache lists them)."
    [ -e "$CONFIG_DIR/$rel" ] || continue
    if [ -n "$yes" ]; then rm -rf "${CONFIG_DIR:?}/$rel" && echo "Removed $name."; else echo "Would remove $name ($rel)."; fi
    gone=$((gone + 1))
  done
  [ "$gone" -gt 0 ] || echo "Nothing to remove."
  [ -n "$yes" ] || [ "$gone" = 0 ] || echo "Remove them: add --yes"
}
