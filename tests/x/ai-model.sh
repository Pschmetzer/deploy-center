#!/bin/bash
# `deploys ai model`: newer Claude models are taken (lib/aimodel.sh).
# Run: bash tests/x/ai-model.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

expect "ai model: a newer id is taken and used, with a note" "$(bash ./deploys ai model claude-next-9 2>&1 | grep -c 'does not know claude-next-9\|set to claude-next-9'),$(bash ./deploys ai model --json | jq -r '[.model, .questions.ship] | join(" ")')" "2,claude-next-9 claude-next-9"
expect "ai model: anything else is refused" "$(for m in gpt-x 'claude-../x' claude- 'claude-a b'; do bash ./deploys ai model "$m" >/dev/null 2>&1; printf '%s' "$?"; done)" 1111
echo
[ "$fails" = 0 ] && echo "All tests of ai model passed." || { echo "$fails failed."; exit 1; }
