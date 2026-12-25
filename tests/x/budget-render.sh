#!/bin/bash
# budget_spent (lib/plan.sh): Vercel billing plus Render's build minutes at your price.
. "$(dirname "$0")/lib.sh"
set +e
CONFIG_DIR="$tmp/c"; mkdir -p "$CONFIG_DIR"
die() { echo "$*" >&2; exit 1; }
utc_today() { echo 2026-12-20; }
keychain_broken() { return 1; }
. lib/savings.sh; . lib/plan.sh
render_ready() { return 0; }
vercel_ready() { return 0; }
render_services() { echo '[{"id":"srv-a","name":"atlas"}]'; }
budget_vercel_spent() { echo '{"spentUsd":3}'; }
# 10 and 20 minutes this month, one of last month, one still running
B='{"full":true,"oldestAt":1795000000,"built":[{"at":1797000000,"min":10},{"at":1797100000,"min":20},{"at":1795000000,"min":500},{"at":1797200000,"min":null}]}'
sv_builds() { echo "$B"; }
expect "no price: Vercel only" "$(budget_spent)" '{"spentUsd":3}'
export DEPLOYS_RENDER_USD_PER_MIN=0.1
expect "Render's minutes of this month are added" "$(budget_spent)" '{"spentUsd":6,"renderUsd":3}'
vercel_ready() { return 1; }
budget_vercel_spent() { echo '{"spentUsd":null,"why":"Vercel billing could not be read"}'; }
expect "Render alone, no Vercel token" "$(budget_spent)" '{"spentUsd":3,"renderUsd":3}'
vercel_ready() { return 0; }
expect "Vercel unreadable: unknown" "$(budget_spent | jq .spentUsd)" null
budget_vercel_spent() { echo '{"spentUsd":3}'; }
B='{"error":"Render deploys could not be read"}'
expect "Render unreadable: unknown, with the reason" "$(budget_spent | jq -c '[.spentUsd, .why]')" '[null,"Render deploys could not be read"]'
B='{"full":false,"oldestAt":1797000000,"built":[{"at":1797000000,"min":1}]}'
expect "more builds than one page this month: unknown" "$(budget_spent | jq .spentUsd)" null
[ "$fails" = 0 ] && echo "budget-render: all ok"; exit "$fails"
