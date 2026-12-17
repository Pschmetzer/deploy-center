# Ideen 34 – Marktvergleich (offen)

Aus einem Vergleich mit den Dashboards der Hoster, Status-Apps und Self-Hosting-Werkzeugen. Vor dem Bauen mit `git grep` prüfen.

## Zuerst (Status sonst falsch oder billig)
- [x] 1 Vercel: Build fertig, aber nicht promotet erkennen und promoten (Mac, CLI)
- [x] 2 Netlify: gesperrtes Publishing beim Deploy melden (Umschalten offen)
- [x] 3 Hinweis „Env-Variablen seit dem Live-Deploy geändert“ (`env-age`)
- [x] 4 Vercel: pausiertes Projekt erkennen und fortsetzen
- [x] 5 Vercel-Budgets anzeigen und setzen
- [x] 6 Render: Wartungsmodus umschalten

## Deploy-Umfeld
- [x] 7 CDN- und Data-Cache leeren ohne Deploy
- [x] 8 Warnung, wenn das Rollback-Ziel durch die Aufbewahrung wegfällt
- [ ] 9 Aufbewahrung je Projekt ansehen und setzen, Speicher als Kostenposten (Ansehen: `deploys retention`; Setzen blockiert: die öffentliche Vercel-OpenAPI-Spec hat dafür kein Schreibfeld, Stand 14.12.2026; Speicherkosten ohne bestätigtes API-Feld offen)
- [x] 10 Offene Vorschau-Kommentare vor dem Ausliefern nennen (`deploys comments`; wartende Pull Requests vorab kommentieren: `deploys comment-next --yes`)
- [ ] 11 Vercel-Cron-Jobs listen und abschalten (Listen: `deploys crons`; Abschalten blockiert: kein Endpunkt in der öffentlichen OpenAPI-Spec und kein `vercel crons`-Befehl dafür, Stand 14.12.2026)
- [x] 12 Render: einmaligen Job starten
- [x] 13 Render: Instanzzahl ändern
- [x] 14 Vorlage „Datenbank sichern vor dem Deploy“

## Später
- [x] 15 Fehlgeschlagene CI-Jobs neu starten
- [x] 16 Vercel Attack Mode befristet einschalten
- [x] 17 Wandanzeige (Vollbild)
- [x] 18 Besucherzahlen nach dem Deploy
- [ ] 19 Android-App
