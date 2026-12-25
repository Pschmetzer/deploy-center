#!/bin/bash
# build-status-demo.sh — the sample status page of the website (site/status-demo/ and site/de/status-demo/):
# integrations/statuspage/statuspage.sh run over made-up projects, a stand-in `deploys` and a fixed time, so the
# same commit gives the same files. The output is committed. Run it again after a change to the status page.
#
#   scripts/build-status-demo.sh [site folder]     default: site/
set -euo pipefail
export LC_ALL=C.UTF-8 TZ=UTC
cd "$(dirname "$0")/.."
site="${1:-site}"
command -v jq >/dev/null 2>&1 || { echo "jq is missing" >&2; exit 1; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
now=1798200000   # 2026-12-25 12:00 UTC

cat > "$tmp/deploys" <<'CLI'
#!/bin/bash
case "$1 ${2:-}" in
  "list --json") cat "$DEMO/list.json" ;;
  "notes vercel:acme-shop") cat "$DEMO/notes.json" ;;
  *) exit 1 ;;
esac
CLI
chmod +x "$tmp/deploys"
# The journal of the last weeks: mostly live, one failed deploy that the next one fixed.
jq -nc --argjson now "$now" '
  [["acme-shop","vercel",2,"live",94],["acme-api","render",26,"live",211],["acme-shop","vercel",50,"live",88],
   ["acme-api","render",98,"failed",64],["acme-api","render",97,"live",205],["acme-docs","netlify",120,"live",41],
   ["acme-shop","vercel",170,"live",91],["acme-docs","netlify",300,"live",39],["acme-shop","vercel",460,"live",97]]
  | reverse | .[] | {at: (($now - .[2] * 3600) | todate), name: .[0], platform: .[1], result: .[3], seconds: .[4]}' > "$tmp/journal.jsonl"

for lang in en de; do
  if [ "$lang" = de ]; then dir="$site/de/status-demo"; title="Acme: Beispiel-Statusseite"; text="Ein Beispiel mit erfundenen Projekten: so sieht die Statusseite von Deploy Center aus."
  else dir="$site/status-demo"; title="Acme: sample status page"; text="A sample with made-up projects: this is what the status page of Deploy Center looks like."; fi
  jq -n --argjson now "$now" --arg l "$lang" 'def t($en; $de): if $l == "de" then $de else $en end; [
    {name:"acme-shop", platform:"vercel", liveAt:($now - 7200), changed:true, pendingCommits:2, lastState:"READY",
     lastMsg:t("New checkout page"; "Neue Kasse")},
    {name:"acme-api", platform:"render", liveAt:($now - 93600), changed:false, lastState:"live",
     lastMsg:t("Rate limits for the search"; "Grenzen für die Suche")},
    {name:"acme-docs", platform:"netlify", liveAt:($now - 432000), changed:false, lastState:"ready",
     lastMsg:t("Guide: returns"; "Anleitung: Rücksendungen")}]' > "$tmp/list.json"
  jq -n --arg l "$lang" 'def t($en; $de): if $l == "de" then $de else $en end; {commits: [
    {message:t("Gift cards at checkout"; "Gutscheine an der Kasse"), pr:42},
    {message:t("Faster product search"; "Schnellere Produktsuche"), pr:43}]}' > "$tmp/notes.json"
  # staleHours: a sample with a fixed time never warns that it is old.
  jq -n --arg l "$lang" --arg t "$title" --arg d "$text" '{title:$t, description:$d, lang:$l, staleHours:1000000,
    projects:[{name:"acme-shop", label:(if $l == "de" then "Shop" else "Web shop" end)}, {name:"acme-api", label:"API"},
      {name:"acme-docs", label:(if $l == "de" then "Dokumentation" else "Documentation" end)}]}' > "$tmp/config-$lang.json"
  DEMO="$tmp" DEPLOYS="$tmp/deploys" STATUSPAGE_NOW="$now" DEPLOYS_JOURNAL="$tmp/journal.jsonl" \
    integrations/statuspage/statuspage.sh --config "$tmp/config-$lang.json" --out "$tmp/out-$lang" --no-check >/dev/null
  mkdir -p "$dir"
  for f in status.json feed.xml feed.json; do cp "$tmp/out-$lang/$f" "$dir/$f"; done
  # The website's policy allows no inline style or script: they move into page.css and status.js. noindex: it is a sample.
  page="$tmp/out-$lang/index.html"
  awk '/<style>/ { on=1; sub(/.*<style>/, "") } on && /<\/style>/ { sub(/<\/style>.*/, ""); print; exit } on' "$page" > "$dir/page.css"
  sed -n 's#.*<script>\(.*\)</script>.*#\1#p' "$page" > "$dir/status.js"
  csp="default-src 'none'; style-src 'self'; script-src 'self'; img-src data:; base-uri 'none'; form-action 'none'"
  awk '/<style>/ { print "<link rel=\"stylesheet\" href=\"page.css\"></head><body><main>"; if (!/<\/style>/) skip=1; next }
       skip { if (/<\/style>/) skip=0; next } { print }' "$page" \
    | sed -e 's#<script>.*</script>#<script src="status.js"></script>#' \
          -e "s#<meta charset=\"utf-8\">#<meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\" content=\"$csp\"><meta name=\"robots\" content=\"noindex\">#" \
    > "$dir/index.html"
  echo "$dir"
done
