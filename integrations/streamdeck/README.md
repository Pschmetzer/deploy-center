# Stream Deck

[Deutsch](README.de.md)

Keys for an Elgato Stream Deck that show the deploy counts and open Deploy Center. Read-only: **a key never deploys**.

`deploys-key.sh` prints one short text per key, from the cache of [`prompt/deploys-prompt.sh`](../prompt/), so a key never
waits for the network:

| Command | Prints |
|---|---|
| `deploys-key.sh failed` | `✗2`, or `✓` when nothing failed |
| `deploys-key.sh building` | `⚙1`, or `–` |
| `deploys-key.sh waiting` | `⏳3`, or `✓` |
| `deploys-key.sh all` | the whole segment (`✗1 ⚙1 ⏳3`), or `✓` |
| `deploys-key.sh open` | nothing; opens Deploy Center (`deploycenter://`) |

## Set up

1. Use a Stream Deck plugin that shows a command's output as the key title (for example a "run script and show output"
   plugin from the Stream Deck store, set to refresh every minute or so).
2. Give each key one command with the full path, e.g. `/path/to/deploy-center/integrations/streamdeck/deploys-key.sh failed`.
3. For a key that opens the app, use the plugin's "Open" action with `deploys-key.sh open`, or the built-in Open action
   with the URL `deploycenter://`.

A deploy stays a click in the app (or a command with `--yes`): there is no key for it on purpose.

Env: `DEPLOYS_PROMPT_DIR`, `DEPLOYS_PROMPT_TTL`, `DEPLOYS` as for the prompt segment.
