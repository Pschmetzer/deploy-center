#!/bin/bash
# deploys export --format sql (lib/export.sh): the script is read back with SQLite (python3's own); no network.
. "$(dirname "$0")/lib.sh"
set +e
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{ printf '{"at":"%s","platform":"Vercel","name":"shop","result":"live","detail":"it'"'"'s live; DROP TABLE journal;"}\n' "$now"
  printf '{"at":"%s","platform":"Render","name":"api","result":"failed","detail":"key sk-abcdefghijklmnopqrstuvwxyz123456"}\n' "$now"; } > "$DEPLOYS_JOURNAL"
sql() { python3 -I -c 'import sqlite3, sys
db = sqlite3.connect(":memory:"); s = open(sys.argv[1]).read(); db.executescript(s); db.executescript(s)
print(db.execute(sys.argv[2]).fetchall())' "$1" "$2"; }
cli export --format sql --out "$tmp/j.sql"; expect "written" "$?" 0
expect "a file for you alone" "$(ls -l "$tmp/j.sql" | cut -c1-10)" "-rw-------"
expect "read back twice: each row once, quotes kept" "$(sql "$tmp/j.sql" "select count(*), min(detail) filter (where name = 'shop') from journal")" "[(2, \"it's live; DROP TABLE journal;\")]"
expect "keys are masked" "$(grep -c 'sk-abcdef' "$tmp/j.sql")" 0
cli export --format sql --what all > "$tmp/all.sql"; expect "--what all is one script" "$?" 0
expect "both tables are there, costs empty without Vercel" "$(sql "$tmp/all.sql" "select (select count(*) from journal), (select count(*) from costs)")" "[(2, 0)]"
. lib/export.sh
{ echo 'BEGIN;'; echo '[{"day":"2026-12-01","total_usd":1.5,"build_usd":null}]' | export_sql costs '["day","total_usd","build_usd"]' "day TEXT, total_usd REAL, build_usd REAL"; echo 'COMMIT;'; } > "$tmp/c.sql"
expect "numbers stay numbers, null stays null" "$(sql "$tmp/c.sql" "select day, total_usd * 2, build_usd from costs")" "[('2026-12-01', 3.0, None)]"
[ "$fails" = 0 ]
