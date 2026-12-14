#!/bin/bash
# Round 47: the stats commands through ./deploys (errexit on), with made-up journals. Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
export TZ=UTC DEPLOYS_NOW=1796000000   # 2026-11-30
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-03-01T10:00:00Z","platform":"Vercel","name":"my app","result":"live","seconds":null}
{"at":"2026-11-20T10:00:00Z","platform":"Vercel","name":"web","result":"live"}
J
cli wrapped >/dev/null 2>&1; expect "wrapped: no timed build still exits 0" "$?" "0"
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-03-01T10:00:00Z","platform":"Vercel","name":"my app","result":"live","seconds":70}
J
has "wrapped: a name with a space" "$(cli wrapped 2>&1)" "fastest build: 1m 10s (my app, 2026-03-01)"
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-11-20T10:00:00Z","platform":"Vercel","name":"shop","result":"live"}
{"at":"2026-11-21T10:00:00Z","platform":"Render","name":"shop","result":"rollback"}
J
j="$(cli dora --offline --json 2>/dev/null)"
expect "dora: 1 deploy in 30 days is medium" "$(jq -r .bands.frequency <<<"$j")" "medium"
expect "dora: another host's rollback is not this one's failure" "$(jq -r .rolledBack <<<"$j")" "0"
expect "dora_dur: 3599 s" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; dora_dur 3599; dora_dur 3569' | tr '\n' ' ')" "1.0h 59m "
cli bursts --factor 00 >/dev/null 2>&1; expect "bursts --factor 00" "$?" "2"
cli trend --days 00 >/dev/null 2>&1; expect "trend --days 00" "$?" "2"
cli since --hours 18446744073709551615 >/dev/null 2>&1; expect "since --hours overflow" "$?" "2"
cli after-hours --hours 08-9 >/dev/null 2>&1; expect "after-hours --hours 08-9" "$?" "0"
has "trend: 1 deploy" "$(cli trend 2>&1)" "1 deploy, 0 failed"
exit "$fails"
