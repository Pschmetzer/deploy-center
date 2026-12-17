# Stream Deck

[English](README.md)

Tasten für ein Elgato Stream Deck, die die Deploy-Zahlen zeigen und Deploy Center öffnen. Nur lesend: **Eine Taste deployt nie**.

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
