# shellcheck shell=bash
# lib/x-env-age.sh — `deploys env-age`: environment variables not changed for a long time, as a reminder to rotate keys.
#
#   deploys env-age [<project>...] [--days 180] [--all] [--json]
#
# Asks each project (every project the platforms list, or the named ones) whose host says when a variable was last
# changed (`<p>_env_ages`, Vercel; docs/PROVIDERS.md). Names and dates only: the provider function keeps no value, and
# nothing here prints, logs or journals one. Variables the host sets itself (type "system") are left out. By default
# only those unchanged for --days (180) or more; --all lists every variable with its age. Also named, per project:
# production variables changed after the live deploy was made (they reach the site with the next deploy). Reads only.
# Sourced by deploys; uses SELF, die_usage, json, DEPLOYS_NOW (tests).
# x-command: env-age | environment variables (names only) not changed for --days, a reminder to rotate keys (reads only) | deploys env-age [<project>...] [--days 180] [--all] [--json]

# envage_from <rows: [{platform, name, since, vars:[{key, targets, type, updatedAt}]}]> <now> <days> <all 0|1>:
# {days, projects:[{project, platform, total, old, vars:[{key, targets, days}], changed?:[key]}]}, oldest variables
# first; since: when the live deploy was made (changed: production variables updated after it). Pure.
envage_from() {
  jq -c --argjson now "$2" --argjson d "$3" --arg all "$4" '
    {days: $d, projects: [ .[] | .platform as $p | .name as $n | (.since // 0) as $since
      | [ (.vars // [])[] | select($since > 0 and (.type // "") != "system" and (.key // "") != "" and (.updatedAt // 0) > $since
            and ((.targets // []) | length == 0 or index("production") != null)) | .key ] as $ch
      | [ (.vars // [])[] | select((.type // "") != "system" and (.key // "") != "")
          | {key, targets: (.targets // []), days: (if (.updatedAt // 0) > 0 then (($now - .updatedAt) / 86400 | floor) else null end)} ] as $v
      | ($v | map(select(.days != null and .days >= $d))) as $old
      | {project: $n, platform: $p, total: ($v | length), old: ($old | length),
         vars: ((if $all == "1" then $v else $old end) | sort_by([-(.days // -1), .key]))}
        + (if ($ch | length) > 0 then {changed: ($ch | unique)} else {} end)
      | select($all == "1" or .old > 0 or has("changed")) ]}' <<<"$1"
}

envage_print() {
  local n; n="$(jq '.projects | length' <<<"$1")"
  if [ "$n" = 0 ]; then echo "No environment variable is older than $2 days (values are never read here)."; return 0; fi
  jq -r 'def late: .projects[] | select(.changed) | "  \(.project) (\(.platform)): \(.changed | join(", "))";
    if ([late] | length) > 0 then "Changed since the live deploy (not on the site until the next deploy):", late else empty end,
    if ([.projects[] | select(.vars | length > 0)] | length) == 0 then empty else
    .days as $d | "Environment variables (names only) unchanged for \($d) day\(if $d == 1 then "" else "s" end) or more:",
    (.projects[] | select(.vars | length > 0) | "  \(.project) (\(.platform)): \(.old) of \(.total)",
      (.vars[] | "    \(.key)  \(if .days == null then "age unknown" else "\(.days) day\(if .days == 1 then "" else "s" end)" end)\(if (.targets | length) > 0 then "  \(.targets | join(", "))" else "" end)")) end' <<<"$1"
  [ "$(jq '[.projects[].vars[]] | length' <<<"$1")" = 0 ] || echo "Rotate a key at its source, then set the new value on the host; nothing was changed here."
}

x_env_age_main() {
  local days=180 all=0 names=() ps rows="[]" pl nm id since vars now out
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
  # A list that cannot be read, or a name that is none of the projects, is no "nothing is old".
  ps="$("$SELF" list --json 2>/dev/null | jq -c 'if type == "array" then map({platform:(.platform | ascii_downcase), name, id:(.id // .name), since:(.lastAt // 0)}) else error end' 2>/dev/null)" \
    || die "Could not read the projects (deploys list)"
  if [ "${#names[@]}" -gt 0 ]; then
    local o miss; o="$(printf '%s\n' "${names[@]}" | jq -R . | jq -sc .)"
    miss="$(jq -r --argjson o "$o" '. as $ps | $o[] | . as $q | select([$ps[] | select(.name == $q or "\(.platform):\(.name)" == $q)] | length == 0)' <<<"$ps" | paste -sd, - | sed 's/,/, /g')"
    [ -z "$miss" ] || die "No project named $miss (deploys list)"
    ps="$(jq -c --argjson o "$o" \
      'map(select(.name as $n | "\(.platform):\(.name)" as $q | $o | index($n) != null or index($q) != null))' <<<"$ps")"
  fi
  while IFS=$'\t' read -r pl nm id since; do
    [ -n "$pl" ] && [ -n "$nm" ] || continue
    if ! declare -F "${pl}_env_ages" >/dev/null; then
      [ "${#names[@]}" = 0 ] || echo "$pl:$nm: the host does not say when a variable was changed." >&2
      continue
    fi
    vars="$("${pl}_env_ages" "$id" 2>/dev/null)" || vars=""
    jq -e 'type == "array"' <<<"$vars" >/dev/null 2>&1 || { echo "Could not read the variables of $pl:$nm." >&2; continue; }
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --argjson s "${since:-0}" --argjson v "$vars" '. + [{platform:$p, name:$n, since:$s, vars:$v}]' <<<"$rows")"
  done < <(jq -r '.[] | [.platform, .name, .id, (.since // 0 | tonumber? // 0)] | @tsv' <<<"$ps")
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  out="$(envage_from "$rows" "$now" "$days" "$all")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  envage_print "$out" "$days"
}
