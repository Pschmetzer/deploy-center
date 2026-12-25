# Render

Standardmäßig an. `deploys` spricht mit deinem eigenen Schlüssel mit der Render-API.

## Was es dir spart: ein Deploy pro Push

Ein Render-Service mit Auto-Deploy deployt bei jedem Push auf seinen Branch. Steht es auf Off, tut ein Push nichts, und du
deployst, wenn du es entscheidest. Der Service bleibt mit seinem Repository verbunden.

## Einrichten

Lege unter dashboard.render.com → Account Settings → API Keys einen API-Schlüssel an, dann:

```bash
pbpaste | deploys render set-key
```

Der Schlüssel landet im macOS-Schlüsselbund (Eintrag `deploy-center-render`). Auf einem Server oder in CI setzt du stattdessen
`RENDER_API_KEY`.

## Auto-Deploy ausschalten

```bash
deploys render autodeploy-off <service>      # oder --all
```

Das stellt Auto-Deploy des Service auf Off. Kommen deine Services aus einem Blueprint mit Auto-Sync, setz zusätzlich
`autoDeployTrigger: off` an jeden Service in `render.yaml`, sonst kann der nächste Sync es wieder einschalten. Cron-Jobs
bleiben außen vor: Einen manuellen Deploy eines Cron-Jobs lehnt Render ab.

Du kannst auch den Auto-Sync des Blueprints selbst ausschalten:

```bash
deploys render blueprints                  # Name, Auto-Sync, Branch, ID
deploys render blueprint-off <Name>        # --dry-run sagt nur, was passieren würde
```

Ein Push wendet `render.yaml` dann nicht mehr an: andere Änderungen in der Datei warten, bis du im Dashboard
synchronisierst. Wieder einschalten kannst du Auto-Sync im Dashboard. Noch nicht an einem echten Render-Konto geprüft.

## Deployen

```bash
deploys render deploy <service>              # der neueste Commit des Service-Branches
deploys render deploy <service> --sha <commit>
```

Render hat hier keine Vorschau-Deploys, deshalb gibt es kein `--preview`.

## Weitere Befehle

| Befehl | Was er tut |
| --- | --- |
| `deploys render previews <dienst>` | die Pull-Request-Vorschauen eines Dienstes (JSON, liest nur); `preview-links`, `review-queue` und `stale-previews` zeigen sie mit an |
| `deploys render list` | die Services, ob ein Push sie deployt (`off`, wenn nicht), und das neueste Deploy |
| `deploys render status <service-id> <deploy-id>` | ein Deploy, über die IDs `srv-…` und `dep-…`; `deploys watch <service>` verfolgt das neueste |
| `deploys logs <service> [zeilen] [--runtime]` | das Ende des neuesten Build-Logs oder das Log des laufenden Service |
| `deploys render rollback <service>` | zurück auf das Deploy vor dem aktuellen |
| `deploys cancel <service> <deploy-id>` | hält einen laufenden Deploy an (`deploys render cancel` nimmt statt des Namens die `srv-…`-ID) |
| `deploys render restart <dienst> [--yes]` | den laufenden Dienst neu starten, ohne Build (nur mit `--yes`; ohne sagt er, was er täte) |
| `deploys render resume <dienst> [--yes]` | einen pausierten Dienst wieder an; Render berechnet ihn ab dann wieder |
| `deploys render run-cron <cron job> [--yes]` | einen Lauf eines Cron-Jobs jetzt, außerhalb seines Plans |

## Rückgängig machen

```bash
deploys render autodeploy-on <service>       # oder --all: Auto-Deploy "On Commit"
```

Oder im Dashboard: Service → Settings → Build & Deploy → Auto-Deploy → On Commit. Den gespeicherten Schlüssel entfernst du mit
`security delete-generic-password -s deploy-center-render`. Mehr: [AUTO-DEPLOY.de.md](../AUTO-DEPLOY.de.md),
[TROUBLESHOOTING.de.md](../TROUBLESHOOTING.de.md#render).
