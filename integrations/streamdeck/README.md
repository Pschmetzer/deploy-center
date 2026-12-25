# Stream Deck

[Deutsch](README.de.md)

Keys for an Elgato Stream Deck, in two ways: the [plugin](plugin/) with "Waiting (n)", "Failed (n)" and a deploy key that
needs two presses, or the read-only script below, which **never deploys**.

## Plugin

| Key | What it does |
|---|---|
| Waiting (n) | How many projects have commits that are not live (`deploys changed --json`; `?` when not all could be read). Press: opens Deploy Center. |
| Failed (n) | How many failed (`deploys failing --json`). Press: opens Deploy Center. |
| Deploy … | Set the project (`vercel:app-web`) in its settings. The first press only reads and shows "Again to deploy 3". A second press within 10 seconds starts it, with the commit seen at the first press where the platform takes one. Nothing waiting or unreadable: nothing is armed. |

The CLI's own rules (deploy window, approvals, observer mode) apply to that start. Build and link it (Stream Deck 7.1
or newer, Node 22 or newer to build):

```bash
cd integrations/streamdeck/plugin && npm ci && npm run build
npx @elgato/cli link app.deploycenter.streamdeck.sdPlugin
```

Tested here: the key logic (`npm test`) and the built plugin against a stand-in Stream Deck and CLI. Not tested: on a
device with the Stream Deck app.

## Script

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
