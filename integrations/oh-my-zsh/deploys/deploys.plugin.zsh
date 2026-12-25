# oh-my-zsh plugin for deploys (Deploy Center): tab completion and three short aliases, all read-only.
# Nothing here starts a build. It works without oh-my-zsh too: `source` this file after `compinit`.
if (( $+commands[deploys] )); then
  # The completion script of the installed deploys, so it always fits that version.
  eval "$(deploys completion zsh)"
  alias dps='deploys changed'
  alias dpp='deploys plan'
  alias dpw='deploys why'
fi
