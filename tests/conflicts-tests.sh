#!/bin/bash
# Tests for `deploys conflicts` (lib/x-conflicts.sh): pull requests that share files, the noted conflicts of the last
# weeks (hot) and the task that splits a file (split). A stand-in gh and routine; no network. Run: tests/conflicts-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NOTIFY=0 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
D="$PWD/deploys"

pr() {  # pr <number> <file>...
  local n="$1" f files=""; shift
  for f in "$@"; do files="$files${files:+,}{\"path\":\"$f\",\"additions\":$n,\"deletions\":0}"; done
  printf '{"number":%s,"title":"PR %s","url":"u%s","baseRefName":"main","repository":{"nameWithOwner":"acme/shop"},"files":{"totalCount":%s,"nodes":[%s]}}' "$n" "$n" "$n" "$#" "$files"
}
answer() { local IFS=,; printf '{"data":{"search":{"nodes":[%s]}}}' "$*" > "$tmp/prs.json"; }
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
case "\$*" in *graphql*) cat "$tmp/prs.json" ;; *) exit 0 ;; esac
SH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH" DEPLOYS_TESTING=1

export DEPLOYS_NOW=1000000000
expect "nothing noted yet" "$("$D" conflicts hot --json | jq -c '[.total, .files]')" '[0,[]]'
answer "$(pr 1 Store.swift routes.ts a.md)" "$(pr 2 Store.swift routes.ts)" "$(pr 3 Store.swift b.md c.md)" "$(pr 4 b.md c.md a.md)"
expect "conflicts: the list as before" "$("$D" conflicts --json | jq -r '.[0].repo')" acme/shop
"$D" conflicts >/dev/null   # seen again: counts once
h="$("$D" conflicts hot --json)"
# Store.swift: 1-2, 1-3, 2-3; routes.ts: 1-2; a.md: 1-4; b.md: 3-4; c.md: 3-4
expect "every file and pair counts once" "$(jq .total <<<"$h")" 7
expect "three files, the worst first" "$(jq -r '[.files[] | "\(.file):\(.conflicts)"] | join(" ")' <<<"$h")" "Store.swift:3 a.md:1 b.md:1"
expect "their share" "$(jq .share <<<"$h")" 71
expect "the sentence" "$("$D" conflicts hot | head -1)" "These 3 files cause 71 % of the conflicts of the last 30 days (7 in all):"
expect "another repo: nothing" "$("$D" conflicts hot --repo acme/other --json | jq .total)" 0
export DEPLOYS_NOW=$((1000000000 + 40 * 86400))
expect "older than 30 days: left out" "$("$D" conflicts hot --json | jq .total)" 0
expect "--days 60 still has it" "$("$D" conflicts hot --days 60 --json | jq .total)" 7
export DEPLOYS_NOW=$((1000000000 + 100 * 86400)); answer; "$D" conflicts >/dev/null
expect "older than 90 days: dropped from the log" "$(jq '.entries | length' "$DEPLOYS_CONFIG/conflict-log.json")" 0

# --- split: only with --yes, and it hands a task to dispatch ---
"$D" conflicts split acme/shop src/Store.swift >/dev/null 2>&1; expect "split without --yes: exit 2" "$?" 2
"$D" conflicts split acme/shop 'a"; rm x' --yes >/dev/null 2>&1; expect "split: an odd path is refused" "$?" 2
expect "nothing saved by those" "$([ -e "$DEPLOYS_CONFIG/dispatch-own.json" ] && echo saved || echo none)" none
"$D" conflicts split acme/shop 'src/app/[id]/page.tsx' --yes >/dev/null 2>&1
expect "split: the task waits for room" "$("$D" dispatch waiting --json | jq -r '[.[0].repo, (.[0].text | startswith("Split the file \"src/app/[id]/page.tsx\""))] | join(" ")')" "acme/shop true"

if [ "$fails" = 0 ]; then echo "all tests passed"; else echo "$fails failed"; exit 1; fi
