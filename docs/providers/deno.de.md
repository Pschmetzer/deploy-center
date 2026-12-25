# Deno Deploy in Deploy Center

Deno Deploy baut aus seiner GitHub-Anbindung (oder `deno deploy` in deiner CI). Deploy Center zeigt die Apps einer Organisation mit ihrer neuesten Revision, den Verlauf, das Build-Log und kann einen noch laufenden Build abbrechen. Es **kann nichts starten und nichts zurückrollen**: Die öffentliche API nimmt für ein neues Deploy nur hochgeladene Dateien und hat keinen Aufruf, der dein Repo baut, eine Revision neu deployt oder hochstuft.

Es spricht die API des neuen Deno Deploy (`console.deno.com/api/v2`). Deploy Classic und seine v1-API, die frühere Fassungen dieses Anbieters nutzten, sind abgeschaltet. **Noch nicht an einem echten Konto erprobt**: geschrieben nach dem offiziellen SDK von Deno und mit nachgestellten Antworten getestet.

## Was du brauchst

Ein Organisations-Token aus der Deno-Deploy-Konsole. Das Token nennt die Organisation. Damit die Konsolen-Links auf deine Apps zeigen, setze zusätzlich den Namen der Organisation: `DENO_DEPLOY_ORG` oder `{"org":"<name>"}` in `~/.config/deploys/deno.json`. Eine alte Organisations-ID (UUID) vom früheren Anbieter kann weg.

## Einschalten

```bash
deploys providers enable deno
```

```bash
pbpaste | deploys deno set-key
```

`set-key` probiert das Token zuerst an der API aus und speichert es nur dann im Schlüsselbund (`deploy-center-deno`), wenn Deno Deploy es annimmt. `DENO_DEPLOY_TOKEN` in der Umgebung gewinnt vor dem Schlüsselbund. Das Token geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Nicht möglich. Die Git-Anbindung änderst du in der Konsole; `deploys deno autodeploy-off` sagt das und sendet nichts.

## Deploys

`deploys deploy` und `deploys rollback` werden für Deno Deploy abgelehnt und senden nichts. Pushe auf den Branch, führe `deno deploy` aus oder stufe in der Konsole eine frühere Revision hoch.

## Weitere Befehle

`deploys deno list`, `deploys deno latest <app>`, `deploys deno status <app> <Revisions-ID>`, `deploys history <app>`, `deploys logs <app>` (das Build-Log), `deploys cancel <app> <Revisions-ID>`, `deploys deno doctor`, `deploys deno url <app> [--dashboard]`.

## Grenzen

Die Liste zeigt die neueste Revision, das kann eine Vorschau sein; die Revisionsliste der API nennt weder Branch noch Commit, deshalb gibt es keine Zahl wartender Commits. Die Adresse ist die Produktions-Domain, eine eigene zuerst. Der Doctor meldet `expiresAt` und `rateLimit` als `null`.

## Rückgängig machen

Bei Deno Deploy ändert sich nichts außer einem Build, den du abbrichst. Widerrufe das Token in der Konsole oder entferne den Schlüsselbund-Eintrag `deploy-center-deno`, und führe `deploys providers disable deno` aus.
