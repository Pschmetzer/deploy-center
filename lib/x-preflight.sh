# shellcheck shell=bash
# lib/x-preflight.sh — `deploys preflight [<dir>] [--yes] [--timeout 600]`: the project's own build on this computer,
# before the paid build on the host (IDEEN-NEU #204). An error the compiler finds here costs seconds, not a build minute.
#
# The command is the one the project already names: "buildCommand" of vercel.json, else the "build" script of
# package.json (npm run build). Without --yes it only says what it would run, in which folder; with --yes it runs it
# (output as it comes, a --timeout in seconds, exit code kept). It starts no deploy and calls no host. The command is
# the project's own: run it only in a project you trust. Sourced by deploys; uses die, die_usage.
# x-command: preflight | run the project's own build command locally before the paid build (only with --yes; says what it would run without) | deploys preflight [<dir>] [--yes] [--timeout 600]

pf_command() {  # <dir>: the build command, or nothing
  local d="$1" c=""
  if [ -f "$d/vercel.json" ]; then c="$(jq -r '.buildCommand // empty | select(type == "string")' "$d/vercel.json" 2>/dev/null)"; fi
  if [ -z "$c" ] && [ -f "$d/package.json" ]; then
    jq -e '.scripts.build | type == "string"' "$d/package.json" >/dev/null 2>&1 && c="npm run build"
  fi
  printf '%s' "$c"
}

x_preflight_main() {
  local dir="." yes=0 to=600 c seen=0 start rc usage="Usage: deploys preflight [<dir>] [--yes] [--timeout 600]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      --timeout) [[ "${2:-}" =~ ^[1-9][0-9]{0,4}$ ]] || die_usage "--timeout takes seconds, 1 to 99999"; to="$2"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ "$seen" = 0 ] || die_usage "$usage"; dir="$1"; seen=1 ;;
    esac
    shift
  done
  [ -d "$dir" ] || die_usage "$dir is not a folder"
  c="$(pf_command "$dir")"
  [ -n "$c" ] || die "No build command in $dir: no \"buildCommand\" in vercel.json and no \"build\" script in package.json."
  if [ "$yes" != 1 ]; then
    echo "Would run in $dir: $c"
    echo "It builds on this computer only and starts no deploy. Do it: deploys preflight $dir --yes"
    return 0
  fi
  echo "Preflight in $dir: $c"
  start="$(date +%s)"
  # Vercel finds programs of the project's node_modules/.bin (next, tsc ...); a bare bash -c does not.
  local abs; abs="$(CDPATH= cd "$dir" && pwd)"
  rc=0; ( cd "$dir" && PATH="$abs/node_modules/.bin:$PATH" with_timeout "$to" bash -c "$c" ) || rc=$?
  if [ "$rc" = 0 ]; then echo "Preflight passed in $(( $(date +%s) - start )) s: the paid build has a better chance now."
  elif [ "$rc" = 124 ]; then echo "Preflight stopped after $to s."
  elif [ "$rc" = 127 ]; then echo "Preflight: command not found (exit 127). Run npm install in $dir first; this is not a build error."
  else echo "Preflight failed (exit $rc) after $(( $(date +%s) - start )) s: fix this before you pay for a build."; fi
  return "$rc"
}
