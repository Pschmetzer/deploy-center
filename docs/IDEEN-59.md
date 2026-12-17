# Ideen, Runde 59

Die Prüf-Befehle `site-check`, `seo-check`, `domains-expiry`, `project-budget`, `why`, `deploy-diff`, `now`,
`unreleased`, `cost-per-pr` und der offene Punkt aus Runde 58 (Stand nach Runde 58). Geprüft und in Ordnung: Exit 2
bei falschem Aufruf in `now` und `deploy-diff`, Zeitstempel mit Sekundenbruchteilen in `deploy-diff`, `why`,
`forecast` und `cost-per-pr`, gültiges `--json` in `why`, `now` und `deploy-diff`. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] lib/x-site-check.sh — scheiterte eine Teilprüfung, las `site-check` ihr `{"error":…}` als Ergebnis und brach mit einem jq-Fehler und Exit 5 ab, nach einem halben Bericht → eine gescheiterte Prüfung heißt „could not run“. Status: PR.
- [Bug|M] lib/x-seo-check.sh — `max-image-preview:none` (eine gültige Angabe) galt als `none` und die Seite als HIDDEN → nur ganze Angaben `noindex`/`none`, auch mit `googlebot:` davor. Status: PR.
- [Bug|M] lib/x-domains-expiry.sh — ließ sich die Projektliste nicht lesen, hieß es „No custom domain“ mit Exit 0 (die App las Entwarnung) → Fehler wie in den anderen Prüfungen. Status: PR.
- [Bug|S] lib/x-domains-expiry.sh — ein Eintrag in `rdap-cache.json` von falscher Form (eine Zeichenkette, ein `at` als Text) brach mit einem jq-Fehler ab → er wird neu gefragt. Status: PR.
- [Bug|S] lib/x-project-budget.sh — `project-budget set vercel:web 10` wurde angenommen, passte aber nie zur Prognose (0 Deploys, nie eine Warnung) → `plattform:name` passt. Status: PR.
- [UX|S] lib/x-why.sh — ein beschädigtes `deploy-at.json` zeigte einen rohen jq-Fehler → übergangen. Status: PR.
- [UX|S] lib/x-deploy-diff.sh — `deploy-diff web 1` verglich Deploy 1 mit sich selbst („0 h“) → falscher Aufruf mit Hinweis. Status: PR.
- [UX|S] integrations/vscode — „N projects deploy“: ein Start ohne Antwort in der Zeit zählt für sich („vielleicht gestartet“), nicht als „failed to start“ (offen aus Runde 58). Status: PR.
- [UX|S] lib/x-now.sh, x-site-check.sh, x-unreleased.sh, x-domains-expiry.sh, x-project-budget.sh, x-cost-per-pr.sh — „1 projects“, „1 commits“, „1 domains“, „1 days“, „1 deploys“, „last 1 days“ → Einzahl. Status: PR.
