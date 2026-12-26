# shellcheck shell=bash
# lib/x-profile.sh — `deploys profile`: two accounts on one machine (two Vercel teams, a private and a company Render key).
#
#   deploys profile [list] [--json]
#   deploys profile create <name>          a config folder of its own under <config>/profiles/
#   DEPLOYS_PROFILE=<name> deploys ...     every command with that profile: its hosts, keys, team, rules and history
#
# A new profile starts with the rules of the main one (deploy window, budget, limits, guard) and none of its keys. Observer
# mode of the main config holds in every profile. The vercel and gh logins belong to those tools: give the profile a token
# (`DEPLOYS_PROFILE=work deploys vercel set-key`), and set GH_CONFIG_DIR for a second GitHub account. Scheduled jobs run for
# the main config only. Sourced by deploys; uses CONFIG_DIR, DEPLOYS_BASE_CONFIG, die, die_usage, json.
# x-command: profile | a second set of accounts, keys and rules, chosen with DEPLOYS_PROFILE | deploys profile [list] [--json] | create <name>

PROFILE_COPIED="window.json budget.json rules.json project-budgets.json team-budgets.json project-locks.json guard.json limits.json overrides.json team-repos"

x_profile_main() {
  local base="${DEPLOYS_BASE_CONFIG:-$CONFIG_DIR}" n f d
  case "${1:-list}" in
    list) [ $# -le 1 ] || die_usage "Usage: deploys profile list [--json]"
      n="$(for d in "$base/profiles"/*/; do [ -d "$d" ] && basename "$d"; done | jq -Rn '[inputs]')"
      if [ "${json:-0}" = 1 ]; then jq -nc --argjson p "${n:-[]}" --arg a "${DEPLOYS_PROFILE:-}" '{active:(if $a == "" then null else $a end), profiles:$p}'; return 0; fi
      if [ "$n" = "[]" ]; then echo "No profiles: deploys profile create work"; return 0; fi
      jq -r --arg a "${DEPLOYS_PROFILE:-}" '.[] | (if . == $a then "* " else "  " end) + .' <<<"$n" ;;
    create)
      n="${2:-}"; [ $# = 2 ] && [[ "$n" =~ ^[a-z0-9][a-z0-9-]{0,30}$ ]] && [ "$n" != default ] || die_usage "Usage: deploys profile create <name> (lowercase letters, digits and dashes)"
      [ ! -e "$base/profiles/$n" ] || die "There is a profile $n already."
      ( umask 077; mkdir -p "$base/profiles/$n" ) || die "Could not make $base/profiles/$n"
      for f in $PROFILE_COPIED; do [ ! -s "$base/$f" ] || cp "$base/$f" "$base/profiles/$n/$f" || die "Could not copy $f"; done
      echo "Made. Use it: DEPLOYS_PROFILE=$n deploys providers"
      echo "It has the rules of the main config and no keys yet: DEPLOYS_PROFILE=$n deploys render set-key" ;;
    *) die_usage "Usage: deploys profile [list] [--json] | create <name>" ;;
  esac
}
