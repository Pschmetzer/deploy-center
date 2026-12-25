# Deno Deploy in Deploy Center

Deno Deploy baut über seine GitHub-Anbindung (oder `deno deploy` in der CI). Deploy Center listet die Apps deiner Organisation mit der neuesten Revision, zeigt Build-Logs und kann **einen Build abbrechen**. Es startet nichts: Denos v2-API hat keinen Aufruf, der eine vorhandene Revision neu ausrollt oder befördert.

> Geschrieben nach Denos eigenem Client (`@deno/sandbox` 0.13.2) und mit Fixtures getestet, **nicht mit einem echten Konto geprüft**. Die ältere Deploy-Classic-API, die Deploy Center vorher nutzte, sollte laut Ankündigung am 20. Juli 2026 abgeschaltet werden.

## Was du brauchst

Ein Organisations-Token (`ddo_…`) aus der Deno-Deploy-Konsole. Eine andere Token-Art braucht zusätzlich die Organisation: `DENO_DEPLOY_ORG` setzen oder `{"org":"<id>"}` in `~/.config/deploys/deno.json`.

## Einschalten

```bash
deploys providers enable deno
pbpaste | deploys deno set-key
```

`set-key` probiert das Token erst gegen die API und speichert es nur dann im Schlüsselbund (`deploy-center-deno`), wenn Deno Deploy es annimmt. `DENO_DEPLOY_TOKEN` in der Umgebung hat Vorrang. Das Token geht über stdin an curl, nie als Argument.

## Befehle

`deploys deno list`, `deploys deno latest <app>`, `deploys deno status <app> <revision id>`, `deploys deno logs <app> [Zeilen] [revision id]`, `deploys deno cancel <app> <revision id>`, `deploys deno history <app>`, `deploys deno url <app>`, `deploys deno doctor`.

Eine Revision ist `queued`, `building`, `succeeded` (zählt als fertig), `failed` oder `skipped` (zählt als abgebrochen). Die API sagt nicht, aus welchem Branch eine Revision stammt, „neueste“ kann also ein Vorschau-Build sein. `deploy`, `rollback`, Auto-Deploy ausschalten, `--sha` und Vorschauen werden abgelehnt, bevor etwas gesendet wird: nimm `deno deploy` oder die Konsole.

## Grenzen und Ratenlimits

Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Die Adresse einer App ist die Domain ihrer Production-Timeline, falls sie eine hat.

## Rückgängig

Deploy Center ändert bei Deno Deploy nichts außer einem Abbruch, den du verlangst. Widerrufe das Token in der Konsole oder entferne den Schlüsselbund-Eintrag `deploy-center-deno` und führe `deploys providers disable deno` aus.
