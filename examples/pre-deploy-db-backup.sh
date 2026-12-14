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
mv "$out.part" "$out"
echo "backup: $out" >&2
