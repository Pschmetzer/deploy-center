#!/bin/bash
# statuspage-sample.sh — writes the sample status page on the website (site/demo/statuspage/) from made-up projects.
#
#   scripts/statuspage-sample.sh [folder]     # default: site/demo/statuspage
#
# It runs integrations/statuspage/statuspage.sh with a stand-in for the CLI and an invented journal: no account,
# no network, no real project. The time is fixed, so a second run writes the same files.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:-$root/site/demo/statuspage}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
now=1798196400   # 2026-12-25T11:00:00Z

# The stand-in: `list --json` and `notes`, the two things the page asks the CLI.
cat > "$tmp/deploys" <<SH
#!/bin/bash
case "\$1 \${2:-}" in
  "list --json") cat <<'JSON'
[{"name":"acme-web","platform":"vercel","liveAt":$((now - 7200)),"lastState":"READY","building":false,"changed":true,"pendingCommits":2,"lastMsg":"Checkout: keep the basket after sign-in"},
 {"name":"acme-api","platform":"render","liveAt":$((now - 93600)),"lastState":"live","building":false,"changed":false,"pendingCommits":0,"lastMsg":"Faster search results"},
 {"name":"acme-docs","platform":"netlify","liveAt":$((now - 345600)),"lastState":"ready","building":false,"changed":false,"pendingCommits":0,"lastMsg":"New guide: first steps"}]
JSON
  ;;
  "notes acme-web") printf -- '- Faster product pictures (#41)\n- Order history can be filtered (#44)\n' ;;
esac
SH
chmod +x "$tmp/deploys"

# A month of invented deploys, one of them failed. jq turns the offsets (hours ago) into times.
printf '%s\n' "2 vercel acme-web live 84" "26 render acme-api live 131" "27 render acme-api failed 52" \
  "49 vercel acme-web live 79" "96 netlify acme-docs live 38" "170 vercel acme-web live 88" \
  "241 render acme-api live 127" "390 vercel acme-web live 81" "520 netlify acme-docs live 41" |
  jq -Rc --argjson now "$now" 'split(" ") | {at: (($now - (.[0] | tonumber) * 3600) | todate), platform: .[1], name: .[2], result: .[3], seconds: (.[4] | tonumber), detail: null}' > "$tmp/journal.jsonl"

cat > "$tmp/statuspage.json" <<'JSON'
{"title":"Acme status (sample)","description":"A sample page of Deploy Center with invented projects.",
 "baseUrl":"https://deploycenter.app/demo/statuspage/","strict":true,"staleHours":876000,
 "projects":[{"name":"acme-web","label":"Website"},{"name":"acme-api","label":"API"},{"name":"acme-docs","label":"Documentation"}]}
JSON

mkdir -p "$tmp/out"
DEPLOYS="$tmp/deploys" DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_CONFIG="$tmp/config" STATUSPAGE_NOW="$now" TZ=UTC \
  "$root/integrations/statuspage/statuspage.sh" --config "$tmp/statuspage.json" --out "$tmp/out" --no-check >/dev/null
rm -f "$tmp/out/checks.jsonl"
# The website's policy allows no inline styles (check-site.py): the page's <style> becomes a file beside it.
python3 -I - "$tmp/out" <<'PY'
import re, sys
page = sys.argv[1] + "/index.html"
text = open(page, encoding="utf-8").read()
css = re.search(r"<style>(.*?)</style>", text, re.S)
text = text.replace(css.group(0), '<link rel="stylesheet" href="status.css">')
# The policy of every page of the website (scripts/build-docs.py, CSP_TEMPLATE), written as that build writes it.
csp = ("default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; "
       "connect-src 'self'; base-uri 'self'; form-action 'self'; object-src 'none'")
text = re.sub(r'<meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="[^"]*">',
              lambda _: '<meta charset="utf-8">\n<meta http-equiv="Content-Security-Policy" content="' + csp + '">\n', text)
open(sys.argv[1] + "/status.css", "w", encoding="utf-8").write(css.group(1).strip() + "\n")
open(page, "w", encoding="utf-8").write(text)
PY
rm -rf "$out"; mkdir -p "$out"; cp "$tmp/out"/* "$out"/
echo "Written: $out"
