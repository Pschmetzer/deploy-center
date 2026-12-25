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
# A name two hosts share is offered as platform:name too; an unsafe one never. `names` stays a list of projects.
( . lib/names.sh; file_lock() { return 1; }; CONFIG_DIR="$DEPLOYS_CONFIG"
  echo '[{"name":"web"},{"name":"api"},{"name":"$(x)"}]' | remember_names vercel
  echo '[{"name":"web"},{"name":"$(x)"}]' | remember_names render )
expect "names: projects only" "$(tr '\n' ' ' < "$DEPLOYS_CONFIG/names")" "api web "
expect "shared names with their platform" "$(tr '\n' ' ' < "$DEPLOYS_CONFIG/names-shared")" "render:web vercel:web "
printf '%s\n' "$b" > "$tmp/c.bash"
comp() { DEPLOYS_COMPLETION_REFRESH=0 bash -c '. "$1"; shift; COMP_WORDS=("$@"); COMP_CWORD=$(($# - 1)); _deploys; echo "${COMPREPLY[*]}"' _ "$tmp/c.bash" "$@"; }
expect "bash: names and shared names" "$(comp deploys deploy "")" "api web render:web vercel:web"
expect "bash: a platform typed" "$(comp deploys deploy ver)" "vercel:web"
expect "bash: right after the colon, names only" "$(comp deploys deploy vercel :)" "api web"
expect "bash: after the colon the platform is not doubled" "$(comp deploys deploy vercel : we)" "web"
exit "$fails"
