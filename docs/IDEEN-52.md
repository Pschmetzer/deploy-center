# Ideen, Runde 52

Zeitzonen im Freeze-Import, `slowbuilds` und die selteneren Host-Adapter: Fly, Koyeb, Northflank, Deno, Coolify,
DigitalOcean, Amplify, Cloudflare, Deploy-Hooks, GitHub Pages, dazu Firebase und Heroku (Stand nach Runde 51).
Geprüft und in Ordnung: IDs in URL-Pfaden werden überall geprüft, Tokens gehen über stdin, Rollback-Ziele bei Coolify,
Cloudflare und DigitalOcean schließen den Live-Build aus, kein Adapter startet einen Build ohne Freigabe.
Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] lib/freeze.sh — `freeze import` übernahm `TZID=` und `Z`-Zeiten als Ortszeit (New York 20:00 wurde Berlin 20:00) → in die Zone des Deploy-Fensters umrechnen; geht das nicht, bleibt es wie bisher. Status: PR.
- [Bug|S] lib/x-slowbuilds.sh — Zeiten mit Sekundenbruchteilen fielen heraus, Einträge in der Zukunft zählten mit → Bruchteile abschneiden, `$t <= $now`. Status: PR.
- [Bug|M] providers/amplify.sh — ein Deploy ohne `--sha` steht als `commitId:"HEAD"` im Verlauf; ein Rollback wählte ihn und endete mit „has no commit to rebuild“ → `HEAD` ist kein Rollback-Ziel. Status: PR.
- [Bug|S] providers/hook.sh — die Status-Adresse wurde ohne `fail` gelesen: eine 429-Seite mit `"status":"error"` hieß „failed“ und beendete `watch` → `fail`, dann gilt der gespeicherte Stand. Status: PR.
- [Bug|S] providers/digitalocean.sh — eine App ohne laufenden Deploy zeigte den Commit des fehlgeschlagenen als live, `changed` hielt den Branch für ausgeliefert → `lastSha`/`lastMsg` nur vom aktiven Deploy. Status: PR.
- [Bug|S] providers/digitalocean.sh — `logs --component` ohne Namen endete still mit Exit 1 (ohne errexit: Endlosschleife) → Meldung wie bei `--id`. Status: PR.
- [Bug|S] providers/deno.sh — `lastSha`/`lastMsg` kamen vom neuesten Deploy, auch einem fehlgeschlagenen → vom neuesten erfolgreichen. Status: PR.
- [Bug|S] providers/fly, koyeb, deno, northflank, ghpages, firebase, heroku — ohne Apps endete die Liste unter `set -e` mit Exit 1; `deploys triggers` brach damit ganz ab. Dort auch die GitHub-Filterschleife, wenn das letzte Repo nicht auf GitHub liegt → `|| rows=""`, `|| true`. Status: PR.
- [Bug|M] providers/cloudflare.sh — `latest_deployment` kann ein Preview sein; die Zeile zeigte dann dessen Phase und Commit → nur Production nehmen, sonst eigener Abruf. Status: offen.
- [Bug|M] providers/deno.sh — nur die neuesten 20 Deploys: 20 Preview-Deploys verdecken Production → weitere Seiten lesen. Status: offen.
- [Bug|S] providers/northflank.sh — `lastSha` vom neuesten Build, auch einem fehlgeschlagenen; braucht einen zweiten Abruf. Status: offen.
- [Bug|S] providers/ghpages.sh — nur die neuesten 5 Läufe; fünf Fehlschläge in Folge machen den Live-Commit unbekannt → größere Seite nachlesen. Status: offen.
