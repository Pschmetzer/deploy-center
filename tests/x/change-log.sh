#!/bin/bash
# deploys change-log (lib/x-change-log.sh): the journal's changes to production of a project, newest first, with the
# change class, the counts, --days, a broken line skipped, and that it writes nothing. Made-up names.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_CHANGE_LOG_NOW=1797681600   # 2026-12-18 12:00 UTC
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-12-01T10:00:00Z","platform":"Vercel","name":"shop-web","result":"live","detail":"","by":"dev-one"}
{"at":"2026-12-10T10:00:00Z","platform":"Vercel","name":"shop-web","result":"failed","detail":"Build failed","changeClass":"normal"}
not json
{"at":"2026-12-10T10:05:00Z","platform":"Vercel","name":"shop-web","result":"rollback","detail":"to dpl_1"}
{"at":"2026-12-11T09:00:00Z","platform":"Vercel","name":"shop-web","result":"forced","detail":"Deployed in the window: hotfix","by":"dev-two"}
{"at":"2026-12-12T09:00:00Z","platform":"Vercel","name":"shop-web","result":"preview","detail":""}
{"at":"2026-12-12T09:30:00Z","platform":"Render","name":"shop-api","result":"live","detail":"","changeClass":"emergency"}
{"at":"2026-10-01T09:30:00Z","platform":"Render","name":"shop-api","result":"live","detail":""}
J
before="$(cksum < "$DEPLOYS_JOURNAL")"
j="$(cli change-log shop-web --json)"
expect "one project, newest first, previews left out" "$(jq -c '[.changes[] | .kind + (if .failed then "!" else "" end)]' <<<"$j")" '["forced","rollback","deploy!","deploy"]'
expect "the counts" "$(jq -c .counts <<<"$j")" '{"deploys":2,"failed":1,"rollbacks":1,"forced":1}'
expect "the change class and who" "$(jq -c '[.changes[2].changeClass, .changes[0].by]' <<<"$j")" '["normal","dev-two"]'
expect "all projects, --days 30" "$(cli change-log --json | jq -c '[.changes[].project] | unique')" '["shop-api","shop-web"]'
expect "--days 100 reaches October" "$(cli change-log shop-api --days 100 --json | jq '.changes | length')" "2"
t="$(cli change-log shop-web)"
has "text: the heading" "$t" "Changes to production of shop-web, last 30 days: 2 deploy(s) (1 failed), 1 rollback(s), 1 --force"
has "text: a failure with its class" "$t" "2026-12-10T10:00:00Z  shop-web  deploy failed [normal]: Build failed"
has "text: who forced" "$t" "rule overridden (--force): Deployed in the window: hotfix (dev-two)"
has "text: no project" "$(cli change-log nope)" "  none"
expect "bad --days" "$(cli change-log --days 0 >/dev/null 2>&1; echo $?)" "2"
expect "the journal is only read" "$(cksum < "$DEPLOYS_JOURNAL")" "$before"
exit "$fails"
