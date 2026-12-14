# Ideen, Runde 57

Die Hintergrund-Bibliotheken: `schedule`, `nightly`, `price`, `group`, `lock`, `morning`, `digest`, `health`,
`stranded` (Stand nach Runde 56). Geprüft und in Ordnung: Plists und Cron-Zeile escapen jeden Wert, Mitteilungen
tragen keine Geheimnisse, nichts startet ohne `--yes` oder Klick, Sperren werden auf jedem Weg gelöst, JSON mit
`jq --arg`, bash 3.2. Status: **PR** = umgesetzt, **offen** = bleibt.

- [Bug|M] lib/schedule.sh — `schedule daily --name` ließ den Intervall-Deploy laufen (zwei launchd-Jobs mit `deploy-changed --yes`), und `schedule status` zeigte dann nur den Intervall-Job → auch ein benannter täglicher Deploy schaltet das Intervall ab; der Status nennt die benannten immer. Status: PR.
- [Bug|M] lib/nightly.sh — eine beschädigte `nightly.json` wurde still durch die Vorgaben ersetzt: ein ausgenommenes Repo wurde wieder geprüft und mit `fix on` an Claude gegeben → `json_keep`, nichts geändert. Status: PR.
- [Bug|S] lib/plan.sh — `price set|unset` meldete Erfolg, obwohl nichts geschrieben war, und ließ eine Temp-Datei liegen → `json_keep`, `atomic_write`, Fehler gemeldet. Status: PR.
- [Bug|M] lib/groups.sh — ein Mitglied mit Leerzeichen (Render erlaubt das) wurde zu zwei Projekten: `group run` hätte `deploy my` und `deploy api` gestartet → Mitglieder zeilenweise in ein Array. Status: PR.
- [Bug|S] lib/locks.sh — schlug das Schreiben fehl oder war die Datei beschädigt, blieb die Dateisperre liegen; der nächste `lock` wartete 5 s und schrieb dann ohne Sperre → Sperre vor `die` lösen. Status: PR.
- [Bug|S] lib/schedule.sh, nightly.sh, morning.sh, health.sh — falsche Aufrufe endeten mit 1 statt 2. Status: PR.
- [Bug|S] lib/digest.sh — die Highlights verloren Journalzeilen mit Sekundenbruchteilen → wie `digest_from`. Status: PR.
- [UX|S] lib/morning.sh, digest.sh, health.sh, stranded.sh, plan.sh, groups.sh — „1 PRs merged“, „1 commits“, „1 deploys“, „1 folders, 1 changed files“, „1 builds“, „Start these 1 deploys“ → Einzahl. Status: PR.
- [Bug|S] lib/plan.sh — ein `budget.json` mit `"monthlyUsd":"50"` (Text) endet in einem nackten jq-Fehler statt der Meldung; startet nichts. Status: offen.
- [Bug|S] lib/stranded.sh — `rescue schedule on` mit beschädigter `rescue.json` richtet den Job ein, der Status sagt „off“. Status: offen.
