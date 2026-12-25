# Dokploy in Deploy Center

Dokploy baut auf deinem eigenen Server bei jedem Push, solange **Auto Deploy** einer Anwendung an ist. Deploy Center listet die Anwendungen deiner Instanz, schaltet Auto Deploy aus (und wieder an), startet Deploys von Hand, zeigt das Build-Log und bricht einen laufenden Build ab. Compose-Dienste und Datenbanken werden nicht gelistet.

Geschrieben nach der `openapi.json` von Dokploy und mit nachgestellten Antworten getestet. **Noch nicht an einer echten Instanz erprobt.**

## Was du brauchst

Die Adresse deiner Instanz und einen API-Key (Dokploy > Settings > API Keys).

## Einschalten

```bash
deploys providers enable dokploy
deploys dokploy set-url https://dokploy.example.com
```

```bash
pbpaste | deploys dokploy set-key
```

`set-key` probiert den Schlüssel erst an deiner Instanz und legt ihn nur dann im Schlüsselbund ab (`deploy-center-dokploy`), wenn er geht. `DOKPLOY_URL` und `DOKPLOY_TOKEN` in der Umgebung haben Vorrang. Der Schlüssel geht über stdin an curl, nie als Argument. Die Adresse muss https sein; http geht für `localhost` oder mit `DEPLOYS_ALLOW_HTTP=1`.

## Push-Deploys abschalten

```bash
deploys dokploy autodeploy-off meine-app        # oder --all
deploys dokploy autodeploy-on meine-app
```

Das stellt den Auto-Deploy-Schalter der Anwendung um.

## Von Hand deployen

`deploys deploy meine-app` baut den Branch der Anwendung. Einen bestimmten Commit, eine Vorschau oder einen Build ohne Cache kann man Dokploy nicht vorgeben. Die API nennt die Id des neuen Deployments nicht, darum steht der Deploy kurz als wartend da.

## Abbrechen, Logs, Zurückrollen

`deploys cancel` bricht den laufenden Build der Anwendung ab. `deploys logs meine-app` zeigt das Ende eines Build-Logs. Zurückrollen geht hier nicht: nimm den Knopf am Deployment in Dokploy.

## Was die Liste zeigt

Repo und Branch von GitHub-, Bitbucket- und reinen Git-Quellen (nicht GitLab oder Gitea, deren Adresse die API nicht nennt). Der live laufende Commit kommt aus der Beschreibung, die Dokploy zu einem Deployment schreibt (`Hash: …`); ohne sie bleibt die Spalte leer.

## Rückgängig machen

`deploys dokploy autodeploy-on meine-app`, dann `deploys providers disable dokploy`. Lösche den Schlüssel in Dokploy und `security delete-generic-password -a "$USER" -s deploy-center-dokploy`.
