# shellcheck shell=bash
# lib/x-gittune.sh — `deploys git-tune`: faster `git status` in big repos. A repo whose objects take more than
# "gitTuneMB" (200) MB gets core.untrackedCache=true and index.version=4 in its own config (worktrees share it). Only
# unset values are set; one with feature.manyFiles is left as it is.
#
#   deploys git-tune [--yes]   the repos that lack it; --yes sets it
#
# The weekly upkeep (lib/perfmaint.sh) does it too, so a new repo gets it within a week. index.skipHash (which
# feature.manyFiles adds) is not set: older tools cannot read such an index. core.fsmonitor is not set either: measured
# on repos of 11,000 and 21,000 files it saved about 10 ms per `git status`, for a daemon of 6 to 8 MB per worktree.
# Sourced by deploys; uses die, die_usage, perf_conf and lib/repos.sh (repos_list).
# x-command: git-tune | faster git status in big repos | deploys git-tune [--yes]

gittune_mb() { local v; v="$(! declare -F perf_conf >/dev/null || perf_conf | jq -r '.gitTuneMB // empty | floor' 2>/dev/null)"; [[ "$v" =~ ^[0-9]+$ ]] || v=200; echo "$v"; }

# The keys a repo lacks, one "<key> <value>" a line.
gittune_missing() {  # gittune_missing <repo>
  [ "$(git -C "$1" config --get feature.manyFiles 2>/dev/null)" != true ] || return 0
  git -C "$1" config --get core.untrackedCache >/dev/null 2>&1 || echo "core.untrackedCache true"
  git -C "$1" config --get index.version >/dev/null 2>&1 || echo "index.version 4"
}

# The big repos that lack something, one a line.
gittune_list() {
  local min r kb
  min=$(( $(gittune_mb) * 1024 ))
  declare -F repos_list >/dev/null || return 0
  repos_list | while IFS= read -r r; do
    kb="$(git -C "$r" count-objects -v 2>/dev/null | awk '/^size(-pack)?:/ { s += $2 } END { print s + 0 }')"
    if [ "${kb:-0}" -gt "$min" ] && [ -n "$(gittune_missing "$r")" ]; then printf '%s\n' "$r"; fi
  done
}

gittune_apply() {  # reads repos from stdin; says each, returns 1 when one could not be written
  local r k v rc=0 n=0
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    while read -r k v; do
      [ -n "$k" ] || continue
      git -C "$r" config "$k" "$v" || rc=1
    done <<<"$(gittune_missing "$r")"
    echo "  tuned: $r"; n=$((n + 1))
  done
  [ "$n" -gt 0 ] || echo "No big repo lacks the settings."
  return "$rc"
}

x_git_tune_main() {
  local yes=0
  while [ $# -gt 0 ]; do
    case "$1" in --yes) yes=1; shift ;; *) die_usage "Usage: deploys git-tune [--yes]" ;; esac
  done
  local list; list="$(gittune_list)"
  if [ "$yes" = 1 ]; then gittune_apply <<<"$list"
  elif [ -z "$list" ]; then echo "No big repo lacks the settings."
  else echo "Repos over $(gittune_mb) MB without the settings (--yes sets them):"; sed 's/^/  /' <<<"$list"; fi
}
