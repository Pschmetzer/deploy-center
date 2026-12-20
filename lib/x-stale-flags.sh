# shellcheck shell=bash
# lib/x-stale-flags.sh — `deploys stale-flags`: feature flags that have been on or off for so long that they can go.
#
#   deploys stale-flags [<folder>] [--days 30] [--json]
#
# Git-tracked lines that set a FEATURE_, FLAG_ or ENABLE_ name, or any name in a file called *flag* or *feature*,
# to true/false/on/off/1/0; the age is that of the line (git blame). .env files are not read for values other than
# these switches. Flags kept at a flag service are not seen.
# Sourced by deploys; uses die, die_usage, json.
# x-command: stale-flags | feature flags in a repo that have not changed for 30 days: candidates to remove | deploys stale-flags [<folder>] [--days 30] [--json]

x_stale_flags_main() {
  local usage='Usage: deploys stale-flags [<folder>] [--days 30] [--json]' dir="" days=30 now hits line file n text at name val rows="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) case "${2:-}" in ''|*[!0-9]*|???????*) die_usage "$usage" ;; esac; days="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$dir" ] || die_usage "$usage"; dir="$1" ;;
    esac
    shift
  done
  [ -n "$dir" ] || dir=.
  git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || die "$dir is not a folder with a git repository"
  now="$(date +%s)"
  local val_re='["'\'']?[[:space:]]*[:=][[:space:]]*["'\'']?(true|false|on|off|1|0)["'\'']?[[:space:]]*[,;]?[[:space:]]*$'
  hits="$( { git -C "$dir" -c core.quotePath=false grep -nIE "(FEATURE|FLAG|ENABLE)_[A-Z0-9_]+$val_re" || true
             git -C "$dir" -c core.quotePath=false grep -nIE "[A-Za-z][A-Za-z0-9_.-]+$val_re" -- ':(icase)*flag*' ':(icase)*feature*' ':(exclude).github' || true; } | sort -u)"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    file="${line%%:*}"; line="${line#*:}"; n="${line%%:*}"; text="${line#*:}"
    [[ "$text" =~ ([A-Za-z][A-Za-z0-9_.-]*)[\"\']?[[:space:]]*[:=][[:space:]]*[\"\']?(true|false|on|off|1|0)[\"\']?[[:space:]]*[,\;]?[[:space:]]*$ ]] || continue
    name="${BASH_REMATCH[1]}"; val="${BASH_REMATCH[2]}"
    at="$(git -C "$dir" blame --porcelain -L "$n,$n" -- "$file" </dev/null 2>/dev/null | awk '$1 == "committer-time" { print $2 }')" || at=""
    [ -n "$at" ] && [ "$(((now - at) / 86400))" -ge "$days" ] || continue
    rows="$rows$name"$'\t'"$val"$'\t'"$file"$'\t'"$n"$'\t'"$(((now - at) / 86400))"$'\n'
  done <<<"$hits"
  out="$(printf '%s' "$rows" | jq -Rnc --argjson d "$days" '{days: $d, flags: ([inputs | split("\t")
    | {name: .[0], value: .[1], file: .[2], line: (.[3] | tonumber), age: (.[4] | tonumber)}] | sort_by(-.age, .name))}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if .flags == [] then "No flag unchanged for \(.days) days or more." else .flags[] | "\(.name) = \(.value)  \(.age) days  \(.file):\(.line)" end' <<<"$out"
}
