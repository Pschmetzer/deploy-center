#!/bin/bash
# The bug scan installs a repo's dependencies: no install script may run then, as it would run with the home folder.
# A stand-in claude runs a real `npm install` (local packages only, no network) with the environment sc_claude gives it.
. "$(dirname "$0")/lib.sh"
command -v npm >/dev/null 2>&1 || { echo "skip: npm is not installed"; exit 0; }
export DEPLOYS_NOTIFY=0
DEPLOYS_LIB=1 . ./deploys; set +e
mkdir -p "$tmp/dep" "$tmp/bin"
echo '{"name":"dep","version":"1.0.0","scripts":{"postinstall":"echo dep >> \"$HOME/touched\""}}' > "$tmp/dep/package.json"
printf '#!/bin/bash\nprintf "%%s" "$2" > "%s/prompt"\nnpm install --offline --no-audit --no-fund >/dev/null 2>&1 || exit 1\necho %s\n' "$tmp" "'{\"result\":\"done\"}'" > "$tmp/bin/claude"
chmod +x "$tmp/bin/claude"
sc_claude_bin() { echo "$tmp/bin/claude"; }
install_app() {  # a fresh app whose own postinstall, and its dependency's, write into the home folder
  rm -rf "$tmp/app" "$HOME/touched"; mkdir -p "$tmp/app"
  echo '{"name":"app","version":"1.0.0","dependencies":{"dep":"file:../dep"},"scripts":{"postinstall":"echo root >> \"$HOME/touched\""}}' > "$tmp/app/package.json"
  echo 'ignore-scripts=false' > "$tmp/app/.npmrc"
  sc_claude "$tmp/app" "look" >/dev/null 2>&1
}
install_app
expect "outside the scan: the install scripts run (the test can see them)" "$(sort "$HOME/touched" 2>/dev/null | tr '\n' ' ')" "dep root "
SC_NO_SCRIPTS=1 install_app
expect "scan: the install ran" "$([ -d "$tmp/app/node_modules/dep" ] && echo yes)" "yes"
expect "scan: no install script touched the home folder" "$(cat "$HOME/touched" 2>/dev/null)" ""
has "scan: Claude is told why a build may miss something" "$(cat "$tmp/prompt")" "Install scripts are switched off"
[ "$fails" -eq 0 ] && echo "All scan install tests passed." || { echo "$fails failed"; exit 1; }
