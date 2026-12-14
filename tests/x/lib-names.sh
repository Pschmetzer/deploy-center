#!/bin/bash
# Every function name is defined once across deploys and lib/*.sh: they are all sourced into one shell, so a second
# cc_from (lib/x-cache-check.sh and lib/x-cost-centers.sh had one each) silently replaces the first, and one command
# runs the other's code. A name defined at the start of a line counts; the guarded fallbacks (`declare -F f || f() …`) do not.
. "$(dirname "$0")/lib.sh"
set +e
dups="$(for f in deploys lib/*.sh; do sed -nE 's/^([A-Za-z_][A-Za-z0-9_]*)\(\).*/\1/p' "$f" | sort -u | sed "s|\$| $f|"; done \
  | sort | awk '{ c[$1]++; w[$1] = w[$1] " " $2 } END { for (k in c) if (c[k] > 1) print k ":" w[k] }' | sort)"
expect "no function is defined in two files" "$dups" ""
# The check itself finds one.
mkdir -p "$tmp/lib"; printf 'dup_one() { :; }\n' > "$tmp/lib/a.sh"; printf 'dup_one() { :; }\n' > "$tmp/lib/b.sh"
found="$(for f in "$tmp"/lib/*.sh; do sed -nE 's/^([A-Za-z_][A-Za-z0-9_]*)\(\).*/\1/p' "$f" | sed "s|\$| $f|"; done | awk '{ c[$1]++ } END { for (k in c) if (c[k] > 1) print k }')"
expect "a name in two files is found" "$found" "dup_one"
exit "$fails"
