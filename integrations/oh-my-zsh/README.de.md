# Plugin für oh-my-zsh

[English](README.md)

Tab-Vervollständigung für [`deploys`](../../README-CLI.de.md) und drei Aliasse, die nur lesen: `dps` (`deploys changed`),
`dpp` (`deploys plan`) und `dpw` (`deploys why`). Nichts davon startet einen Build.

```bash
git clone --depth 1 https://github.com/Pschmetzer/deploy-center ~/.deploy-center
ln -s ~/.deploy-center/integrations/oh-my-zsh/deploys "${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/plugins/deploys"
```

Trage dann `deploys` bei `plugins=(…)` in `~/.zshrc` ein und öffne ein neues Terminal. Ohne oh-my-zsh lädst du die
`.plugin.zsh`-Datei nach `compinit` mit `source`. Ohne `deploys` im `PATH` tut das Plugin nichts.
