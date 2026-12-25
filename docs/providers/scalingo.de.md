# Scalingo in Deploy Center

Deploy Center zeigt deine Scalingo-Apps mit dem Zustand ihres neuesten Deployments, deployt von Hand den Branch des verknüpften Repositorys und kann dessen Auto-Deploy abschalten. Es lädt nie Code hoch.

## Was du brauchst

Ein Scalingo-API-Token (Dashboard, Account, Tokens). Ein Scalingo-Token hat keine Rechtebereiche: Es darf, was dein Konto darf, lass es also im Schlüsselbund. Die Region ist `osc-fr1`; für eine andere setzt du `SCALINGO_REGION` (zum Beispiel `osc-secnum-fr1`). Gelistet wird immer eine Region.

## Einschalten

```bash
deploys providers enable scalingo
```

```bash
pbpaste | deploys scalingo set-key
```

`set-key` tauscht das Token einmal bei `auth.scalingo.com` ein und speichert es nur dann im Schlüsselbund (`deploy-center-scalingo`), wenn das klappt. `SCALINGO_API_TOKEN` in der Umgebung gewinnt vor dem Schlüsselbund. Das Token und das kurzlebige Bearer-Token, das es dafür gibt, gehen über stdin an curl, nie als Argument.

## Push-Deploys abschalten

```bash
deploys scalingo autodeploy-off <app>
```

Das schaltet das automatische Deployment des verknüpften Repositorys ab (`--all` für jede App). `git push` an Scalingo deployt weiterhin: So schiebst du zu Scalingo selbst. Wieder einschalten kannst du es in den Deployment-Einstellungen der App im Dashboard.

## Von Hand deployen

```bash
deploys scalingo deploy <app> --yes
```

Das ist ein manuelles Deployment des Branches des verknüpften Repositorys. Eine App ohne verknüpftes Repository deployt man mit `git push`; von hier lässt sie sich nicht starten. `--sha`, `--preview`, `--no-cache`, Abbrechen und Zurückrollen gibt es nicht; sie werden abgelehnt, bevor etwas gesendet wird.

## Weitere Befehle

`deploys scalingo list`, `deploys scalingo latest <app>`, `deploys logs <app>` (die Ausgabe des neuesten Deployments), `deploys scalingo doctor`, `deploys scalingo url <app>`.

## Grenzen und Ratenlimits

Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach dem Go-Client und der CLI von Scalingo geschrieben und mit Fixtures getestet; ein Feldname braucht beim ersten Einsatz also vielleicht eine kleine Korrektur. Gelistet werden deine eigenen Apps und die deiner Organisationen. Der Live-Commit stammt aus dem neuesten erfolgreichen der letzten 20 Deployments, wenn dessen Referenz ein voller Commit-Hash ist. Der Doctor meldet `expiresAt` und `rateLimit` als `null`.

## Rückgängig machen

Schalte das Auto-Deploy im Dashboard wieder ein. Widerrufe dort das Token oder entferne den Schlüsselbund-Eintrag `deploy-center-scalingo`, und führ `deploys providers disable scalingo` aus.
