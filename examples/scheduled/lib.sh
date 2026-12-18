# shellcheck shell=bash
# Shared by the scheduled examples: finds deploys, a report folder, and says things through `deploys notify`.
# Nothing here deletes, stops, deploys or changes a setting. Sourced, not run.
find_deploys() {
  local d
  d="$(command -v deploys 2>/dev/null)" && { echo "$d"; return 0; }
  for d in "$HOME/bin/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys" "/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -f "$d" ] && { echo "$d"; return 0; }
  done
  return 1
}
DEPLOYS_BIN_PATH="$(find_deploys)" || { echo "deploys was not found (PATH, ~/bin, the app)." >&2; exit 1; }
dc() { /bin/bash "$DEPLOYS_BIN_PATH" "$@"; }
REPORTS="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/reports"
mkdir -p "$REPORTS" 2>/dev/null || true
