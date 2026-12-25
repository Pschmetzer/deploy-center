# Spickzettel

Die Befehle von `deploys` für jeden Tag auf einem Blatt. Drucke die Seite (oder sichere sie als PDF) aus dem Browser. Was einen Build startet oder etwas ändert, braucht dich: einen Befehl mit `--yes` oder deine Antwort auf die Frage. Alle Befehle: `deploys --help` und die [Befehlsübersicht](CLI.de.md).

## Nachsehen (startet nichts)

```bash
deploys changed  # gemergt, noch nicht live
deploys changed --why  # ... und warum jedes wartet
deploys plan  # dasselbe mit den Kosten je Build
deploys status --watch  # was baut oder fehlschlug
deploys list  # alle Projekte aller Plattformen
deploys why <p>  # warum ein Projekt nicht live ist
deploys diff <p>  # Commits und Dateien, die noch nicht live sind
deploys history <p>  # die letzten Deploys
deploys logs <p> --errors  # der erste Fehler des neuesten Builds
deploys timeline  # was passiert ist, Tag für Tag
deploys is-live '#12'  # ist dieser Pull Request live?
```

## Deployen und zurück

```bash
deploys deploy <p> --wait  # ein Projekt, verfolgt bis live
deploys deploy-changed  # zeigt, was starten würde
deploys deploy-changed --yes  # startet alle davon
deploys follow  # das eben Gestartete verfolgen
deploys rollback <p> --dry-run  # zu welchem Deploy es zurückginge
deploys rollback <p>  # zurück zum Deploy davor
deploys cancel <p>  # laufenden Build stoppen
deploys verify <p>  # antwortet die Seite?
```

## Auto-Deploy und Sperren

```bash
deploys vercel autodeploy-off --all  # ein Push baut nichts
deploys vercel autodeploy-on <p>  # ein Push baut wieder
deploys render autodeploy-off --all  # dasselbe bei Render
deploys autodeploy allow all <p> 2  # für zwei Stunden an
deploys lock <p> "warum" --for 2h  # bis dahin kein Start
deploys unlock <p>  # wieder öffnen
deploys freeze add fri 15:00  # ab Freitag 15:00 zu
```

## Kosten und Fehler

```bash
deploys costs 30  # Vercel-Kosten der letzten 30 Tage
deploys simulate  # Auto-Deploy gegen einmal am Tag
deploys autofix --dry-run  # was an Claude ginge
deploys schedule daily 09:00  # einmal am Tag deployen
```

## Einrichtung und Prüfen

```bash
deploys doctor --text  # Werkzeuge und Logins, mit Lösung
deploys creds  # gehen die Schlüssel, wie alt
deploys certs  # bald ablaufende TLS-Zertifikate
deploys providers  # Plattformen an und aus
deploys config --diff  # was dieser Rechner ändert
deploys journal verify  # ist der Verlauf unversehrt?
```

`<p>` ist der Name eines Projekts, oder `<plattform>:<name>`, wenn zwei so heißen. Für Skripte: `--json` bei den meisten Befehlen, die etwas auflisten.
