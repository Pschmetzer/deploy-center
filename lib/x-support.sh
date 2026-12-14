# shellcheck shell=bash
# lib/x-support.sh — `deploys support` (also `deploys where --support`): a Markdown block to paste into a bug report
# (IDEEN-12 E #78). Only versions, the system, which hosts are on and whether their login works, and the config folder
# with the home folder as ~ (a folder elsewhere is not named). No user, team, project, path or key.
#
#   deploys support
#
# Asks each host that is on whether its login works (its <p>_ready), nothing else. Sourced by deploys; uses CONFIG_DIR,
# deploys_version, enabled_providers, die_usage.
# x-command: support | a block for a bug report: versions, system, which logins work; no names, paths or keys | deploys support

support_version() {  # support_version <tool> <args>: the first version number it prints, "unknown", or "not installed"
  local v
  command -v "$1" >/dev/null 2>&1 || { echo "not installed"; return 0; }
  v="$("$@" 2>/dev/null | head -n 1 | sed 's/^[^0-9]*//; s/[[:space:]].*//')"
  echo "${v:-unknown}"
}

x_support_main() {
  [ $# = 0 ] || die_usage "Usage: deploys support (or deploys where --support)"
  local os gh_ok=no cfg="(a folder of your own: DEPLOYS_CONFIG)" p
  os="$(uname -sr 2>/dev/null)"
  ! command -v sw_vers >/dev/null 2>&1 || os="macOS $(sw_vers -productVersion 2>/dev/null) ($(uname -m))"
  ! gh auth status >/dev/null 2>&1 || gh_ok=yes
  case "$CONFIG_DIR" in "$HOME"/*) cfg='~'"/${CONFIG_DIR#"$HOME"/}" ;; esac   # a literal ~, the home path stays out of the report
  printf '### Deploy Center\n\n```\n'
  printf '%-13s%s\n' version "$(deploys_version)" system "$os" bash "${BASH_VERSION%%(*}" jq "$(support_version jq --version)" \
    gh "$(support_version gh --version)" curl "$(support_version curl --version)" git "$(support_version git --version)" \
    config "$cfg" providers "$(enabled_providers | tr '\n' ' ' | sed 's/ $//')" "github login" "$gh_ok"
  for p in $(enabled_providers); do
    if ( "${p}_ready" ) >/dev/null 2>&1; then printf '%-13s%s\n' "$p login" works; else printf '%-13s%s\n' "$p login" "does not work"; fi
  done
  # Settings that change what an agent or a push may do: only whether they are set, never what they name.
  local f
  for f in mcp-policy.json deputies.json owners.json agent-builds.json; do
    if [ -s "$CONFIG_DIR/$f" ]; then printf '%-13s%s\n' "${f%.json}" set; else printf '%-13s%s\n' "${f%.json}" "not set"; fi
  done
  printf '```\n\nNo names, teams, projects or keys are in this block. Check it before you post it.\n'
}
