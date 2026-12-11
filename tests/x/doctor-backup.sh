#!/bin/bash
# deploys doctor --text: the age of the newest journal backup (lib/insights.sh journal_backup_doctor, IDEEN-23-cli-b #4).
. "$(dirname "$0")/lib.sh"
d() { cli doctor --text 2>/dev/null | grep -i 'journal backup\|copy of the journal'; }
expect "no journal: no line" "$(d | grep -c .)" "0"
printf '{"at":"2026-12-01T10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":null,"detail":"","prevHash":null}\n' > "$DEPLOYS_JOURNAL"
has "no copy yet: a note" "$(d)" "NOTE no copy of the journal yet: deploys journal backup"
cli journal backup >/dev/null 2>&1
has "a fresh copy" "$(d)" "ok   journal backup (0 day(s) old)"
f="$(ls "$DEPLOYS_CONFIG"/backups/journal-*.jsonl | head -n 1)"
touch -t 202001010000 "$f"
has "an old copy" "$(d)" "FIX  the newest journal backup is"
has "with the command" "$(d)" "-> deploys journal backup"
expect "a FIX line counts for --strict" "$(cli doctor --text --strict 2>/dev/null | grep -c '^FIX  the newest journal backup')" "1"
has "DEPLOYS_BACKUP_DAYS" "$(DEPLOYS_BACKUP_DAYS=999999 cli doctor --text 2>/dev/null)" "ok   journal backup ("
exit "$fails"
