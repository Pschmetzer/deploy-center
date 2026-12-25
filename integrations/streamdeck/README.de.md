# Stream Deck

[English](README.md)

Tasten für ein Elgato Stream Deck, auf zwei Arten: das [Plugin](plugin/) mit "Wartet (n)", "Fehler (n)" und einer
Deploy-Taste, die zwei Drücke braucht, oder das Skript darunter, das nur liest und **nie deployt**.

## Plugin

| Taste | Was sie tut |
|---|---|
| Wartet (n) | Wie viele Projekte Commits haben, die nicht live sind (`deploys changed --json`; `?`, wenn nicht alle lesbar waren). Druck: öffnet Deploy Center. |
| Fehler (n) | Wie viele fehlgeschlagen sind (`deploys failing --json`). Druck: öffnet Deploy Center. |
| Deploy … | In den Einstellungen das Projekt setzen (`vercel:app-web`). Der erste Druck liest nur und zeigt "Nochmal: Deploy 3". Ein zweiter Druck innerhalb von 10 Sekunden startet, mit dem beim ersten Druck gesehenen Commit, wo die Plattform einen annimmt. Wartet nichts oder ist es nicht lesbar, wird nichts scharf. |

Für diesen Start gelten die Regeln der CLI (Deploy-Fenster, Freigaben, Beobachter-Modus). Bauen und verknüpfen (Stream
Deck 7.1 oder neuer, zum Bauen Node 22 oder neuer):

```bash
cd integrations/streamdeck/plugin && npm ci && npm run build
npx @elgato/cli link app.deploycenter.streamdeck.sdPlugin
```

Hier geprüft: die Tastenlogik (`npm test`) und das gebaute Plugin gegen Attrappen von Stream Deck und CLI. Nicht geprüft:
auf einem Gerät mit der Stream-Deck-App.

## Skript

`deploys-key.sh` gibt je Taste einen kurzen Text aus, aus dem Cache von [`prompt/deploys-prompt.sh`](../prompt/); eine Taste
wartet also nie aufs Netz:

| Befehl | Zeigt |
|---|---|
| `deploys-key.sh failed` | `✗2`, oder `✓`, wenn nichts fehlschlug |
| `deploys-key.sh building` | `⚙1`, oder `–` |
| `deploys-key.sh waiting` | `⏳3`, oder `✓` |
| `deploys-key.sh all` | den ganzen Baustein (`✗1 ⚙1 ⏳3`), oder `✓` |
| `deploys-key.sh open` | nichts; öffnet Deploy Center (`deploycenter://`) |

## Einrichten

1. Ein Stream-Deck-Plugin nehmen, das die Ausgabe eines Befehls als Tastentitel zeigt (etwa ein „Skript ausführen und
   Ausgabe zeigen“-Plugin aus dem Stream-Deck-Store, etwa jede Minute aktualisiert).
2. Jeder Taste einen Befehl mit vollem Pfad geben, z. B. `/pfad/zu/deploy-center/integrations/streamdeck/deploys-key.sh failed`.
3. Für eine Taste, die die App öffnet: die Aktion „Öffnen“ des Plugins mit `deploys-key.sh open`, oder die eingebaute
   Aktion „Öffnen“ mit der URL `deploycenter://`.

Ein Deploy bleibt ein Klick in der App (oder ein Befehl mit `--yes`): Dafür gibt es absichtlich keine Taste.

Umgebung: `DEPLOYS_PROMPT_DIR`, `DEPLOYS_PROMPT_TTL`, `DEPLOYS` wie beim Prompt-Baustein.
