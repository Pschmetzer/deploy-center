# deploys in a dev container or Codespace

[Deutsch](README.de.md)

A dev container feature that installs the `deploys` command, so a Codespace or a dev container on Linux or Windows can
show what is merged but not live. It uses the website's `install.sh`, which checks the download against the release's
checksums. It installs `bash`, `curl`, `jq`, `git` and `column` when the image lacks them (Debian, Ubuntu, Alpine).

## Install

The feature is not published in a registry, so copy it into your repository:

```bash
mkdir -p .devcontainer/deploys
cd .devcontainer/deploys
base=https://raw.githubusercontent.com/Pschmetzer/deploy-center/main/integrations/devcontainer
curl -fsSLO "$base/devcontainer-feature.json"
curl -fsSLO "$base/install.sh"
```

and name the folder in `.devcontainer/devcontainer.json`:

```json
{
  "image": "mcr.microsoft.com/devcontainers/base:ubuntu",
  "features": {
    "ghcr.io/devcontainers/features/github-cli:1": {},
    "./deploys": { "version": "latest" }
  }
}
```

Rebuild the container, then try `deploys doctor`. Without the feature, one line does the same after each rebuild:
`"postCreateCommand": "curl -fsSL https://deploycenter.app/install.sh | sh"`.

## Options

| Option | Default | What it does |
|---|---|---|
| `version` | `latest` | a release of the CLI, for example `0.18.0` |
| `sha256` | empty | the SHA-256 the tarball must have; set it together with `version` to pin the download |

## Keys

Nothing is stored in the image. Give the container the keys as environment variables, in Codespaces as
[Codespaces secrets](https://docs.github.com/en/codespaces/managing-your-codespaces/managing-your-account-specific-secrets-for-github-codespaces):
`VERCEL_TOKEN`, `RENDER_API_KEY`, `GH_TOKEN` and the ones of other hosts, see [keys and tokens](../../docs/KEYS.md).

`deploys` asks before it deploys, or needs `--yes`, as everywhere. Schedules need launchd or cron, and a Codespace stops
when it is idle: use a server or CI for those.
