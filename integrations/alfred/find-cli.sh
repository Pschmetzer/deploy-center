# shellcheck shell=bash
# integrations/alfred/find-cli.sh — sourced by every deploys-*.sh here: where the deploys CLI is. One place for the search
# the scripts used to copy each (IDEEN-12 E #8): $DEPLOYS when set, else the CLI inside the app (/Applications, then
# ~/Applications), else deploys on PATH. Prints nothing when there is none; the script says so in its own way.
alfred_cli() {
  if [ -n "${DEPLOYS:-}" ]; then printf '%s\n' "$DEPLOYS"; return 0; fi
  local c
  for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -x "$c" ] && { printf '%s\n' "$c"; return 0; }
  done
  command -v deploys 2>/dev/null || true
}
