# Railway in Deploy Center

Railway deployt einen Service, wenn sein verbundener Branch einen Push bekommt. Deploy Center listet deine Services mit dem Zustand ihres neuesten Deployments und kann einen Service **neu deployen**, ein laufendes Deployment abbrechen, zu einem früheren zurückgehen und ein Build-Log lesen. Den Push-Auslöser abschalten kann es nicht (das ist eine Einstellung des Service in Railway).

## Was du brauchst

Ein **Account**- oder **Workspace**-Token (railway.com/account/tokens). Ein Projekt-Token kann keine Projekte auflisten und wird nicht benutzt. Railway hat einen einzigen GraphQL-Endpunkt, `backboard.railway.com/graphql/v2`.

Ein Service in einer Umgebung ist ein Eintrag. Die Umgebung ist `production`, wenn das Projekt eine hat, sonst seine erste. Die ID des Eintrags ist `<service id>:<environment id>`; sein Name ist der Service-Name, oder `projekt/service`, wenn zwei Projekte denselben Namen benutzen.

## Einschalten

```bash
deploys providers enable railway
```

```bash
pbpaste | deploys railway set-key
```

Das Token wird zuerst ausprobiert (Abfrage `projects`) und nur dann im Schlüsselbund (`deploy-center-railway`) gespeichert, wenn Railway es annimmt. `RAILWAY_API_TOKEN` in der Umgebung gewinnt. Das Token geht über stdin an curl; Abfragen tragen ihre IDs als GraphQL-Variablen, nie im Abfragetext.

## Push-Deploys abschalten

`deploys railway autodeploy-off <service>|--all` löscht den Deployment-Trigger des Services (den Branch, dessen Pushes Railway baut). Vorher merkt es sich den Trigger in `railway-triggers.json` im Konfigurationsordner, und `deploys railway autodeploy-on <service>|--all` legt ihn daraus wieder an (`--dry-run` sagt, was es einschalten würde). Deploys von hier nennen den Commit selbst und brauchen keinen Trigger. Einen Trigger, den du in Railway selbst entfernt hast, merkt es sich nicht und legt ihn nicht wieder an. `deploys guard` bezieht Railway ein, sobald es eingeschaltet ist.

## Von Hand deployen

```bash
deploys railway deploy <service> --yes
```

Bei einem Service aus einem Repository wird der neueste Commit seines Branches gebaut (`serviceInstanceDeployV2`; `--sha` mit der vollen Commit-ID baut genau diesen). Der Branch wird mit `gh` gelesen; ohne das, oder ohne Repository, ist es Railways Redeploy des neuesten Deployments (dieselbe Quelle, neu gebaut). Das neue Deployment wird ein paarmal gesucht (`DEPLOYS_RAILWAY_POLLS`, Standard 5, 2 s Abstand); steht es noch nicht in der Liste, hat die Antwort keine ID und sagt das, und `deploys railway latest <service>` zeigt es später. `--preview` und `--no-cache` werden abgelehnt.

- `deploys railway cancel <service> <deployment id>` bricht ein Deployment ab, das wartet oder baut.
- `deploys railway rollback <service>` geht zurück auf das neueste Deployment, das älter ist als das aktuelle und bei dem Railway es noch erlaubt (`canRollback`). `deploys rollback <service> --dry-run` nennt es vorher und ändert nichts.
- `deploys railway logs <service> 100 [deployment id]` zeigt das Ende des Build-Logs.
- `deploys history <service> [n]` listet die neuesten Deployments (höchstens 100) mit Zeit, Zustand, Commit und, wo Railway ihn nennt, dem Anlass; auch mit `--json`. Railway nennt keine Endzeit, daher bleibt die Build-Dauer `-`.

## Weitere Befehle

`deploys railway list`, `latest`, `status <service> <deployment id>`, `url <service> [--dashboard]`, `doctor`.

## Grenzen und Ratenlimits

Phasen: `INITIALIZING`, `QUEUED`, `WAITING` und `NEEDS_APPROVAL` gelten als wartend; `BUILDING` und `DEPLOYING` als bauend; `SUCCESS` als fertig; `FAILED` und `CRASHED` als fehlgeschlagen; `REMOVED`, `REMOVING` und `SKIPPED` als abgebrochen. Das `lastSha` eines Service wird nur gezeigt, solange sein neuestes Deployment live ist. Jeder Aufruf ist ein POST, der nie wiederholt wird; ein Timeout wird gemeldet, nicht erneut versucht. Ein GraphQL-Fehler (HTTP 200 mit `errors`) wird mit seiner ersten Meldung gemeldet. Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Nicht an einem echten Konto geprüft; die GraphQL-Feldnamen folgen Railways öffentlichem Schema und sind mit Fixtures getestet.

## Rückgängig machen

Redeploys und Rollbacks sind gewöhnliche Railway-Deployments; vorwärts geht es mit einem neuen Redeploy. Widerrufe das Token unter railway.com/account/tokens und lösch den Schlüsselbund-Eintrag `deploy-center-railway`.
