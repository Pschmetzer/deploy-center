# gh deploys

[Deutsch](README.de.md)

`deploys` as a [GitHub CLI](https://cli.github.com) extension, for people who already live in `gh`:
`gh deploys changed`, `gh deploys explain example-web`, `gh deploys deploy example-web --yes`. Every argument goes
to `deploys` unchanged, so the docs of the CLI ([docs/CLI.md](../../docs/CLI.md)) hold for it too. It adds no
command of its own and starts nothing by itself; the journal notes its starts with `source: gh`.

It needs the `deploys` CLI (Homebrew, `install.sh` or the Mac app): on `PATH`, in `DEPLOYS_BIN`, or inside
Deploy Center.app.

```bash
git clone https://github.com/Pschmetzer/deploy-center.git
cd deploy-center/integrations/gh-extension
gh extension install .
gh deploys changed
```

`gh extension remove deploys` takes it away again.
