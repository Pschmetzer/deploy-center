# shellcheck shell=bash
# lib/x-config-check.sh — `deploys config-check [<dir>] [--exit-zero] [--json]`: the host config files of a project (vercel.json,
# render.yaml, netlify.toml) read for things that make every build cost more (IDEEN-NEU #185). Each finding names the
# file and the line and says what to change; nothing is rewritten. Exit 1 when there is a finding
# (--exit-zero: 0 all the same). Reads only.
#
# Rules (plain text matches, no YAML or TOML parser, so a rare layout can be missed but a finding is always a real line):
#   - a build or install command that deletes the cache (rm -rf node_modules, .next/cache, .turbo; --no-cache; npm cache clean; --force only where it skips the cache: turbo ... --force, vercel build --force)
#   - vercel.json without "ignoreCommand", netlify.toml without "ignore": every push builds, also a docs-only one
#     (examples/config/vercel-ignored-build-step.sh shows a start)
#   - render.yaml with autoDeploy: true: every push to the branch builds
#   - vercel.json "regions" with more than one region, render.yaml numInstances above 1, "memory" 3009: more for each run
# Sourced by deploys; uses die_usage.
# x-command: config-check | read vercel.json, render.yaml and netlify.toml for cost traps (a cache-deleting build, no ignored build step, autoDeploy, extra regions) with file and line | deploys config-check [<dir>] [--exit-zero] [--json]

# cc_scan <dir>: one finding per line "file<TAB>line<TAB>message" (line 0: the file as a whole).
cc_scan() {
  local d="$1" f
  f="$d/vercel.json"
  if [ -f "$f" ]; then
    grep -nE '"(build|install)Command"[[:space:]]*:.*(rm -rf[[:space:]]+[^"]*(node_modules|\.next|\.turbo|cache)|--no-cache|cache clean|turbo[^"]*--force|vercel[[:space:]]+build[^"]*--force)' "$f" 2>/dev/null \
      | while IFS=: read -r n _; do printf 'vercel.json\t%s\tthe build or install command throws the cache away: every build starts cold, so it takes longer and costs more\n' "$n"; done
    grep -q '"ignoreCommand"' "$f" 2>/dev/null || printf 'vercel.json\t0\tno "ignoreCommand": every push builds, also one that only touches docs (a start: examples/config/vercel-ignored-build-step.sh)\n'
    grep -nE '"regions"[[:space:]]*:[[:space:]]*\[[^]"]*"[^"]+"[[:space:]]*,[[:space:]]*"' "$f" 2>/dev/null \
      | while IFS=: read -r n _; do printf 'vercel.json\t%s\tmore than one function region: each one runs the function, and bills it; one region near your data is usually enough\n' "$n"; done
    grep -nE '"memory"[[:space:]]*:[[:space:]]*3009' "$f" 2>/dev/null \
      | while IFS=: read -r n _; do printf 'vercel.json\t%s\tthe largest function memory (3009 MB): check that the function needs it\n' "$n"; done
  fi
  f="$d/render.yaml"
  if [ -f "$f" ]; then
    grep -nE '(buildCommand|startCommand):.*(rm -rf[[:space:]]+[^#]*(node_modules|\.next|cache)|--no-cache|cache clean)' "$f" 2>/dev/null \
      | while IFS=: read -r n _; do printf 'render.yaml\t%s\tthe build command throws the cache away: every build starts cold\n' "$n"; done
    grep -nE '^[[:space:]]*autoDeploy:[[:space:]]*true' "$f" 2>/dev/null \
      | while IFS=: read -r n _; do printf 'render.yaml\t%s\tautoDeploy: true builds on every push to the branch; "false" (or "checksPass") builds only when you start it\n' "$n"; done
    grep -nE '^[[:space:]]*numInstances:[[:space:]]*([2-9]|[1-9][0-9]+)' "$f" 2>/dev/null \
      | while IFS=: read -r n _; do printf 'render.yaml\t%s\tmore than one instance always on: each is billed for every hour\n' "$n"; done
  fi
  f="$d/netlify.toml"
  if [ -f "$f" ]; then
    grep -nE '^[[:space:]]*command[[:space:]]*=.*(rm -rf[[:space:]]+[^#]*(node_modules|\.next|cache)|--no-cache|cache clean)' "$f" 2>/dev/null \
      | while IFS=: read -r n _; do printf 'netlify.toml\t%s\tthe build command throws the cache away: every build starts cold\n' "$n"; done
    grep -qE '^[[:space:]]*ignore[[:space:]]*=' "$f" 2>/dev/null || printf 'netlify.toml\t0\tno "ignore" in [build]: every push builds, also one that only touches docs\n'
  fi
  return 0
}

x_config_check_main() {
  local dir="." out rows usage="Usage: deploys config-check [<dir>] [--exit-zero] [--json]" seen=0 zero=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ "$seen" = 0 ] || die_usage "$usage"; dir="$1"; seen=1 ;;
    esac
    shift
  done
  [ -d "$dir" ] || die_usage "$dir is not a folder"
  if [ ! -f "$dir/vercel.json" ] && [ ! -f "$dir/render.yaml" ] && [ ! -f "$dir/netlify.toml" ]; then
    if [ "${json:-0}" = 1 ]; then echo '{"findings":[],"files":0}'; else echo "No vercel.json, render.yaml or netlify.toml in $dir."; fi
    return 0
  fi
  out="$(cc_scan "$dir")"
  rows="$(printf '%s\n' "$out" | jq -Rnc '[inputs | select(length > 0) | split("\t") | {file: .[0], line: (.[1] | tonumber), message: .[2]}]')"
  local nfiles=0 hf
  for hf in vercel.json render.yaml netlify.toml; do [ ! -f "$dir/$hf" ] || nfiles=$((nfiles + 1)); done
  if [ "${json:-0}" = 1 ]; then jq -c --argjson n "$nfiles" '{findings: ., files: $n}' <<<"$rows"
  elif [ "$(jq length <<<"$rows")" = 0 ]; then echo "No cost trap found in the host config files. (Plain text checks: not a full review.)"
  else jq -r '.[] | "\(.file)\(if .line > 0 then ":\(.line)" else "" end)  \(.message)"' <<<"$rows"; echo "Nothing was changed."; fi
  [ "$zero" = 1 ] || [ "$(jq length <<<"$rows")" = 0 ]
}
