# Ideen, Runde 58

Die Integrationen: Raycast, VS Code, MCP-Server, Claude-Code-Plugin (Stand nach Runde 57). Geprüft und in Ordnung:
alle drei starten die CLI mit argv ohne Shell, mit Zeitlimit, Prozessgruppe und Umgebungs-Allowlist; jeder Deploy,
Rollback und Abbruch fragt vorher; ein Start, dessen Antwort ausbleibt, heißt überall „vielleicht gestartet“; die
JSON-Felder passen zur CLI. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] integrations/vscode, integrations/raycast — `deploy-json` mit `"id":null` (Netlify, GitHub Pages, Railway: der Build ist gestartet, aber noch nicht gelistet) hieß „did not start“; VS Code lud zum zweiten Start ein → ein Start ohne ID mit Zustand ist ein Start, er wird verfolgt. Status: PR.
- [Bug|M] integrations/claude-code — die Deploy-Frage vor einem Befehl ließ `deploys vercel promote … --yes` und `vercel unpause` ohne Frage durch, obwohl die CLI beide als Schreiben zählt → gefragt; `promote --dry-run` nicht. Status: PR.
- [Bug|M] integrations/claude-code — Exit 3 (nicht verfolgbar, etwa ohne Deploy-ID) und 4 (`--timeout`) von `deploy --wait` meldete der Hook als „failed“ mit Log-Diagnose; der Build läuft aber vielleicht noch → „gestartet, nicht zu Ende verfolgt“, nicht neu deployen; die beiden Skills sagen es auch. Status: PR.
- [Bug|S] integrations/raycast — `runJson` nahm das `{"error":…}` einer fehlgeschlagenen `--json`-Antwort als Daten (Listen-Ansichten liefen in einen JS-Fehler) → als Fehler mit der Meldung der CLI. Status: PR.
- [Bug|S] integrations/mcp — eine Rollback-ID wie `--dry-run` ging durch das Muster; eine ungültige ID wird jetzt abgewiesen statt still zu „der davor“ zu werden. Status: PR.
- [UX|S] Raycast, VS Code (mit Deutsch), MCP — „1 projects“, „1 days missing“, „1 entries“, „live on 0 of 1 projects“, „started 1 deploys or rollbacks“ → Einzahl. Status: PR.
- [UX|S] integrations/vscode — „N projects deploy“: ein Start ohne Antwort zählt als „failed to start“, die Zeile sagt aber „may have started“ → getrennt zählen. Status: PR (Runde 59).
