# gh deploys

[English](README.md)

`deploys` als Erweiterung der [GitHub CLI](https://cli.github.com), für alle, die ohnehin in `gh` arbeiten:
`gh deploys changed`, `gh deploys explain example-web`, `gh deploys deploy example-web --yes`. Jedes Argument geht
unverändert an `deploys`, die Doku des CLI ([docs/CLI.de.md](../../docs/CLI.de.md)) gilt also auch hier. Es bringt
keinen eigenen Befehl mit und startet nichts von selbst; das Journal vermerkt seine Starts mit `source: gh`.

Es braucht das `deploys`-CLI (Homebrew, `install.sh` oder die Mac-App): im `PATH`, in `DEPLOYS_BIN` oder in
Deploy Center.app.

```bash
git clone https://github.com/Pschmetzer/deploy-center.git
cd deploy-center/integrations/gh-extension
gh extension install .
gh deploys changed
```

`gh extension remove deploys` entfernt es wieder.
