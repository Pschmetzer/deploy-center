# deploys im Dev-Container oder Codespace

[English](README.md)

Ein Dev-Container-Feature, das den Befehl `deploys` installiert. So zeigt auch ein Codespace oder ein Dev-Container unter
Linux oder Windows, was gemergt, aber nicht live ist. Es nutzt die `install.sh` der Website, die den Download gegen die
Prüfsummen des Releases prüft. Fehlen im Image `bash`, `curl`, `jq`, `git` oder `column`, installiert es sie (Debian,
Ubuntu, Alpine).

## Installieren

Das Feature liegt in keiner Registry, kopiere es also in dein Repository:

```bash
mkdir -p .devcontainer/deploys
cd .devcontainer/deploys
base=https://raw.githubusercontent.com/Pschmetzer/deploy-center/main/integrations/devcontainer
curl -fsSLO "$base/devcontainer-feature.json"
curl -fsSLO "$base/install.sh"
```

und nenne den Ordner in `.devcontainer/devcontainer.json`:

```json
{
  "image": "mcr.microsoft.com/devcontainers/base:ubuntu",
  "features": {
    "ghcr.io/devcontainers/features/github-cli:1": {},
    "./deploys": { "version": "latest" }
  }
}
```

Baue den Container neu und probiere `deploys doctor`. Ohne das Feature erledigt eine Zeile dasselbe nach jedem Neubau:
`"postCreateCommand": "curl -fsSL https://deploycenter.app/install.sh | sh"`.

## Optionen

| Option | Standard | Was sie tut |
|---|---|---|
| `version` | `latest` | ein Release der CLI, zum Beispiel `0.18.0` |
| `sha256` | leer | die SHA-256, die das Archiv haben muss; mit `version` zusammen legt sie den Download fest |

## Schlüssel

Im Image wird nichts gespeichert. Gib dem Container die Schlüssel als Umgebungsvariablen, in Codespaces als
[Codespaces-Secrets](https://docs.github.com/en/codespaces/managing-your-codespaces/managing-your-account-specific-secrets-for-github-codespaces):
`VERCEL_TOKEN`, `RENDER_API_KEY`, `GH_TOKEN` und die anderer Hosts, siehe [Schlüssel und Tokens](../../docs/KEYS.md).

`deploys` fragt vor einem Deploy nach oder braucht `--yes`, wie überall. Zeitpläne brauchen launchd oder cron, und ein
Codespace hält an, wenn er nicht benutzt wird: Nimm dafür einen Server oder CI.
