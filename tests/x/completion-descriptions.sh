#!/bin/bash
# Tab completion shows a line about each command in zsh and fish (lib/completion.sh completion_described).
. "$(dirname "$0")/lib.sh"
set +e
z="$(cli completion zsh)"; f="$(cli completion fish)"; b="$(cli completion bash)"
has "zsh uses _describe" "$z" "_describe -t commands"
has "zsh: a command with its line" "$z" "'status:what is building or failed'"
has "fish: the same with -d" "$f" "-n __fish_use_subcommand -a 'status' -d 'what is building or failed'"
has "a provider has one too" "$z" "'render:Render: its own commands'"
expect "nothing a shell would read in a description" "$(grep -o "dcmds=(.*); _describe" <<<"$z" | grep -cE '[$`\\]')" "0"
expect "bash has none" "$(grep -c 'what is building or failed' <<<"$b")" "0"
if command -v zsh >/dev/null 2>&1; then printf '%s\n' "$z" > "$tmp/c.zsh"; zsh -n "$tmp/c.zsh"; expect "zsh -n" "$?" "0"; fi
if command -v fish >/dev/null 2>&1; then printf '%s\n' "$f" > "$tmp/c.fish"; fish --no-execute "$tmp/c.fish"; expect "fish --no-execute" "$?" "0"; fi
exit "$fails"
