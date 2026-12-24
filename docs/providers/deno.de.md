# Deno Deploy in Deploy Center

Deno Deploy baut über seine GitHub-Integration (oder `deployctl` in deinem CI). Deploy Center zeigt die Projekte einer Organisation mit ihrem neuesten Deployment und kann **dieses Deployment als Produktion neu deployen**. Es baut nie einen anderen Commit und lädt nie Code hoch.

> **Eingestellt: nicht mehr neu einrichten.** Dieser Anbieter spricht nur `api.deno.com/v1`, die API von Deno Deploy Classic. Deno hat [angekündigt](https://docs.deno.com/deploy/migration_guide/), dass Classic und seine v1-API am 20. Juli 2026 abgeschaltet werden, rechne also damit, dass jeder Aufruf scheitert, und dass Deno Deploy insgesamt im April 2027 endet. Projekte im neuen Deno Deploy sind hier nie erschienen.

## Was du brauchst

Ein Organization Access Token aus dem Deno-Deploy-Dashboard und die ID dieser Organisation (die UUID in der Adresse des Dashboards). Das Token muss Projekte und Deployments lesen und neu deployen dürfen.

Die Organisation setzt du mit `DENO_DEPLOY_ORG` oder mit `{"org":"<id>"}` in `~/.config/deploys/deno.json`.

## Einschalten

```bash
deploys providers enable deno
```

```bash
pbpaste | deploys deno set-key
```

`set-key` probiert das Token zuerst an der API aus und speichert es nur dann im Schlüsselbund (`deploy-center-deno`), wenn Deno Deploy es annimmt. `DENO_DEPLOY_TOKEN` in der Umgebung gewinnt vor dem Schlüsselbund. Das Token geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Nicht möglich. Die Git-Integration änderst du im Dashboard; `deploys deno autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys deno deploy <project> --yes
```

Das deployt das neueste Deployment des Produktions-Branches des Projekts neu als Produktion, nie das eines Vorschau-Branches. Die API von Deno nennt diesen Branch nicht: Er ist `main` (oder `master`, wenn nur dieser Deployments hat) oder was `{"branches":{"<project>":"<branch>"}}` in `deno.json` im Konfigurationsordner sagt. Ein Deployment ohne Branch (`deployctl`) zählt. Die Deploy-ID ist das neue Deployment; `deploys deno status <project> <deployment id>` verfolgt es: `pending` zählt als Bauen, `success` als fertig, `failed` als fehlgeschlagen. `--sha`, `--preview`, `--no-cache` und Abbrechen werden abgelehnt, bevor etwas gesendet wird. `deploys rollback <project>` setzt den neuesten früheren erfolgreichen Deploy des Produktions-Branches live (`--dry-run` nennt ihn; auch mit angegebener Deployment-ID), `deploys logs <project>` zeigt das Build-Log des neuesten Deployments.

## Weitere Befehle

`deploys deno list`, `deploys deno latest <project>`, `deploys deno doctor`, `deploys deno url <project> [--dashboard]`.

## Grenzen und Ratenlimits

Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach der API-Referenz geschrieben und mit Fixtures getestet; Feldnamen brauchen beim ersten Einsatz also vielleicht eine kleine Korrektur. Die "letzte Änderung" eines Projekts ist die Zeit, zu der sein neuestes Deployment angelegt wurde.

## Rückgängig machen

Auf Deno Deploy wurde nichts geändert außer einem neuen Deploy. Widerrufe das Token im Dashboard oder entferne den Schlüsselbund-Eintrag `deploy-center-deno`, und führ `deploys providers disable deno` aus.
