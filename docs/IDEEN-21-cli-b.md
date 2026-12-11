# Deploy Center – Ideen, Runde 21 (CLI, Teil B: was schon da ist, besser verbunden)

Zehn Ideen für die Kommandozeile, die in keiner anderen `IDEEN-*.md` stehen. Runde 18 (CLI B) hat Sperren, Limits, Bereitschaft,
Checklisten und Sicherungen gebracht; jede steht für sich. Diese Runde verbindet sie dort, wo man sie braucht. Nichts davon
startet einen Build, Deploy oder Rollback ohne `--yes`.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde.

## Übergabe und Bereitschaft

1. `handover` nennt gesperrte Projekte (`lock`), schlummernde (`snooze`) und solche, die ihr `limit` gerade schließt. Beleg: `handover` liest nur Journal und Fenster; wer übernimmt, sieht eine Sperre erst, wenn ein Deploy abgelehnt wird. Status: PR.
2. `failing` nennt bei jedem Fehlschlag den Besitzer (`owners.json`) und wer Bereitschaft hat (`oncall`). Beleg: `failing` kennt weder `owners` noch `oncall`. Status: offen.
3. `deploys oncall swap <datum> <name>` – ein einzelner Tag mit jemand anderem, ohne die Rota umzuschreiben. Beleg: `oncall.json` kennt nur „ab Tag X“; ein getauschter Tag heißt heute zwei Einträge setzen und wieder entfernen. Status: PR.
2. `failing` nennt bei jedem Fehlschlag den Besitzer (`owners.json`) und wer Bereitschaft hat (`oncall`). Beleg: `failing` kennt weder `owners` noch `oncall`. Status: PR.
3. `deploys oncall swap <datum> <name>` – ein einzelner Tag mit jemand anderem, ohne die Rota umzuschreiben. Beleg: `oncall.json` kennt nur „ab Tag X“; ein getauschter Tag heißt heute zwei Einträge setzen und wieder entfernen. Status: offen.

## Planung

4. `deploys schedule skip <YYYY-MM-DD>…` – feste Tage (Feiertage) auslassen, nicht nur die nächsten N Läufe. Beleg: `skip-next` zählt Läufe; ein Feiertag in drei Wochen geht nicht. Status: offen.
5. `deploys limit '*' 20/d` – eine Obergrenze für alle Projekte zusammen. Beleg: `limit` gilt je Projekt; eine Schleife über viele Projekte bremst es nicht. Status: PR.
4. `deploys schedule skip <YYYY-MM-DD>…` – feste Tage (Feiertage) auslassen, nicht nur die nächsten N Läufe. Beleg: `skip-next` zählt Läufe; ein Feiertag in drei Wochen geht nicht. Status: PR.
5. `deploys limit '*' 20/d` – eine Obergrenze für alle Projekte zusammen. Beleg: `limit` gilt je Projekt; eine Schleife über viele Projekte bremst es nicht. Status: offen.

## Sicherheit vor dem Deploy

6. `deploy --dry-run` und `preview` zeigen die Punkte der `checklist`. Beleg: nur der Ship-Skill liest die Checkliste; wer im Terminal deployt, sieht sie nicht. Status: offen.
7. Das MCP-Werkzeug `deploys_rollback_preview` nimmt das Ziel aus `rollback --dry-run --json`, wo es das gibt. Beleg: `server.mjs` rät das Ziel aus `history` („der nächste, der live war“), der echte Rollback von Vercel überspringt aber einen Redeploy desselben Commits. Status: PR.
6. `deploy --dry-run` und `preview` zeigen die Punkte der `checklist`. Beleg: nur der Ship-Skill liest die Checkliste; wer im Terminal deployt, sieht sie nicht. Status: PR.
7. Das MCP-Werkzeug `deploys_rollback_preview` nimmt das Ziel aus `rollback --dry-run --json`, wo es das gibt. Beleg: `server.mjs` rät das Ziel aus `history` („der nächste, der live war“), der echte Rollback von Vercel überspringt aber einen Redeploy desselben Commits. Status: offen.

## Sicherungen und Pflege

8. `deploys journal restore <datei> [--yes]` – eine Sicherung aus `journal backup` zurückspielen; ohne `--yes` nur sagen, was sich ändert, die Kette wird vorher geprüft. Beleg: `journal backup` schreibt, nichts liest zurück. Status: offen.
9. `doctor --text` ruft `lint` auf und nennt kaputte Einstellungsdateien mit. Beleg: `doctor` prüft Werkzeuge und Zugänge, `lint` die Dateien; wer nur `doctor` kennt, sieht eine kaputte `window.json` nicht. Status: offen.
10. `self-update --check` nennt bei einer neuen Version `deploys whatsnew --since <jetzt>`, und `--json` gibt den Befehl mit. Beleg: `self-update --check` sagt nur „neu: ja/nein“. Status: offen.
