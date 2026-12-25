# Dokploy in Deploy Center

Dokploy baut auf deinem eigenen Server, bei jedem Push, solange „Auto Deploy“ einer Anwendung an ist. Deploy Center schaltet diesen Schalter aus und startet Deploys, wenn du es sagst. Gezeigt werden Anwendungen; Compose-Stacks und Datenbanken stehen nicht in der Liste.

## Was du brauchst

Die Adresse deines Dokploy und einen API-Schlüssel (Settings, Profile, API/CLI Keys). Der Schlüssel handelt als dein Benutzer: Er muss deine Projekte lesen und Deployments starten und abbrechen dürfen.

## Einschalten

```bash
deploys providers enable dokploy
```

```bash
deploys dokploy set-url https://dokploy.example.com
pbpaste | deploys dokploy set-key
```

`set-key` probiert den Schlüssel zuerst und speichert ihn nur im Schlüsselbund (`deploy-center-dokploy`), wenn Dokploy ihn annimmt. `DOKPLOY_URL` und `DOKPLOY_TOKEN` aus der Umgebung gehen vor. Der Schlüssel geht über stdin an curl, nie als Argument. Eine reine `http://`-Instanz wird abgelehnt, außer du setzt `DEPLOYS_ALLOW_HTTP=1`.

## Push-Deploys ausschalten

```bash
deploys dokploy autodeploy-off <anwendung> --yes
deploys dokploy autodeploy-off --all --yes
deploys dokploy autodeploy-on --all --dry-run
```

Das setzt `autoDeploy: false` an der Anwendung und ändert sonst nichts. Was dieses Werkzeug ausgeschaltet hat, steht in `dokploy-off.json`; `autodeploy-on --all` schaltet genau diese wieder ein.

## Von Hand deployen

```bash
deploys dokploy deploy <anwendung> --yes
```

Dokploy baut den Kopf des Branches: `--sha`, `--preview` und `--no-cache` werden abgelehnt, bevor etwas gesendet wird. Der Start antwortet ohne Id, deshalb wird das neue Deployment nachgeschlagen; solange es in Dokploys Warteschlange steht, heißt es `queued`.

Welcher Commit live ist, ist nur bei Deployments bekannt, die ein Webhook gestartet hat (Dokploy schreibt den Hash in die Beschreibung). Bei anderen vergleicht „geändert“ die Zeit des letzten Deploys mit dem neuesten Commit.

## Abbrechen, Zurückrollen und Logs

```bash
deploys dokploy cancel <anwendung> --yes
deploys dokploy rollback <anwendung> --yes
deploys dokploy logs <anwendung> [zeilen] [<deployment-id>]
```

`cancel` stoppt den laufenden Build. `rollback` braucht „Rollback“ an der Anwendung in Dokploy; ab dann hebt es Images auf. Dokploy führt einen Rollback nicht als neues Deployment, deshalb zeigt die Liste danach weiter den neuesten Build als live.

## Weitere Befehle

`deploys dokploy list`, `latest`, `url`, `doctor` und `deploys history <anwendung>`.

## Grenzen und Rate Limits

Dokploy behält die neuesten zehn Deployments einer Anwendung. Die Liste liest jede Anwendung zweimal, vier gleichzeitig (`DEPLOYS_PARALLEL`). Nicht an einer echten Instanz geprüft: nach Dokploys veröffentlichter API-Beschreibung und Servercode geschrieben und mit Fixtures getestet.

## Rückgängig

`deploys dokploy autodeploy-on --all --yes` gibt die Push-Deploys zurück. Lösch den API-Schlüssel in Dokploy oder entferne den Schlüsselbund-Eintrag `deploy-center-dokploy`, und führe `deploys providers disable dokploy` aus.
