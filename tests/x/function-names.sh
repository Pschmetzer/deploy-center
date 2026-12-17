#!/bin/bash
# deploys, lib/ and providers/ share one shell: a function defined in two files is silently replaced by whichever
# is sourced last (cc_from of cache-check and cost-centers once broke `deploys cache-check`). Every name is defined once.
. "$(dirname "$0")/lib.sh"

# _deploys is the completion function inside the zsh and bash scripts lib/completion.sh prints (two heredocs).
dups="$(grep -HoE '^[a-zA-Z_][a-zA-Z0-9_]*\(\) *\{' deploys lib/*.sh providers/*.sh | sed 's/() *{$//; s/ *{$//' \
  | awk -F: '$2 != "_deploys" {print $2 " " $1}' | sort -u | awk '{n[$1]++; f[$1] = f[$1] " " $2} END {for (k in n) if (n[k] > 1) print k ":" f[k]}' | sort)"
expect "no function is defined in two files" "$dups" ""

# the check itself: a second definition of a lib/ function in another file is found
mkdir -p "$tmp/t/lib"; printf 'foo() {\n  :\n}\n' > "$tmp/t/lib/a.sh"; printf 'foo() { :; }\n' > "$tmp/t/lib/b.sh"
got="$(cd "$tmp/t" && grep -HoE '^[a-zA-Z_][a-zA-Z0-9_]*\(\) *\{' lib/*.sh | sed 's/() *{$//; s/ *{$//' \
  | awk -F: '{print $2 " " $1}' | sort -u | awk '{n[$1]++} END {for (k in n) if (n[k] > 1) print k}')"
expect "a name in two files is found" "$got" "foo"

exit "$fails"
