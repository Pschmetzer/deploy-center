# Spickzettel

Die Befehle einer normalen Woche auf einer Seite. Auf der Website lässt sie sich im Browser drucken oder als PDF sichern. Alle Befehle: [CLI.de.md](CLI.de.md).

## Schauen (ändert nichts)

| Befehl | Was er zeigt |
| --- | --- |
| `deploys changed` | was auf GitHub liegt, aber nicht live ist, je Projekt |
| `deploys changed --why` | warum es wartet, und der nächste Schritt |
| `deploys plan` | was ein Deploy von allem starten würde, mit Schätzung |
| `deploys status` | was läuft, was fehlschlug, was live ist |
| `deploys history <projekt>` | seine letzten Deploys |
| `deploys risk <projekt>` | Migrationen, Env-Dateien und Lockfiles in dem, was wartet |
| `deploys notes <projekt>` | Release Notes zu dem, was wartet |
| `deploys open <projekt>` | seine Seite (`--dashboard`, `--repo`) |

## Deployen

| Befehl | Was er tut |
| --- | --- |
| `deploys deploy <projekt> --wait` | ein Projekt, und folgt ihm, bis es live ist |
| `deploys deploy-changed` | zeigt, was er deployen würde; startet nichts |
| `deploys deploy-changed --yes --when-green` | alles, was sich geändert hat und dessen CI grün ist |
| `deploys cancel <projekt>` | bricht einen laufenden Build ab |
| `deploys rollback <projekt> --dry-run` | nennt den Deploy, zu dem es zurückginge; ohne `--dry-run` geht es zurück |

## Wenn etwas rot ist

| Befehl | Was er tut |
| --- | --- |
| `deploys logs <projekt> --errors` | die Stelle um den ersten Fehler |
| `deploys failing` | jedes Projekt, dessen neuester Build fehlschlug |
| `deploys doctor --text` | deine Werkzeuge, Logins und Schlüssel |
| `deploys env-diff <projekt>` | Variablennamen in Produktion, die der Vorschau fehlen, und umgekehrt |

## Auto-Deploy und Sperrzeiten

| Befehl | Was er tut |
| --- | --- |
| `deploys vercel autodeploy-off --all` | Pushes bauen nicht mehr (auch `render`) |
| `deploys vercel autodeploy-on <projekt>` | für ein Projekt wieder an |
| `deploys guard schedule on` | schaltet es überall wieder ab, wo es zurückkommt |
| `deploys freeze add fri 15:00` | keine Deploys ab Freitag 15:00 |

## Bei jedem Befehl

`--json` für Skripte, `deploys help <befehl>` für die Optionen, `deploys exit-codes` für die Bedeutung eines Exit-Codes.
