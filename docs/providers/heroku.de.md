# Heroku in Deploy Center

Heroku baut bei `git push heroku`, über die GitHub-Integration oder aus einem CI, das die Build-API nutzt. Deploy Center listet deine Apps mit ihrem neuesten Release, kann **die Dynos neu starten**, zu einem früheren Release zurückgehen und das Log des neuesten Builds lesen. Es baut nie neuen Code und nimmt keinen Commit.

## Was du brauchst

Eine Autorisierung (API-Key) für die Platform API. Am besten eine, die abläuft:

```bash
heroku authorizations:create -d deploy-center -e 31536000
```

## Einschalten

```bash
deploys providers enable heroku
```

```bash
pbpaste | deploys heroku set-key
```

Der Key wird ausprobiert (`GET /apps`) und nur dann im Schlüsselbund (`deploy-center-heroku`) gespeichert, wenn Heroku ihn annimmt. `HEROKU_API_KEY` in der Umgebung gewinnt. Der Key geht über stdin an curl, nie als Argument. Aufrufe senden `Accept: application/vnd.heroku+json; version=3`; Listen fragen mit einem `Range`-Header nach den neuesten Releases.

## Wartende Commits

Werden nicht gezeigt: die Platform API sagt nicht, mit welchem GitHub-Repo und Branch eine App verbunden ist.

## Push-Deploys abschalten

Von hier aus nicht möglich (die GitHub-Verbindung steht nicht in der Platform API): `deploys heroku autodeploy-off` wird ohne Aufruf abgelehnt. Trenn GitHub im Tab Deploy der App.

## Von Hand deployen

```bash
deploys heroku deploy <app> --yes
```

Das startet alle Dynos neu (`DELETE /apps/{app}/dynos`), auf dem Release, das live ist. Die Deploy-ID ist dieses Release; `deploys heroku status <app> <release id>` liest das Release und die Dynos: Ein erfolgreiches Release, dessen Dynos noch `starting` sind, baut noch, und Dynos mit `crashed` machen es fehlgeschlagen. `--sha`, `--preview` und `--no-cache` werden abgelehnt.

- `deploys heroku rollback <app>` macht das nächstältere Release live, das erfolgreich war und Code hat. Heroku tut das als **neues Release** (mit neuer Versionsnummer), und es bringt auch die Config-Variablen dieses Releases zurück. `deploys rollback <app> --dry-run` nennt dieses Release vorher (ID, Commit, Alter, das aktuelle) und ändert nichts.
- `deploys heroku logs <app> 100` gibt das Ende des Logs des neuesten Builds aus (Builds über die Build-API: `git push`, die GitHub-Integration, CI). Ein Container-Deploy hat keins. Das Laufzeit-Log ist `heroku logs`.

## Weitere Befehle

`deploys heroku list`, `latest <app>`, `url <app> [--dashboard]`, `doctor`. Abbrechen gibt es nicht.

## Grenzen und Ratenlimits

Release `pending` heißt Bauen, `succeeded` fertig, `failed` fehlgeschlagen. `lastSha` wird aus einer Beschreibung der Form `Deploy <sha>` des neuesten erfolgreichen Releases gelesen; andere Releases (Änderungen an der Config) liefern keinen. Der Doctor meldet `rateLimit.remaining` aus dem Header `RateLimit-Remaining` (Heroku schickt keine Zeit fürs Zurücksetzen) und `expiresAt` als `null`. Nicht an einem echten Konto geprüft.

## Rückgängig machen

Ein Neustart ändert nichts. Ein Zurückrollen ist ein Release; um es rückgängig zu machen, roll noch einmal zurück oder deploye wie gewohnt. Widerrufe den Key mit `heroku authorizations:revoke` und lösch den Schlüsselbund-Eintrag `deploy-center-heroku`.
