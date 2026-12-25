# Fly.io in Deploy Center

Ein Push baut bei Fly.io nur über einen Workflow mit `fly deploy` oder über die GitHub-Anbindung im Dashboard. Deploy Center kann keins davon abschalten: Ändere den Workflow oder schalte Auto-Deploy in den Deployment-Einstellungen der App im Dashboard aus. Deploy Center zeigt deine Apps und den Zustand ihrer Maschinen und kann **die laufenden Maschinen neu starten**, mit dem Image, das sie schon haben. Es baut oder lädt nie Code hoch und nimmt nie einen Commit.

## Was du brauchst

Ein Fly.io-Token, das die Apps einer Organisation lesen und ihre Maschinen neu starten darf (ein Org-Token oder ein Deploy-Token für eine App). So legst du eins an:

```bash
fly tokens create org
```

Die Organisation nennst du mit `FLY_ORG` (Standard `personal`) oder mit `{"org":"my-org"}` in `~/.config/deploys/fly.json`. Die Machines-API unter `api.machines.dev` listet Apps je Organisation.

## Einschalten

```bash
deploys providers enable fly
```

```bash
pbpaste | deploys fly set-key
```

`set-key` probiert das Token zuerst an der API aus und speichert es nur dann im Schlüsselbund (`deploy-center-fly`), wenn Fly.io es annimmt. `FLY_API_TOKEN` in der Umgebung gewinnt vor dem Schlüsselbund. Das Token geht über stdin an curl, nie als Argument.

## Push-Deploys abschalten

Nicht aus Deploy Center heraus. `deploys fly autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys fly deploy <app> --yes
```

Das startet jede **laufende** Maschine der App neu, eine nach der anderen und ohne Pause dazwischen (gestoppte Maschinen bleiben gestoppt: Autostop ist bei Fly normal). Sind alle Maschinen gestoppt oder angehalten, startet der Deploy sie stattdessen (ein Start, kein Neustart; abgestürzte bleiben, wie sie sind); eine ruhende App gilt also nicht als pausiert. Mit nur einer Maschine ist die App während des Neustarts nicht erreichbar. Die Deploy-ID ist die erste Maschine; `deploys fly status <app> <machine id>` verfolgt ihren Zustand: `created`, `starting` und `replacing` zählen als Bauen, `started` und `stopped` als fertig, `failed` als fehlgeschlagen.

Neuen Code bringst du mit `fly deploy` (oder deinem CI) raus. `--sha`, `--preview`, `--no-cache`, Abbrechen, Zurückrollen und Logs gibt es hier nicht; sie werden abgelehnt, bevor etwas gesendet wird (dafür gibt es `fly releases` und `fly logs -a <app>`).

## Weitere Befehle

`deploys fly list`, `deploys fly latest <app>`, `deploys fly doctor`, `deploys fly url <app> [--dashboard]`.

## Grenzen und Ratenlimits

Die Machines-API antwortet je Organisation; der Doctor meldet `expiresAt` und `rateLimit` als `null`, weil Fly.io beides nicht in einer Form schickt, die hier gelesen wird. Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach der API-Referenz geschrieben und mit Fixtures getestet. Die "letzte Änderung" einer App ist das neueste `updated_at` ihrer Maschinen, und `lastMsg` zeigt die Release-Version aus den Metadaten der Maschine, wenn Fly.io sie setzt.

## Rückgängig machen

Auf Fly.io wurde nichts geändert außer Neustarts von Maschinen. Lösch das Token mit `fly tokens` oder entferne den Schlüsselbund-Eintrag `deploy-center-fly`, und schalte den Anbieter mit `deploys providers disable fly` aus.
