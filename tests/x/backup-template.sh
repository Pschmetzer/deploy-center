#!/bin/bash
# examples/pre-deploy-db-backup.sh, with a stand-in pg_dump.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
printf '#!/bin/bash\n[ -z "${PGFAIL:-}" ] || exit 1\nfor a in "$@"; do case "$a" in --file=*) echo "$PGDATABASE" > "${a#--file=}" ;; esac; done\n' > "$tmp/bin/pg_dump"
chmod +x "$tmp/bin/pg_dump"
# A stand-in pg_restore too: a real one on this machine would refuse the stand-in dump.
printf '#!/bin/bash\n[ -z "${RESTOREFAIL:-}" ]\n' > "$tmp/bin/pg_restore"; chmod +x "$tmp/bin/pg_restore"
echo 'export PGDATABASE=app' > "$tmp/env"
run() { PATH="$tmp/bin:$PATH" BACKUP_ENVFILE="$tmp/env" BACKUP_DIR="$tmp/out" DEPLOYS_PROJECT="${P:-my-api}" bash examples/pre-deploy-db-backup.sh 2>/dev/null; }
count() { ls "$tmp/out" 2>/dev/null | wc -l | tr -d ' '; }
P=other run; expect "another project: nothing" "$?:$(count)" "0:0"
DEPLOYS_TARGET=preview run; expect "a preview: nothing" "$?:$(count)" "0:0"
run; expect "production: one dump" "$?:$(count)" "0:1"
rm -rf "$tmp/out"; PGFAIL=1 run; expect "a failed dump stops the start, no half file" "$?:$(count)" "1:0"
rm -f "$tmp/env"; run; expect "no settings file: stops" "$?" "1"
exit "$fails"
