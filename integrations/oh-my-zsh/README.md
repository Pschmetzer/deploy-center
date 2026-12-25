# oh-my-zsh plugin

[Deutsch](README.de.md)

Tab completion for [`deploys`](../../README-CLI.md) and three read-only aliases: `dps` (`deploys changed`), `dpp`
(`deploys plan`) and `dpw` (`deploys why`). Nothing here starts a build.

```bash
git clone --depth 1 https://github.com/Pschmetzer/deploy-center ~/.deploy-center
ln -s ~/.deploy-center/integrations/oh-my-zsh/deploys "${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/plugins/deploys"
```

Then add `deploys` to `plugins=(…)` in `~/.zshrc` and open a new terminal. Without oh-my-zsh, `source` the
`.plugin.zsh` file after `compinit`. The plugin does nothing when `deploys` is not on your `PATH`.
