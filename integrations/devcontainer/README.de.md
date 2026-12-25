# Dev-Container-Funktion: deploys

Die deutsche Fassung von [README.md](README.md).

Bringt die Kommandozeile `deploys` (und `jq`, das sie braucht) in einen Dev Container, für GitHub Codespaces, VS Code Dev
Containers und andere Werkzeuge, die `devcontainer.json` lesen. Sie lädt die CLI eines Release und prüft sie gegen die
`checksums.txt` des Release; bei einer falschen Prüfsumme wird nichts installiert.

Die Funktion liegt noch in keiner Registry. Kopiere deshalb den Ordner [`deploys/`](deploys/) als `.devcontainer/deploys/` in
dein Repo:

```json
{
  "image": "mcr.microsoft.com/devcontainers/base:bookworm",
  "features": { "./deploys": { "version": "latest" } }
}
```

| Option | Standard | |
|---|---|---|
| `version` | `latest` | Ein Release wie `0.18.0`. Lege eines fest, damit ein Neubau dieselbe CLI bekommt. |

Schlüssel kommen aus der Umgebung, bei Codespaces als Secrets: `VERCEL_TOKEN`, `RENDER_API_KEY`, `GH_TOKEN` und so weiter
([docs/PROVIDERS.md](../../docs/PROVIDERS.md)). Vercel braucht zusätzlich seine eigene CLI (`npm install -g vercel`). Danach
zeigt `deploys doctor`, was verbunden ist, und `deploys changed`, was wartet.

Es läuft auf Images mit `apt-get`, `apk` oder `dnf`. Das Installationsskript wird in diesem Repo mit einem erfundenen Release
getestet; in einem echten Codespace wurde es noch nicht ausprobiert.
