# Firebase Hosting in Deploy Center

Firebase Hosting hat keinen Build-Dienst: `firebase deploy` oder dein CI lädt Dateien hoch und macht eine Version live. Deploy Center listet deine Sites mit ihrem Release, das live ist, und kann **eine fertige Version live machen**: vorwärts auf die neueste oder zurück auf die, die vorher live war. Es lädt nie Dateien hoch und baut nichts.

## Was du brauchst

Ein Google-OAuth-Access-Token, das die Hosting-API nutzen darf, und die Projekt-ID. Tokens halten eine Stunde, nimm also lieber einen Befehl, der ein frisches ausgibt:

```bash
export FIREBASE_PROJECT=my-project-id
export FIREBASE_ACCESS_TOKEN_CMD='gcloud auth print-access-token'
```

`FIREBASE_ACCESS_TOKEN` oder `GOOGLE_OAUTH_ACCESS_TOKEN` halten ein Token direkt. Das Projekt kann auch als `{"project":"my-project-id"}` in `~/.config/deploys/firebase.json` stehen. Das Konto braucht die Rolle Firebase Hosting Admin (oder `firebasehosting.sites.*` und `firebasehosting.versions.*`).

## Einschalten

```bash
deploys providers enable firebase
```

```bash
gcloud auth print-access-token | deploys firebase set-key
```

`set-key` ist für ein Token, das innerhalb der Stunde weg ist; der Befehl oben ist besser. Das Token wird zuerst ausprobiert und nur dann im Schlüsselbund (`deploy-center-firebase`) gespeichert, wenn Google es annimmt. Es geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Entfällt: Firebase Hosting deployt nicht bei Push. `deploys firebase autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys firebase deploy <site> --yes
```

Das veröffentlicht die neueste fertige Version der Site, die **neuer als die live laufende** ist (nach einem Zurückrollen die Version, von der du kamst), und nur eine, die auf dieser Site schon einmal live war: Eine Version, die nur ein Vorschau-Kanal bekam, geht nie live. Gibt es nichts Neueres, lehnt es ab und schickt nichts, und die Mac-App bietet für diese Site keinen Deploy an (Zurückrollen bleibt). Die Deploy-ID ist die Release-ID; `deploys firebase status <site> <release id>` verfolgt sie. `--sha`, `--preview` und `--no-cache` werden abgelehnt: Vorschau-Kanäle legst du mit `firebase hosting:channel:deploy` an.

```bash
deploys firebase rollback <site> --yes
```

Das veröffentlicht die Version, die vor der aktuellen live war. Zweimal zurückrollen wechselt zwischen zwei Versionen hin und her. `deploys rollback <site> --dry-run` nennt die Version vorher und ändert nichts.

## Weitere Befehle

`deploys firebase list`, `latest <site>`, `url <site> [--dashboard]`, `doctor`. Abbrechen und Logs gibt es nicht.

## Grenzen und Ratenlimits

Ein Release zeigt den Zustand seiner Version: `FINALIZED` ist fertig, `CREATED` und `CLONING` bauen, `ABANDONED` ist fehlgeschlagen, `DELETED` und `EXPIRED` sind abgebrochen. Gelistet werden nur die Sites eines Projekts (bis zu 100). Alte Versionen löscht Firebase nach einer Weile (die Einstellung für den Versionsverlauf des Projekts), ein Ziel zum Zurückrollen kann also weg sein. Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Nicht an einem echten Konto geprüft; die Endpunkte folgen der v1beta1-Referenz und sind mit Fixtures getestet.

## Rückgängig machen

Ein Release ist ein Eintrag im Verlauf des Live-Kanals; veröffentliche die andere Version noch einmal (`rollback` oder `deploy`), um es rückgängig zu machen. Lösch den Schlüsselbund-Eintrag `deploy-center-firebase` und schalte den Anbieter mit `deploys providers disable firebase` aus.
