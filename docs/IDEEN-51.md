# Ideen, Runde 51

Befehle, die Zustand halten oder etwas ändern: `lib/x-deploy-at.sh`, `claim`, `failing`, `limit`, `star`,
`settings`, `ack`, `pin`, `render-scale`, `control`, `freeze` (Stand nach Runde 50). Geprüft und in Ordnung: purge,
maintenance, render-scale, render-job, pin restore, deploy-at, control abort und settings import ändern nur nach
`--yes` oder „y“; Ablaufzeiten rechnen in Epochensekunden. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] lib/x-deploy-at.sh — ein Plan ohne `grace` (ältere Datei, Handarbeit) beendete `tick` mit „unbound variable“, nachdem alle fälligen Pläne schon von der Liste waren; der Rest startete nie, ohne Journal-Zeile. `list` starb genauso → nur gültige Pläne lesen, fehlende Frist = 30 min. Status: PR.
- [Bug|S] lib/x-deploy-at.sh — die fälligen Pläne kamen über stdin, ein Deploy darunter, der stdin liest, schluckte die übrigen → über fd 3. Status: PR.
- [Bug|S] lib/x-claim.sh, x-failing.sh — ein Claim als `vercel:shop` fehlte in `outages`; als `cloudflare:site` fehlte er in `failing`, weil das Journal das Label „Cloudflare Pages“ schreibt → Name, `<id>:<name>` und Label→id. Status: PR.
- [Bug|S] lib/x-limit.sh, x-claim.sh, x-deploy-at.sh — eine beschädigte Datei wurde beim nächsten Schreiben still ersetzt → als `.bak` behalten, mit Hinweis (wie pins, stars, snoozes); `limit` schreibt jetzt unter einer Sperre. Status: PR.
- [Bug|S] lib/x-star.sh — Stern aus der App und aus dem Terminal zugleich: einer ging verloren (gelesen außerhalb der Sperre) → die Änderung unter der Sperre anwenden. Status: PR.
- [Bug|S] lib/x-settings.sh — `settings backup --keep 08` endete nach dem Backup mit „value too great for base“, `010` hieß 8 → `10#`. Status: PR.
- [Bug|S] lib/x-ack.sh, x-pin.sh — ein falscher Projektname endete mit Exit 1 statt 2 (docs/CLI.md) → `die_usage`. Status: PR.
- [UX|S] lib/x-render-scale.sh, x-control.sh — „Set to 1 instances“, „1 wait for your answer“ → Einzahl. Status: PR.
- [Bug|S] lib/x-control.sh — `control watch --notify` endete nach der ersten Runde mit Exit 1, wenn keine Sitzung einen Hinweis brauchte (der Normalfall): `grep -c` ohne Treffer unter `pipefail` → `|| true`. Status: PR.
- [Bug|S] deploys, lib/repos.sh — `scan status` ohne Claude Code CLI gab nichts aus und Exit 1 statt `{"installed":false}` (die App zeigt das an); `sc_claude_bin` und `repos_default` enden ohne Treffer jetzt mit leerer Antwort und Exit 0. Ein Durchgang über alle übrigen Befehle fand sonst keinen stummen Abbruch. Status: PR.
- [Bug|M] lib/freeze.sh — `freeze import` übergeht `TZID=` (New York 20:00 wird Berlin 20:00), und bei `Z`-Zeiten wird nur der UTC-Tag gesperrt. Braucht eine Umrechnung mit der Zone; mehr Tage zu sperren wäre eine schärfere Sperre. Status: offen.
