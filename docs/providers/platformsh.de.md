# Platform.sh in Deploy Center

Platform.sh (heute Upsun) baut, was du in das Git-Repository eines Projekts pushst. Deploy Center zeigt deine Projekte mit dem Zustand des neuesten Deploys ihrer Produktionsumgebung (der Standard-Branch) und kann diese Umgebung **von Hand neu deployen**. Ein Redeploy nimmt den Code, den die Umgebung schon hat: Es baut nie einen anderen Commit und lädt nie Code hoch.

## Was du brauchst

Ein API-Token aus der Console (My profile, API tokens). Das Token darf, was dein Konto darf. Deploy Center tauscht es bei `auth.upsun.com` gegen ein kurzlebiges Zugriffstoken und spricht mit `api.upsun.com`; das Zugriffstoken bleibt für einen Befehl im Speicher und wird nirgends hingeschrieben.

## Einschalten

```bash
deploys providers enable platformsh
```

```bash
pbpaste | deploys platformsh set-key
```

`set-key` meldet sich zuerst mit dem Token an und speichert es nur dann im Schlüsselbund (`deploy-center-platformsh`), wenn das klappt. `PLATFORMSH_CLI_TOKEN` oder `UPSUN_CLI_TOKEN` in der Umgebung gewinnt vor dem Schlüsselbund. Beide Tokens gehen über stdin an curl, nie als Argument. `PLATFORMSH_API` und `PLATFORMSH_AUTH` setzen andere Adressen (nur `https://`).

## Push-Deploys abschalten

Nicht möglich. Ein Push ins Projekt (oder dessen Quell-Integration) startet einen Build; `deploys platformsh autodeploy-off` sagt das und schickt nichts.

## Von Hand deployen

```bash
deploys platformsh deploy <projekt> --yes
```

Ein Projekt sprichst du mit seinem Titel oder seiner ID an. Zuerst wird die Produktionsumgebung gelesen; bietet sie kein Redeploy an (nicht aktiv, oder deine Rolle erlaubt es nicht), wird nichts gestartet. Die ID der neuen Aktivität ist die Deploy-ID: `deploys platformsh status <projekt> <aktivitäts-id>` verfolgt sie (`pending` wartet, `in_progress` baut, `complete` mit `success` ist fertig, mit `failure` fehlgeschlagen, `cancelled` abgebrochen). `--sha`, `--preview`, `--no-cache` und Rollback werden abgelehnt, bevor etwas gesendet wird.

## Weitere Befehle

```bash
deploys platformsh cancel <projekt> <aktivitäts-id>
deploys platformsh logs <projekt> [zeilen] [<aktivitäts-id>]
```

`cancel` geht, solange die Aktivität es anbietet. `logs` zeigt das Ende des Logs einer Aktivität, ohne ID das des neuesten Deploys. Das Log einer noch laufenden Aktivität kann länger dauern als die 30 Sekunden, die darauf gewartet wird.

`deploys platformsh list`, `deploys platformsh latest <projekt>`, `deploys history <projekt>`, `deploys platformsh doctor`, `deploys platformsh url <projekt>`.

## Grenzen und Ratenlimits

Jeder Befehl meldet sich einmal an; einem Build zu folgen, meldet sich also bei jeder Abfrage an. Die Liste liest die Projektliste (höchstens 20 Seiten) und drei Dokumente je Projekt. Der Doctor meldet `expiresAt` und `rateLimit` als `null`. Nicht an einem echten Konto geprüft: Dieser Anbieter ist nach dem Quelltext der eigenen Clients von Platform.sh und Upsun geschrieben und mit Fixtures getestet; ein Feldname braucht beim ersten Einsatz also vielleicht eine kleine Korrektur.

## Rückgängig machen

Auf Platform.sh wurde nichts geändert außer einem Redeploy, das du gestartet, oder einer Aktivität, die du abgebrochen hast. Lösche das Token in der Console oder entferne den Schlüsselbund-Eintrag `deploy-center-platformsh` und führ `deploys providers disable platformsh` aus.
