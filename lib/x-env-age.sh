# shellcheck shell=bash
# lib/x-env-age.sh — `deploys env-age`: environment variables not changed for a long time, as a reminder to rotate keys.
#
#   deploys env-age [<project>...] [--days 180] [--all] [--json]
#
# Asks each project (every project the platforms list, or the named ones) whose host says when a variable was last
# changed (`<p>_env_ages`, Vercel; docs/PROVIDERS.md). Names and dates only: the provider function keeps no value, and
# nothing here prints, logs or journals one. Variables the host sets itself (type "system") are left out. By default
# only those unchanged for --days (180) or more; --all lists every variable with its age. Reads only.
# Sourced by deploys; uses SELF, die_usage, json, DEPLOYS_NOW (tests).
# x-command: env-age | environment variables (names only) not changed for --days, a reminder to rotate keys (reads only) | deploys env-age [<project>...] [--days 180] [--all] [--json]

# envage_from <rows: [{platform, name, vars:[{key, targets, type, updatedAt}]}]> <now> <days> <all 0|1>:
# {days, projects:[{project, platform, total, old, vars:[{key, targets, days}]}]}, oldest variables first. Pure.
envage_from() {
  jq -c --argjson now "$2" --argjson d "$3" --arg all "$4" '
    {days: $d, projects: [ .[] | .platform as $p | .name as $n
      | [ (.vars // [])[] | select((.type // "") != "system" and (.key // "") != "")
          | {key, targets: (.targets // []), days: (if (.updatedAt // 0) > 0 then (($now - .updatedAt) / 86400 | floor) else null end)} ] as $v
      | ($v | map(select(.days != null and .days >= $d))) as $old
      | {project: $n, platform: $p, total: ($v | length), old: ($old | length),
         vars: ((if $all == "1" then $v else $old end) | sort_by([-(.days // -1), .key]))}
      | select($all == "1" or .old > 0) ]}' <<<"$1"
}

envage_print() {
  local n; n="$(jq '.projects | length' <<<"$1")"
  if [ "$n" = 0 ]; then echo "No environment variable is older than $2 days (values are never read here)."; return 0; fi
  jq -r '.days as $d | "Environment variables (names only) unchanged for \($d) days or more:",
    (.projects[] | "  \(.project) (\(.platform)): \(.old) of \(.total)",
      (.vars[] | "    \(.key)  \(if .days == null then "age unknown" else "\(.days) days" end)\(if (.targets | length) > 0 then "  \(.targets | join(", "))" else "" end)"))' <<<"$1"
  echo "Rotate a key at its source, then set the new value on the host; nothing was changed here."
}

x_env_age_main() {
  local days=180 all=0 names=() ps rows="[]" pl nm id vars now out
  local usage="Usage: deploys env-age [<project>...] [--days 180] [--all] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] || die_usage "--days takes a number of days"; shift ;;
      --all) all=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) case "$1" in *[!A-Za-z0-9._:/-]*) die_usage "Not a project name: $1" ;; esac; names+=("$1") ;;
    esac
    shift
  done
  ps="$("$SELF" list --json 2>/dev/null | jq -c 'if type == "array" then map({platform:(.platform | ascii_downcase), name, id:(.id // .name)}) else [] end' 2>/dev/null)" || ps=""
  [ -n "$ps" ] || ps="[]"
  if [ "${#names[@]}" -gt 0 ]; then
    ps="$(jq -c --argjson o "$(printf '%s\n' "${names[@]}" | jq -R . | jq -sc .)" \
      'map(select(.name as $n | "\(.platform):\(.name)" as $q | $o | index($n) != null or index($q) != null))' <<<"$ps")"
  fi
  while IFS=$'\t' read -r pl nm id; do
    [ -n "$pl" ] && [ -n "$nm" ] || continue
    if ! declare -F "${pl}_env_ages" >/dev/null; then
      [ "${#names[@]}" = 0 ] || echo "$pl:$nm: the host does not say when a variable was changed." >&2
      continue
    fi
    vars="$("${pl}_env_ages" "$id" 2>/dev/null)" || vars=""
    jq -e 'type == "array"' <<<"$vars" >/dev/null 2>&1 || { echo "Could not read the variables of $pl:$nm." >&2; continue; }
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --argjson v "$vars" '. + [{platform:$p, name:$n, vars:$v}]' <<<"$rows")"
  done < <(jq -r '.[] | [.platform, .name, .id] | @tsv' <<<"$ps")
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  out="$(envage_from "$rows" "$now" "$days" "$all")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  envage_print "$out" "$days"
}
