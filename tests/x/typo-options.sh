#!/bin/bash
# A mistyped option is a usage error (exit 2), not something these commands pass over or take for a project.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/bin"; for x in gh vercel curl; do printf '#!/bin/bash\necho "%s $*" >> "%s/called"\nexit 1\n' "$x" "$tmp" > "$tmp/bin/$x"; done; chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" DEPLOYS_JOURNAL="$tmp/journal.jsonl"
rc() { cli "$@" >/dev/null 2>&1; echo $?; }
for c in "config --refersh" "config exprot" "github-budget --jsn" "triggers --nonsuch" "unlock --nonsuch"; do expect "$c: exit 2" "$(rc $c)" 2; done
expect "nothing was asked for them" "$(cat "$tmp/called" 2>/dev/null)" ""
has "the message names the option" "$(cli triggers --nonsuch 2>&1)" "Unknown option --nonsuch"

expect "lock --for 2h web: refused" "$(rc lock --for 2h web "release day")" 2
expect "lock --for 2h web: no project called --for is locked" "$(cli lock --json | jq -c .)" "{}"
expect "lock web --for 2h: locks web" "$(rc lock web "release day" --for 2h; cli lock --json | jq -c keys)" $'0\n["web"]'
expect "unlock web" "$(rc unlock web; cli lock --json | jq -c .)" $'0\n{}'
lf="$(grep -rl '{}' "$DEPLOYS_CONFIG" --include='*lock*' | head -n 1)"; echo '{"--for":{"reason":"2h web","at":"2026-01-02T03:04:05Z","by":"dev"}}' > "${lf:-/dev/null}"
expect "unlock --for: a lock from before the fix can be opened" "$(rc unlock --for; cli lock --json | jq -c .)" $'0\n{}'
expect "config --json still answers" "$(cli config --json 2>/dev/null | jq -r type)" object
expect "config --refresh --json still answers" "$(cli config --refresh --json 2>/dev/null | jq -r type)" object
exit "$fails"
