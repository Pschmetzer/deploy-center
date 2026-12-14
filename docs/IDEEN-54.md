# Ideen, Runde 54

Die großen Host-Adapter (Vercel, Render, Netlify, Railway), dazu die offenen Punkte aus Runde 53 (Northflank,
`merges`) (Stand nach Runde 53). Geprüft und in Ordnung: Phasen, Rollback-Ziele bei Vercel, Render und Netlify,
ID-Prüfungen, Tokens über stdin oder die Umgebung, Paging mit Cursor-Schutz. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] providers/netlify.sh — die Deploys einer Seite gingen als ein jq-Argument; bis zu 250 (übliche Lage einer hier abgeschalteten Seite, alles „skipped“) sprengten die Argumentgrenze: die Seite fehlte still in der Liste, oder die ganze Liste brach ab → über stdin; ein misslungener Abruf ergibt eine Zeile mit `fetchError`; `wait … || true`. Status: PR.
- [Bug|M] providers/vercel.sh — dasselbe mit allen Projekten und bis zu 500 Deploys: bei vielen Projekten keine Liste, nicht einmal `partial` → über Dateien, Fehler = `partial`. Status: PR.
- [Bug|S] providers/vercel.sh — `deploys vercel deploy --sha` prüfte nur „nicht leer“: ein Pfad ging in die GitHub-API, ein Branch-Name als sha → 4–40 Hex-Zeichen wie `deploy-json`. Status: PR.
- [Bug|S] providers/railway.sh — ein fehlgeschlagener neuester Deploy lieh seine Commit-Nachricht dem, was live ist → nur bei „ready“. Status: PR.
- [Bug|S] providers/northflank.sh — `lastSha`/`lastMsg` kamen vom neuesten Build, auch einem fehlgeschlagenen → dann der neueste erfolgreiche unter den letzten 10. Status: PR.
- [Bug|M] lib/x-merges.sh — „heute“ war der UTC-Tag: abends in Amerika, morgens in Asien der falsche → lokale Tage, die Suche mit Zone (`merged:<Tag>T00:00:00+13:00..`), das Journal nach lokalem Tag. Status: PR.
- [Bug|S] providers/railway.sh — ein Rollback kann einen älteren Deploy desselben Commits wählen (ändert keinen Code, stellt aber dessen Variablen wieder her); vielleicht gewollt. Status: offen.
- [Bug|S] providers/netlify.sh — ein Rollback kann einen fertigen, aber nie veröffentlichten Deploy wählen (gesperrtes Publizieren) → `published_at` verlangen; nicht nachgestellt. Status: offen.
