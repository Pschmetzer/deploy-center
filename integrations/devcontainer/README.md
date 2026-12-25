# Dev container feature: deploys

[Deutsch](README.de.md)

Puts the `deploys` command line (and `jq`, which it needs) into a dev container, for GitHub Codespaces, VS Code Dev
Containers and other tools that read `devcontainer.json`. It downloads the CLI of a release and checks it against the
release's `checksums.txt`; a wrong checksum installs nothing.

The feature is not in a registry yet, so copy the folder [`deploys/`](deploys/) into your repo as `.devcontainer/deploys/`:

```json
{
  "image": "mcr.microsoft.com/devcontainers/base:bookworm",
  "features": { "./deploys": { "version": "latest" } }
}
```

| Option | Default | |
|---|---|---|
| `version` | `latest` | A release like `0.18.0`. Pin one, so a rebuild gets the same CLI. |

Keys come from the environment, for Codespaces as secrets: `VERCEL_TOKEN`, `RENDER_API_KEY`, `GH_TOKEN` and so on
([docs/PROVIDERS.md](../../docs/PROVIDERS.md)). Vercel also needs its own CLI (`npm install -g vercel`). Then
`deploys doctor` shows what is connected and `deploys changed` what waits.

It works on images with `apt-get`, `apk` or `dnf`. The install script is tested in this repo with a made-up release; it
has not been tried in a real Codespace.
