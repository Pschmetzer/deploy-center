#!/bin/bash
# A template: stop a production start while database migrations are still pending. It is a pre-deploy hook, so a
# pending migration stops that start (exit 1). Copy it to ~/.config/deploys/hooks.d/pre-deploy-migration-check (chmod 700).
#   MIGRATION_PROJECTS  space separated projects this applies to (default: every project)
#   MIGRATION_DIR       the folder of the app's checkout (default: the current folder)
#   MIGRATION_KIND      prisma | rails (default: guessed from the files in MIGRATION_DIR)
# Prisma: `prisma migrate status` (exit 1 when migrations are pending); Rails: `bin/rails db:migrate:status`
# (a row marked "down"). The database comes from the app's own environment (DATABASE_URL), never from an argument.
set -u
[ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
if [ -n "${MIGRATION_PROJECTS:-}" ]; then case " $MIGRATION_PROJECTS " in *" ${DEPLOYS_PROJECT:-} "*) ;; *) exit 0 ;; esac; fi
dir="${MIGRATION_DIR:-.}"
cd "$dir" 2>/dev/null || { echo "migration-check: $dir is not a folder; nothing was checked" >&2; exit 0; }
kind="${MIGRATION_KIND:-}"
if [ -z "$kind" ]; then
  if [ -f prisma/schema.prisma ]; then kind=prisma; elif [ -f bin/rails ]; then kind=rails; fi
fi
case "$kind" in
  prisma)
    command -v npx >/dev/null 2>&1 || { echo "migration-check: npx is not installed; nothing was checked" >&2; exit 0; }
    if npx --no-install prisma migrate status >/dev/null 2>&1; then echo "migration-check: no pending migrations" >&2; exit 0; fi
    echo "migration-check: prisma reports pending migrations (or no answer): start refused" >&2; exit 1 ;;
  rails)
    out="$(bin/rails db:migrate:status 2>/dev/null)" || { echo "migration-check: rails gave no answer: start refused" >&2; exit 1; }
    if printf '%s\n' "$out" | grep -Eq '^[[:space:]]*down[[:space:]]'; then
      echo "migration-check: rails has migrations that are down: start refused" >&2; exit 1
    fi
    echo "migration-check: no pending migrations" >&2; exit 0 ;;
  *) echo "migration-check: no Prisma or Rails app found in $dir (set MIGRATION_KIND); nothing was checked" >&2; exit 0 ;;
esac
