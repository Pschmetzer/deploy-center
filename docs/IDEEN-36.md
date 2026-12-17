# Ideen, Runde 36

Aus dem Code gelesen (Stand nach Runde 35) und mit erfundenen Daten nachgestellt. Nichts davon startet
einen Build, Deploy oder Rollback. Status: **PR** = umgesetzt, **offen** = bleibt für eine spätere Runde.

## provider

- [Bug|S] providers/amplify.sh — `rollback app 5` nimmt den neuesten Build, dessen Commit mit „5“ beginnt, statt Job 5 (Job-Nummern sind auch Hex) → zuerst die Job-Nummer, einen Commit-Anfang erst ab 7 Hex-Zeichen. Status: PR.
- [Bug|S] providers/firebase.sh — `rollback <site> <version>` prüft die Site nicht, bevor sie in den Pfad geht (`../../x`) → `firebase_valid` vorab. Status: PR.
- [Bug|S] providers/firebase.sh, providers/coolify.sh — nach einem Rollback, dessen erster Build älter ist als die gelesenen 50, zeigt das Rollback-Ziel auf die Version, von der man gerade zurückging → nichts finden und das sagen. Status: PR.
- [Bug|M] providers/koyeb.sh — die Liste nimmt die Phase vom Service: ein fehlgeschlagener Redeploy bleibt „ready“, solange der alte läuft, `watch` sagt „failed“ → Phase, Zustand und Id vom neuesten Deployment (parallel gelesen). Status: PR.
- [Bug|S] providers/coolify.sh — ohne Deployment-Id in der Antwort gibt der Rollback den Commit als Id zurück; `watch` fragt dann `/deployments/<sha>` → keine Id. Status: PR.
- [Bug|S] providers/heroku.sh — ein abgestürzter `heroku run`-Dyno macht das Release „failed“ → One-off-Dynos (`type: run`) nicht zählen. Status: PR.
- [Robust|S] providers/heroku.sh — `history` prüft den App-Namen nicht; `lastSha` wird nach einer Config-Änderung leer → prüfen; den neuesten Deploy mit Commit nehmen. Status: PR.
- [Bug|S] providers/digitalocean.sh — ohne Deployment in der Rollback-Antwort ist die Id die des alten Ziels, `watch` meldet „canceled“ → keine Id. Status: PR.

## cli

- [Bug|S] lib/perf.sh, lib/perffinished.sh, lib/perfshed.sh, lib/perfclean.sh — eine leere Zeitstempel-Datei bricht `perf gate`/`perf tick` dauerhaft ab (Rechenfehler, Exit 1) → leer oder kaputt zählt als 0. Status: PR.
- [Bug|S] lib/stranded.sh, lib/perf.sh, lib/localsessions.sh, lib/claudeprofiles.sh — Uhr-Overrides gelten auch außerhalb der Tests (ein übrig gebliebenes `DEPLOYS_STRANDED_NOW` hebelt die Stunden-Schonfrist von `rescue --auto` aus) → nur mit `DEPLOYS_TESTING=1`. Status: PR.
- [Bug|S] lib/loadguard.sh — ist perf nicht lesbar, bleibt die Bremse für immer an, obwohl der Kopf „full“ verspricht → loslassen. Status: PR.
- [Bug|S] lib/claudeprofiles.sh — eine leere oder kaputte `claude-usage.json`, oder ein nicht angemeldetes Konto (ohne E-Mail), lässt `prs claude accounts` abstürzen → als `{}` lesen, fehlende E-Mail als leer. Status: PR.
- [Bug|S] lib/claudeprofiles.sh — `DEPLOYS_TESTING=0` gilt als Test, die Anmeldung öffnet kein Terminal → nur `= 1`. Status: PR.
- [Bug|S] lib/prscheck.sh — `prs check auto` liest nur die ersten 30 Organisationen → alle Seiten. Status: PR.
- [Bug|S] lib/prepare.sh, lib/groups.sh, lib/prscloud.sh, lib/autofixcfg.sh — falsche Werte enden mit Exit 1 statt 2 → `die_usage`. Status: PR.
- [Bug|M] lib/sessions.sh — „heute gestartet“ in `sessions --summary` ist UTC-Mitternacht und liest nur die letzten 6 Stunden → Ortszeit, ab Mitternacht lesen. Status: PR.
