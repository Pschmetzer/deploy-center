#!/bin/bash
# deploys tips knows journal backup: offered once there is a journal and no copy yet (lib/x-tips.sh, IDEEN-23-cli-b #5).
. "$(dirname "$0")/lib.sh"
names() { cli tips --json | jq -r '.[].name'; }
case "$(names)" in *backup*) fail "no journal: no backup hint" "it is there" ;; *) ok "no journal: no backup hint" ;; esac
printf '{"at":"2026-12-01T10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":null,"detail":"","prevHash":null}\n' > "$DEPLOYS_JOURNAL"
has "a journal and no copy: the hint" "$(names)" "backup"
has "it names restore too" "$(cli tips --all)" "deploys journal restore latest"
cli journal backup >/dev/null 2>&1
case "$(names)" in *backup*) fail "a copy made: no hint" "still there" ;; *) ok "a copy made: no hint" ;; esac
exit "$fails"
