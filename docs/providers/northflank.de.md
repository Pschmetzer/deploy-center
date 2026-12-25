# Northflank in Deploy Center

Northflank baut kombinierte Services aus Git. Deploy Center zeigt die Services all deiner Projekte mit dem Zustand ihres neuesten Builds und kann **einen Build starten**, vom Branch eines Services oder von einem bestimmten Commit. Es lädt nie Code hoch. Ein Service, der nur ein Image ausführt, hat keinen Build: Er wird gelistet, ist aber nicht deploybar.

## Was du brauchst

Ein Northflank-API-Token (Team settings, API) mit den Rechten, Projekte, Services und Builds zu lesen und einen Build zu starten.

## Einschalten

```bash
deploys providers enable northflank
```

```bash
pbpaste | deploys northflank set-key
```

`set-key` probiert das Token zuerst an der API aus und speichert es nur dann im Schlüsselbund (`deploy-center-northflank`), wenn Northflank es annimmt. `NORTHFLANK_TOKEN` in der Umgebung gewinnt vor dem Schlüsselbund. Das Token geht über stdin an curl, nie als Argument.

## Seitenadresse

Der erste öffentliche HTTP-Port liefert die Adresse: eine eigene Domain darauf, sonst sein `code.run`-Name (nicht, wenn dieses Routing abgeschaltet ist). Damit greifen `verify`, Zertifikats-, DNS- und Seiten-Checks. Dafür werden die Ports jedes Dienstes einmal zusätzlich gelesen (`GET …/services/{id}/ports`).

## Wartende Commits und gemeinsame Regeln

Git-Adresse und Branch des Dienstes werden gelesen (ein Lesevorgang mehr je Combined Service), damit `deploys changed` den Branch mit dem laufenden Commit vergleicht. Damit gelten die gemeinsamen Regeln des Repositorys (`deploy-center.json`: Freigaben, Beobachter, Sperrzeiten) auch für diese Dienste, und ein Deploy wird abgelehnt, wenn das Repository nicht gelesen werden kann (`gh` oder `glab` einrichten; `--force "warum"` geht daran vorbei).

## Push-Deploys abschalten

Nicht möglich. Die Build-Regeln eines Services änderst du in der Northflank-Konsole; `deploys northflank autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys northflank deploy <project>/<service> --yes
deploys northflank deploy <project>/<service> --sha <commit> --yes
```

Einen Service sprichst du als `<project>/<service>` an (beides Slugs). Der Service wird zuerst gelesen (sein Branch, sein Typ), dann wird ein Build gestartet. Die ID des neuen Builds ist die Deploy-ID: `deploys northflank status <project>/<service> <build id>` verfolgt ihn (`PENDING` wartet, `IN_PROGRESS` baut, `SUCCESS` ist fertig, `FAILURE` fehlgeschlagen, `CANCELLED` abgebrochen). `--preview`, `--no-cache` und Rollback werden abgelehnt, bevor etwas gesendet wird.

## Abbrechen und Logs

```bash
deploys northflank cancel <projekt>/<dienst> <build-id>
deploys northflank logs <projekt>/<dienst> [zeilen] [<build-id>]
```

`cancel` bricht einen Build ab, der noch wartet oder läuft (der Token braucht das Recht dazu). `logs` zeigt das Ende des Build-Logs, ohne ID das des neuesten Builds (Recht: Observability ansehen).

## Weitere Befehle

`deploys northflank list`, `deploys northflank latest <project>/<service>`, `deploys northflank doctor`, `deploys northflank url <project>/<service>`.

## Grenzen und Ratenlimits

Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Listen werden Seite für Seite gelesen (100 Einträge, dem Cursor folgend, höchstens 20 Seiten). Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach der API-Referenz geschrieben und mit Fixtures getestet; ein Feldname braucht beim ersten Einsatz also vielleicht eine kleine Korrektur.

## Rückgängig machen

Auf Northflank wurde nichts geändert außer einem Build, den du gestartet hast. Widerrufe das Token in der Konsole oder entferne den Schlüsselbund-Eintrag `deploy-center-northflank`, und führ `deploys providers disable northflank` aus.
