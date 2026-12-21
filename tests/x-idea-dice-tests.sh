#!/bin/bash
# deploys idea-dice: rolls from a made-up idea file.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
cat > "$tmp/ideas.md" <<'MD'
# Ideas
- [x] Done thing: already shipped (Aufwand S)
- [Feature] [P2] Small one: a small thing (Aufwand S)
- [Feature] [P2] Another small: also small (effort S)
- [Feature] [P3] Big one: a big thing (Aufwand L)
Not a list line (Aufwand S)
MD
expect "only small, open ideas" "$(lib x_idea_dice_main "$tmp/ideas.md" --seed 0 --json | jq -c '[.open, .pool, .title]')" '[3,2,"Small one"]'
expect "the seed moves the roll" "$(lib x_idea_dice_main "$tmp/ideas.md" --seed 1 --json | jq -r .title)" "Another small"
expect "--any includes the big one" "$(lib x_idea_dice_main "$tmp/ideas.md" --seed 2 --any --json | jq -r .title)" "Big one"
expect "same seed, same idea" "$(lib x_idea_dice_main "$tmp/ideas.md" --seed 5)" "$(lib x_idea_dice_main "$tmp/ideas.md" --seed 5)"
printf '# none\n- [x] a\n' > "$tmp/empty.md"
expect "nothing open" "$(lib x_idea_dice_main "$tmp/empty.md")" "No open idea in these files."
expect "a missing file" "$(lib x_idea_dice_main "$tmp/nope.md" >/dev/null 2>&1; echo $?)" "1"
exit "$fails"
