# Ideen, Runde 45

Die meistgenutzten Hosts, zweiter Durchgang: `providers/vercel.sh`, `render.sh`, `netlify.sh` (Stand nach Runde 44).
Nichts davon startet einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine
spätere Runde.

- [Bug|S] providers/netlify.sh — Rollback nahm einen älteren Deploy desselben Commits (der Build-Hook baut den neuesten Commit neu), also änderte sich nichts → den Live-Commit überspringen, wie Vercel und Render. Status: PR.
- [Bug|S] providers/vercel.sh — Rollback nahm einen nie live gewesenen (STAGED) Build; `wasLive:false` wurde `null` → `isRollbackCandidate != false`. Status: PR.
- [Bug|S] providers/render.sh — Dienste aus einem Container-Image hatten nie ein Rollback-Ziel (kein Commit) → ohne Live-Commit zählt jeder ältere deaktivierte Deploy. Status: PR.
- [Bug|S] providers/netlify.sh — das Blättern hielt nach einer Seite „no content change“-Abbrüchen an; `latest` sagte „none“ → dieselbe `skipped`-Definition wie überall. Status: PR.
- [Bug|S] providers/vercel.sh — eine Fehlerantwort mit Exit 0 (Rate-Limit) wurde zu „kein Deploy“, „null“ oder `[]` → `latest`, `status`, `previews` und `logs` scheitern daran. Status: PR.
- [Bug|S] providers/vercel.sh, render.sh — Projektnamen und `srv-`-Ids gingen ungeprüft in URL-Pfade (`alpha?teamId=…#`) → nur Buchstaben, Ziffern, `.`, `_`, `-`. Status: PR.
- [Bug|S] providers/vercel.sh — ein gemerktes Repo ohne Branch schickte `ref:null` → `main`, wie sonst überall. Status: PR.
- [Bug|S] providers/render.sh — Rollback-Zeit mit Zeitzonen-Versatz wurde `null` → der gemeinsame Zeitleser. Status: PR.
- [Bug|S] providers/netlify.sh — ein übersprungener neuerer Preview versteckte den funktionierenden desselben PR → übersprungene nicht mitzählen. Status: PR.
- [Bug|S] providers/render.sh — `deploys render logs <svc> <n>` gab `n` ungeprüft an jq (ein Ausdruck konnte den Schlüssel ausgeben) → nur eine Zahl, als `--argjson`. Status: PR.
- [Bug|S] providers/vercel.sh — Rollback mit Id: ohne lesbares Projekt ging der Name an einen Endpunkt, der darauf 404 sagt → abbrechen. Status: PR.
