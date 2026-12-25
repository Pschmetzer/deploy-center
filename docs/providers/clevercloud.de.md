# Clever Cloud in Deploy Center

Clever Cloud baut, was du in das Git-Remote einer Anwendung pushst oder in ein verknüpftes GitHub-Repository. Deploy Center zeigt deine Anwendungen und die deiner Organisationen mit dem Zustand ihres neuesten Deployments und kann **von Hand ein Deployment starten**: vom Commit, den Clever Cloud hat, oder von einem anderen, den es schon bekommen hat. Es lädt nie Code hoch.

## Was du brauchst

Ein Clever-Cloud-API-Token. Die CLI Clever Tools macht eines (sie fragt nach deinem Kontopasswort; ein Token gilt höchstens ein Jahr):

```bash
clever tokens create deploy-center
```

Das Token darf, was dein Konto darf. Es wird an Clever Clouds API Bridge benutzt, `api-bridge.clever-cloud.com`.

## Einschalten

```bash
deploys providers enable clevercloud
```

```bash
pbpaste | deploys clevercloud set-key
```

`set-key` probiert das Token zuerst an der API aus und speichert es nur dann im Schlüsselbund (`deploy-center-clevercloud`), wenn Clever Cloud es annimmt. `CC_API_TOKEN` in der Umgebung gewinnt vor dem Schlüsselbund. Das Token geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Nicht möglich. Ein Push ins Clever-Cloud-Remote (oder in ein verknüpftes GitHub-Repository) startet ein Deployment; `deploys clevercloud autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys clevercloud deploy <anwendung> --yes
deploys clevercloud deploy <anwendung> --sha <volle Commit-ID> --yes
deploys clevercloud deploy <anwendung> --no-cache --yes
```

Eine Anwendung sprichst du mit ihrem Namen oder ihrer ID (`app_…`) an. `--sha` nimmt alle 40 Zeichen eines Commits, den Clever Cloud schon hat. `--no-cache` baut ohne Build-Cache. Die ID des neuen Deployments ist die Deploy-ID: `deploys clevercloud status <anwendung> <deployment-id>` verfolgt es (`WIP` baut, `OK` ist fertig, `FAIL` fehlgeschlagen, `CANCELLED` abgebrochen). `--preview` und Rollback werden abgelehnt, bevor etwas gesendet wird. Zurück gehst du, indem du den früheren Commit mit `--sha` deployst.

## Weitere Befehle

```bash
deploys clevercloud cancel <anwendung> <deployment-id>
```

Abbrechen lässt sich nur ein Deployment, das noch läuft. Build-Logs werden von hier nicht gelesen: Nimm die Console oder `clever logs`.

`deploys clevercloud list`, `deploys clevercloud latest <anwendung>`, `deploys history <anwendung>`, `deploys clevercloud doctor`, `deploys clevercloud url <anwendung>`.

## Grenzen und Ratenlimits

Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Die Liste liest die Kontoübersicht, eine Anwendungsliste je Eigentümer (höchstens 100 Organisationen) und die letzten 10 Einträge der Deployment-Historie jeder Anwendung. Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach Clever Clouds eigenen Clients (`@clevercloud/client`, `clever-tools`) geschrieben und mit Fixtures getestet; ein Feldname braucht beim ersten Einsatz also vielleicht eine kleine Korrektur.

## Rückgängig machen

Auf Clever Cloud wurde nichts geändert außer einem Deployment, das du gestartet oder abgebrochen hast. Widerrufe das Token (`clever tokens revoke <id>`), entferne den Schlüsselbund-Eintrag `deploy-center-clevercloud` und führ `deploys providers disable clevercloud` aus.
