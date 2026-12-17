#!/bin/bash
# Round 65 (docs/IDEEN-65.md): render-job, setup, notfound-check, config import, prs-usage, updates, more, sed tabs,
# traffic (vercel promote --yes: tests/providers/vercel.sh). Stand-ins only; nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# render-job: an option after the service is no job command.
o="$(strict 'require_write() { :; }; render_id_of() { echo srv-1; }; render_call() { echo "CALLED $*"; }; x_render_job_main api --dry-run --yes' 2>&1)"; rc=$?
expect "render-job api --dry-run: a wrong call" "$rc" 2
expect "render-job: nothing was started" "$(grep -c CALLED <<<"$o")" 0
has "render-job -- -x: a command after --" "$(strict 'require_write() { :; }; confirm_live() { :; }; journal_cli() { :; }; render_id_of() { echo srv-1; }; render_call() { echo "{\"id\":\"job-1\"} $*" >&2; echo "{\"id\":\"job-1\"}"; }; x_render_job_main api -- "-x run" --yes' 2>&1)" '"startCommand":"-x run"'

# setup: a long journal of live deploys is "done", not "todo" (no SIGPIPE).
i=0; while [ $i -lt 20000 ]; do echo '{"at":"2026-12-10T10:00:00Z","platform":"Vercel","name":"web","result":"live"}'; i=$((i+1)); done > "$DEPLOYS_JOURNAL"
expect "setup: a first deploy by hand is done" "$(strict 'json=1; x_setup_main' 2>/dev/null | jq -r '.steps[] | select(.id == "first-deploy") | .state')" "done"
: > "$DEPLOYS_JOURNAL"

# config import: a part that is no object is refused; a one-line export over 4000 characters is no key.
printf '%s' '{"kind":"deploys-config","version":1,"files":{"budget.json":null}}' > "$tmp/c1.json"
expect "config import: a null part is refused" "$(cli config import "$tmp/c1.json" --yes >/dev/null 2>&1; echo $?)" 1
jq -nc '{kind:"deploys-config", version:1, files:{"prices.json":([range(600)] | map({key:"p\(.)", value:0.01}) | from_entries)}}' > "$tmp/c2.json"
o="$(cli config import "$tmp/c2.json" 2>&1)"; rc=$?
expect "config import: a long line is no key" "$rc:$(grep -c 'looks like a key' <<<"$o")" "0:0"

# prs-usage: a write that fails does not end the caller; one day.
mkdir -p "$DEPLOYS_CONFIG/prs-usage.jsonl"
expect "prs-usage: a failed write is no failure" "$(echo '{"usage":{"output_tokens":1}}' | PRS_USAGE_REPO=acme/web strict 'prs_usage_record; echo after')" "after"
rmdir "$DEPLOYS_CONFIG/prs-usage.jsonl"
has "prs-usage --days 1: one day" "$(cli prs-usage --days 1 2>&1)" "in the last 1 day."

# updates: an App Store name with parentheses.
printf '#!/bin/bash\necho "497799835  Xcode (Beta) (15.0 -> 15.1)"\n' > "$tmp/mas"; chmod +x "$tmp/mas"
expect "updates: a name with parentheses" "$(DEPLOYS_BREW=nobrew DEPLOYS_MAS="$tmp/mas" strict 'json=1; x_updates_main' 2>/dev/null | jq -c '[.. | objects | select(.source? == "appstore") | .name, .installed, .latest]')" '["Xcode (Beta)","15.0","15.1"]'

# more, dns-check, link-check, runtimes: no \t in a sed replacement (the sed of macOS writes a "t").
expect "no \\t in a sed replacement" "$(grep -cE "sed [^|]*s/[^/]*/[^/']*\\\\t" lib/x-more.sh lib/x-dns-check.sh lib/x-link-check.sh lib/x-runtimes.sh | awk -F: '{s += $2} END {print s}')" 0
expect "more: three fields" "$(strict 'more_rows' | head -1 | awk -F'\t' '{print NF}')" 3

# traffic: a project that could not be read is not "no live deploy".
has "traffic: a failed read says so" "$(strict 'vercel_call() { return 1; }; x_traffic_main web' 2>&1)" "could not read the project web"

[ "$fails" -eq 0 ] && echo "All round 65 tests passed." || { echo "$fails failed"; exit 1; }
