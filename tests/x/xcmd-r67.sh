#!/bin/bash
# Round 67 (docs/IDEEN-67.md): clean --docker, forecast, recovery, export, timeline --platform, claude accounts, digest.
# Health CI rows: tests/health-tests.sh. Stand-ins only; nothing is deployed, pruned or pushed.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# clean --docker: a prune that fails does not end the clean before its journal line.
printf '#!/bin/sh\ncase "$1" in info) exit 0;; builder) echo "a prune operation is already running" >&2; exit 1;; image) echo "Total reclaimed space: 0B"; exit 0;; esac\n' > "$tmp/docker"
chmod +x "$tmp/docker"
o="$(DEPLOYS_DOCKER_BIN="$tmp/docker" strict 'clean_docker; echo "after the docker step"' 2>&1)"
has "clean --docker: a failed prune goes on" "$o" "after the docker step"
has "clean --docker: and says so" "$o" "Docker build cache: not pruned this time."

# forecast: a damaged budget.json is named, not exit 5 without a word.
printf '{"monthlyUsd": 50' > "$tmp/budget.json"
o="$(strict 'load_savings 2>/dev/null || true; BUDGET="$1"; budget_spent() { echo "{\"spentUsd\":null}"; }; forecast_main' "$tmp/budget.json" 2>&1)"; rc=$?
expect "forecast: a damaged budget is an error (exit 1)" "$rc" "1"
has "forecast: and names the file" "$o" "budget.json could not be read"

# forecast: one deploy is "deploy".
# (the JSON in a variable: bash 3.2 brace-expands {a,b} written inside "$( )")
export FC='{"spentUsd":null,"projectedUsd":null,"limitUsd":null,"warning":null,"day":3,"uncertain":true,"projects":[{"platform":"Vercel","name":"web","deploys":1,"estimateUsd":null}]}'
expect "forecast: plural" "$(strict 'forecast_print <<<"$FC"' | grep -c 'web: 1 deploy$')" "1"

# recovery: only the T of the time goes, not the first T of the line.
r='{"days":30,"project":null,"outages":1,"recovered":0,"open":1,"medianSeconds":null,"projects":[{"name":"Tracker","platform":"Vercel","recovered":0,"open":1,"medianSeconds":null,"longestSeconds":null,"openSince":"2026-12-14T14:00:00Z"}]}'
expect "recovery: the name keeps its T" "$(strict 'recovery_print' <<<"$r" | tail -n 1)" "    Tracker (Vercel): 0 recovered, OPEN since 2026-12-14 14:00"

# export: an empty detail at the end does not hide every other detail.
expect "export: an empty last detail" "$(strict 'export_mask_details' <<<'[{"detail":"Build failed"},{"detail":""}]' | jq -c '[.[].detail]')" '["Build failed",""]'
expect "export: one empty detail" "$(strict 'export_mask_details' <<<'[{"detail":""}]' | jq -c '[.[].detail]')" '[""]'

# timeline --platform <id>: hosts whose label is not the id.
printf '%s\n' "{\"at\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"platform\":\"Cloudflare Pages\",\"name\":\"site\",\"result\":\"live\"}" > "$DEPLOYS_JOURNAL"
expect "timeline --platform cloudflare" "$(cli timeline --platform cloudflare --json | jq .total)" "1"
expect "timeline --platform with the label" "$(cli timeline --platform "Cloudflare Pages" --json | jq .total)" "1"
: > "$DEPLOYS_JOURNAL"

# claude accounts: a signed-out CLI that prints its JSON and exits 1 is one line.
printf '#!/bin/sh\necho "{\\"loggedIn\\":false}"\nexit 1\n' > "$tmp/claude"; chmod +x "$tmp/claude"
o="$(FAKE_CLAUDE="$tmp/claude" strict 'sc_claude_bin() { echo "$FAKE_CLAUDE"; }; cp_auth ""')"
expect "claude accounts: signed out is one JSON line" "$o" '{"loggedIn":false,"email":"","plan":""}'

# digest: the latest failures in local time, as the header.
j="{\"at\":\"2026-12-14T23:30:00Z\",\"platform\":\"Vercel\",\"name\":\"web\",\"result\":\"failed\",\"detail\":\"x\"}"
expect "digest: a failure in local time" "$(TZ=Asia/Tokyo strict 'digest_from "$1" 7 "" | digest_print' "$(jq -nr '"2026-12-15T00:00:00Z" | fromdateiso8601')" <<<"$j" | grep -c '2026-12-15 08:30 web')" "1"

[ "$fails" -eq 0 ] && echo "All round 67 tests passed." || { echo "$fails failed"; exit 1; }
