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

## Deployen

```bash
deploys render deploy <service>              # der neueste Commit des Service-Branches
deploys render deploy <service> --sha <commit>
```

Es gibt kein `--preview`: Vorschauen macht Render selbst, aus Pull Requests. `deploys render previews <service>` listet sie (neueste zuerst, mit der Pull-Request-Nummer aus dem Namen der Vorschau, Branch, Adresse und Stand), und `deploys preview-links` und `stale-previews` zeigen sie mit. Es liest nur. Noch nicht an einem echten Konto erprobt.

## Weitere Befehle

| Befehl | Was er tut |
| --- | --- |
| `deploys render list` | die Services, ob ein Push sie deployt (`off`, wenn nicht), und das neueste Deploy |
| `deploys render status <service-id> <deploy-id>` | ein Deploy, über die IDs `srv-…` und `dep-…`; `deploys watch <service>` verfolgt das neueste |
| `deploys logs <service> [zeilen] [--runtime]` | das Ende des neuesten Build-Logs oder das Log des laufenden Service |
| `deploys render rollback <service>` | zurück auf das Deploy vor dem aktuellen |
| `deploys cancel <service> <deploy-id>` | hält einen laufenden Deploy an (`deploys render cancel` nimmt statt des Namens die `srv-…`-ID) |
| `deploys render restart <dienst> [--yes]` | den laufenden Dienst neu starten, ohne Build (nur mit `--yes`; ohne sagt er, was er täte) |
| `deploys render resume <dienst> [--yes]` | einen pausierten Dienst wieder an; Render berechnet ihn ab dann wieder |
| `deploys render run-cron <cron job> [--yes]` | einen Lauf eines Cron-Jobs jetzt, außerhalb seines Plans |
| `deploys render blueprints [--json]` | jedes Blueprint, und ob es jeden Push seiner `render.yaml` selbst anwendet |
| `deploys render blueprint-sync <blueprint> off` | stoppt bei einem Blueprint das automatische Anwenden (`on --yes` schaltet es wieder ein) |
| `deploys render env-groups [--json]` | Umgebungsgruppen und die verbundenen Services (Werte werden nicht gelesen oder gezeigt) |

Ein Blueprint mit Auto-Sync kann Services ändern und deployen, auch wenn deren eigenes Auto-Deploy aus ist.
Blueprints und Umgebungsgruppen folgen der veröffentlichten API von Render und sind nicht an einem echten Konto erprobt.

## Rückgängig machen

```bash
deploys render autodeploy-on <service>       # oder --all: Auto-Deploy "On Commit"
```

Oder im Dashboard: Service → Settings → Build & Deploy → Auto-Deploy → On Commit. Den gespeicherten Schlüssel entfernst du mit
`security delete-generic-password -s deploy-center-render`. Mehr: [AUTO-DEPLOY.de.md](../AUTO-DEPLOY.de.md),
[TROUBLESHOOTING.de.md](../TROUBLESHOOTING.de.md#render).
