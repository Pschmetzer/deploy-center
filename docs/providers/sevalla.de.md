# Sevalla in Deploy Center

Sevalla baut eine Anwendung bei jedem Push, solange ihr Schalter **Automatic deployment** an ist. Deploy Center listet deine Anwendungen, schaltet den Schalter aus, damit nichts von selbst baut, und startet einen Deploy, wenn du es sagst. Das Application Hosting von Kinsta ist heute Sevalla, das ist also auch der Weg für Anwendungen, die du bei Kinsta hattest.

## Was du brauchst

Einen Sevalla-API-Schlüssel, der Anwendungen und ihre Deployments lesen und ändern darf.

## Einschalten

```bash
deploys providers enable sevalla
pbpaste | deploys sevalla set-key
```

`SEVALLA_API_TOKEN` in der Umgebung geht auch. Der Schlüssel liegt im Schlüsselbund-Eintrag `deploy-center-sevalla` und wird nie als Argument übergeben.

## Push-Deploys ausschalten

```bash
deploys sevalla autodeploy-off <anwendung> --yes
deploys sevalla autodeploy-off --all --yes
deploys sevalla autodeploy-on --all --dry-run
```

Das setzt nur das Feld `auto_deploy` der Anwendung. `autodeploy-on --all` schaltet genau die Anwendungen ein, die dieses Werkzeug ausgeschaltet hat. Anwendungen aus einem öffentlichen Repository oder einem Docker-Image haben den Schalter nicht.

## Von Hand deployen

```bash
deploys sevalla deploy <anwendung> --yes
deploys sevalla deploy <anwendung> --sha <volle Commit-Id> --yes
deploys sevalla deploy <anwendung> --no-cache --yes
```

Ohne `--sha` baut Sevalla den neuesten Commit des Standard-Branches der Anwendung.

## Abbrechen, zurückrollen, Logs

```bash
deploys sevalla cancel <anwendung> --yes
deploys sevalla rollback <anwendung> --yes
deploys sevalla logs <anwendung> [zeilen] [<deployment-id>]
deploys sevalla logs <anwendung> [zeilen] --runtime
```

Zurückgerollt wird wie bei Sevalla selbst: auf das neueste erfolgreiche Deployment eines anderen Commits, mit dessen Build. Ein anderes Ziel lässt sich nicht wählen.

## Weitere Befehle

`deploys sevalla list`, `latest`, `url`, `doctor` und `deploys history <anwendung>`.

## Grenzen und Rate Limits

Nur Anwendungen: statische Sites, Datenbanken und Preview-Apps werden nicht gelistet. Eine Liste kostet drei Anfragen je Anwendung, gelesen werden höchstens 2000 Anwendungen. `history` und das Rollback-Ziel sehen die neuesten 25 Deployments. Nicht an einem echten Konto geprüft: nach der veröffentlichten API-Beschreibung von Sevalla geschrieben und mit Fixtures getestet.

## Rückgängig

`deploys sevalla autodeploy-on --all --yes` schaltet das automatische Deployment wieder ein. Lösche den API-Schlüssel in Sevalla oder den Schlüsselbund-Eintrag `deploy-center-sevalla` und führe `deploys providers disable sevalla` aus.
