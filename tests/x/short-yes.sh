#!/bin/bash
# -y is --yes everywhere (the dispatcher in deploys), except in words that belong to another command.
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
printf '%s\n' 'x_echo_args_main() { echo "$*"; }' '# x-command: echo-args | prints its words | deploys echo-args' > "$inst/lib/x-echo-args.sh"
run() { bash "$inst/deploys" "$@" 2>&1; }
expect "-y reaches a command as --yes" "$(run echo-args shop -y)" "shop --yes"
expect "--yes stays" "$(run echo-args shop --yes)" "shop --yes"
expect "after -- the words are untouched" "$(run echo-args -- -y)" "-y"
expect "the value of an option is untouched" "$(run echo-args --note -y)" "--note -y"
expect "a command for perf gate keeps its -y, without -- too" "$(run perf gate --fail-open --light echo -y 2>/dev/null)" "-y"
o="$(run purge shop -y)"; case "$o" in *"Unknown option"*) fail "purge takes -y" "$o" ;; *) ok "purge takes -y" ;; esac
o="$(run trial start -y)"; case "$o" in *"Usage:"*) fail "trial takes -y" "$o" ;; *) ok "trial takes -y" ;; esac
exit "$fails"
