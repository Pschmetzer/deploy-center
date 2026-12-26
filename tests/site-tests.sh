#!/bin/bash
# The website's scripts in a real browser (tests/site/smoke.mjs): calculator, theme, copy, search, tabs, reflow at
# 320 px, and axe-core's WCAG rules when axe-core is installed (npm install axe-core). Serves site/
# on 127.0.0.1 with python3; needs node and Playwright with Chromium (skipped without them). Nothing leaves the machine.
#   bash tests/site-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
export NODE_PATH="${NODE_PATH:-$(npm root -g 2>/dev/null)}"
# Isolated after NODE_PATH: the global npm folder may come from the real ~/.npmrc.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
# The scripts the ignore-command generator writes, run in a git repo (no browser).
gen=0; if command -v node >/dev/null; then node tests/site/ignore-command.mjs || gen=1; node tests/site/badge.mjs || gen=1; node tests/site/shutdown-script.mjs || gen=1; fi
if ! command -v node >/dev/null || ! node -e "require('playwright')" >/dev/null 2>&1; then
  echo "skip site browser tests: node with Playwright is not installed"; exit "$gen"
fi
[ -f site/docs/search-index.en.json ] || python3 scripts/build-docs.py >/dev/null 2>&1 || true
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
python3 -m http.server "$port" --bind 127.0.0.1 --directory site >/dev/null 2>&1 & server=$!
trap 'kill "$server" 2>/dev/null' EXIT
for _ in 1 2 3 4 5 6 7 8 9 10; do
  python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:$port/')" 2>/dev/null && break
  python3 -c 'import time; time.sleep(0.3)'
done
node tests/site/smoke.mjs "http://127.0.0.1:$port" && [ "$gen" = 0 ]
