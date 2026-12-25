# shellcheck shell=bash
# lib/x-capabilities.sh — `deploys capabilities`: version, commands with their flags, and providers, for scripts and agents.
#
# Read from the help lines of deploys and the "x-command:" lines, so it cannot say more than --help does.
# Sourced by deploys; uses SELF, LIB_DIR, die_usage, json.
# x-command: capabilities | version, commands, their flags and the platforms | deploys capabilities [--json]

x_capabilities_main() {
  local providers commands version
  for _a in "$@"; do case "$_a" in --json) json=1 ;; *) die_usage "Usage: deploys capabilities [--json]" ;; esac; done
  version="$("$SELF" --version)" || return 1
  providers="$("$SELF" providers --json)" || return 1
  # One line per usage in the header of deploys; an indented "[--flag]" line below it belongs to it. Two spaces end a usage.
  commands="$({ awk 'NR > 1 && !/^#/ { exit }
      /^#     +\[/ { if (u != "") { s = $0; sub(/^# +/, "", s); sub(/  .*/, "", s); u = u " " s }; next }
      { if (u != "") print u; u = "" }
      /^#   deploys [a-z]/ { u = substr($0, 13); sub(/  .*/, "", u) }
      END { if (u != "") print u }' "$SELF"
    sed -n 's/^# x-command: [a-z0-9-]* | [^|]* | deploys \(.*\)$/\1/p' "$LIB_DIR"/x-*.sh; } | jq -Rn '
      [inputs | {name: (split(" ")[0]), flags: [scan("--[a-z][a-z0-9-]*")]}]
      | group_by(.name) | map({name: .[0].name, flags: (map(.flags) | add | unique)})')" || return 1
  if [ "${json:-0}" = 1 ]; then
    jq -n --arg v "$version" --argjson c "$commands" --argjson p "$providers" '{version: $v, commands: $c, providers: $p}'
  else
    echo "deploys $version"
    jq -r '.[] | "  \(.name) \(.flags | join(" "))"' <<<"$commands"
    echo "Platforms: $(jq -r 'map(.id) | join(", ")' <<<"$providers")"
  fi
}
