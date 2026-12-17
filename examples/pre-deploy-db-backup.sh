#!/bin/bash
# A template: back up the database before a production deploy. It is a pre-deploy hook, so a backup that
# fails stops that start.
#
#   mkdir -p ~/.config/deploys/hooks.d
#   cp examples/pre-deploy-db-backup.sh ~/.config/deploys/hooks.d/pre-deploy-db-backup
#   chmod 700 ~/.config/deploys/hooks.d/pre-deploy-db-backup
#
# Then edit the three settings below (PostgreSQL, pg_dump). The connection string is read from a file only you can
# read, not written here and never an argument (ps shows arguments): put PGPASSWORD etc. in that file, for example
#   export PGHOST=db.example.test PGUSER=app PGDATABASE=app PGPASSWORD=...
# A dump that cannot be listed (empty or cut off) stops the deploy as well. Optional:
#   BACKUP_AGE_RECIPIENT  an age public key (age1...): the dump is encrypted with `age` and the plain file removed
#   BACKUP_KEEP_DAYS      delete this project's backups older than that many days (default: keep all)
set -euo pipefail

PROJECTS="${BACKUP_PROJECTS:-my-api}"                                 # the projects with a database, space separated
ENVFILE="${BACKUP_ENVFILE:-$HOME/.config/deploys/backup.env}"         # PG* variables, chmod 600
DIR="${BACKUP_DIR:-$HOME/db-backups}"

[ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
case " $PROJECTS " in *" ${DEPLOYS_PROJECT:-} "*) ;; *) exit 0 ;; esac
[ -r "$ENVFILE" ] || { echo "backup: $ENVFILE is missing; nothing was backed up" >&2; exit 1; }
# shellcheck source=/dev/null
. "$ENVFILE"
umask 077
mkdir -p "$DIR"
out="$DIR/$DEPLOYS_PROJECT-$(date +%Y%m%d-%H%M%S).dump"
pg_dump --format=custom --file="$out.part" || { rm -f "$out.part"; echo "backup: pg_dump failed" >&2; exit 1; }
# A dump pg_restore cannot read (empty, cut off) is no backup: stop before the deploy starts.
if command -v pg_restore >/dev/null 2>&1; then
  [ -s "$out.part" ] && pg_restore --list "$out.part" >/dev/null 2>&1 \
    || { rm -f "$out.part"; echo "backup: the dump is empty or unreadable; nothing was backed up" >&2; exit 1; }
else
  [ -s "$out.part" ] || { rm -f "$out.part"; echo "backup: the dump is empty" >&2; exit 1; }
fi
mv "$out.part" "$out"
if [ -n "${BACKUP_AGE_RECIPIENT:-}" ]; then
  case "$BACKUP_AGE_RECIPIENT" in age1[a-z0-9]*) ;; *) rm -f "$out"; echo "backup: BACKUP_AGE_RECIPIENT is not an age public key" >&2; exit 1 ;; esac
  age -r "$BACKUP_AGE_RECIPIENT" -o "$out.age.part" "$out" && mv "$out.age.part" "$out.age" \
    || { rm -f "$out" "$out.age.part"; echo "backup: age failed; nothing was kept" >&2; exit 1; }
  rm -f "$out"; out="$out.age"
fi
case "${BACKUP_KEEP_DAYS:-}" in
  "") ;;
  *[!0-9]*) echo "backup: BACKUP_KEEP_DAYS must be a number of days; no backup was removed" >&2 ;;
  *) find "$DIR" -maxdepth 1 -type f \( -name "$DEPLOYS_PROJECT-*.dump" -o -name "$DEPLOYS_PROJECT-*.dump.age" \) -mtime "+$BACKUP_KEEP_DAYS" -exec rm -f {} + ;;
esac
echo "backup: $out" >&2
