#!/bin/bash
# lib/prismaheal.sh: a Vercel build that fails on a Prisma migration whose objects already existed is resolved and
# deployed once; anything else is left to the person with the reason. Stand-ins for gh, git, vercel, npx and the
# deploy: no database, no GitHub, no Vercel.
. "$(dirname "$0")/lib.sh"
set +e
b="$tmp/bin"; mkdir -p "$b"; export LOG="$tmp/log" SQL="$tmp/m.sql"
cat > "$b/gh" <<'G'
#!/bin/bash
case "$*" in *git/trees*) echo "prisma/migrations/20261201_kinds/migration.sql" ;; *contents*) cat "$SQL" ;; esac
G
cat > "$b/git" <<'G'
#!/bin/bash
case "$1" in init) mkdir -p "${@: -1}" ;; checkout) mkdir -p prisma; : > prisma/schema.prisma; echo '{"devDependencies":{"prisma":"^6.1.0"}}' > package.json ;; esac
exit 0
G
cat > "$b/vercel" <<'G'
#!/bin/bash
echo "vercel token=${VERCEL_TOKEN:+set}" >> "$(dirname "$0")/../log"
[ "$1 $2" = "env pull" ] && printf 'DATABASE_URL="postgres://u:secret@db.example.invalid/app"\n' > "$3"
G
cat > "$b/npx" <<'G'
#!/bin/bash
log="$(dirname "$0")/../log"   # not $LOG: like every unknown variable it does not reach npx
echo "npx $* url=${DATABASE_URL:+set}" >> "$log"
echo "npx sees ${GH_TOKEN:+GH_TOKEN }${VERCEL_TOKEN:+VERCEL_TOKEN }${CLAUDE_CODE_OAUTH_TOKEN:+CLAUDE_CODE_OAUTH_TOKEN}." >> "$log"
d="$(dirname "$0")/.."
case "$*" in *"db execute"*) in="$(cat)"
  case "$in" in
    "SELECT 1;") [ ! -e "$d/conn-fails" ] || exit 1 ;;
    *) [ ! -e "$d/exec-fails" ] || { echo "not an already-exists failure" >&2; exit 1; }; [ ! -e "$d/flag-fails" ] || { echo "unknown option" >&2; exit 1; } ;;
  esac ;; esac
G
chmod +x "$b"/*
heal() {
  GH_TOKEN=fake VERCEL_TOKEN=fake CLAUDE_CODE_OAUTH_TOKEN=fake PATH="$b:$PATH" DEPLOYS_CONFIG="$DEPLOYS_CONFIG" bash -c 'CONFIG_DIR="$DEPLOYS_CONFIG"; . ./lib/prismaheal.sh
    . ./lib/prscheck.sh; eval "$(sed -n "/^sc_secret_env_names()/,/^}/p" lib/scan.sh)"
    vercel_call() { echo "{\"id\":\"prj_1\",\"accountId\":\"team_1\"}"; }; af_notify() { echo "notify $1" >> "$LOG"; }; journal_add() { :; }; af_deploy() { echo "deploy $*" >> "$LOG"; }
    prisma_heal vercel web acme/web abc1234 "$1"; echo "rc=$? ${PRISMA_HEAL_WHY}"' _ "$tmp/build.log"
}
printf 'Error: P3009\nThe `20261201_kinds` migration started at 2026-12-13 failed\n' > "$tmp/build.log"
printf 'ALTER TYPE "Kind" ADD VALUE IF NOT EXISTS '"'"'EMBED'"'"';\nCREATE INDEX IF NOT EXISTS "a" ON "t"("c");\n' > "$SQL"
: > "$LOG"
expect "heal: resolved and deployed once" "$(heal)" "rc=0 "
has "heal: resolve ran with the address in the environment" "$(cat "$LOG")" "migrate resolve --rolled-back 20261201_kinds --schema prisma/schema.prisma url=set"
has "heal: prisma's config sees no token of your shell" "$(cat "$LOG")" "npx sees ."
has "heal: vercel env pull still has its token" "$(cat "$LOG")" "vercel token=set"
has "heal: the pinned prisma" "$(cat "$LOG")" "prisma@6.1.0"
has "heal: the same commit deployed the usual way" "$(cat "$LOG")" "deploy vercel web abc1234"
expect "heal: the address is on no command line" "$(grep -c secret "$LOG")" "0"
has "heal: a second failure is not touched again" "$(heal)" "rc=1 migration 20261201_kinds was marked rolled back once already"
rm -f "$DEPLOYS_CONFIG/prisma-heal.json"
: > "$tmp/exec-fails"; has "heal: another error code is left to the person" "$(heal)" "rc=1 migration 20261201_kinds did not fail on an object that already exists"
rm "$tmp/exec-fails"; expect "heal: and nothing was marked" "$([ -e "$DEPLOYS_CONFIG/prisma-heal.json" ] && echo yes || echo no)" "no"
# A database that cannot be reached, or a changed CLI flag, gets its own reason, not the "already exists" one.
: > "$tmp/conn-fails"; r="$(heal)"; has "heal: no connection is named as such" "$r" "could not be checked: the database was not reachable"
expect "heal: no connection is not the already-exists reason" "$(grep -c 'did not fail on an object' <<<"$r")" "0"
rm "$tmp/conn-fails"; : > "$tmp/flag-fails"; has "heal: a changed flag is named as such" "$(heal)" "could not be checked"
rm "$tmp/flag-fails"; expect "heal: and nothing was marked either" "$([ -e "$DEPLOYS_CONFIG/prisma-heal.json" ] && echo yes || echo no)" "no"
printf 'ALTER TABLE "t" ADD COLUMN "c" TEXT;\nCREATE INDEX IF NOT EXISTS "a" ON "t"("c");\n' > "$SQL"
has "heal: a migration that is not idempotent is left to the person" "$(heal)" "is not idempotent"
printf 'Error: P1001 Can not reach database server\n' > "$tmp/build.log"
expect "heal: not a failed migration, no reason" "$(heal)" "rc=1 "
CONFIG_DIR="$DEPLOYS_CONFIG"; . ./lib/prismaheal.sh
idem() { printf '%s' "$1" | prisma_idempotent && echo yes || echo no; }
expect "idempotent: a type in a DO block that catches duplicate_object" "$(idem $'DO $$ BEGIN CREATE TYPE "K" AS ENUM (\'A\'); EXCEPTION WHEN duplicate_object THEN null; END $$;')" "yes"
expect "idempotent: a plain CREATE TABLE is not" "$(idem 'CREATE TABLE "x" ("id" INT); CREATE INDEX IF NOT EXISTS "i" ON "x"("id");')" "no"
expect "idempotent: a rename is not" "$(idem 'ALTER TABLE IF EXISTS "x" RENAME TO "y";')" "no"
expect "idempotent: an incrementing UPDATE is not" "$(idem 'UPDATE "t" SET "n" = "n" + 1; CREATE INDEX IF NOT EXISTS "i" ON "t"("n");')" "no"
expect "idempotent: an unknown statement is not" "$(idem 'VACUUM "t"; CREATE INDEX IF NOT EXISTS "i" ON "t"("n");')" "no"
expect "idempotent: known operations are" "$(idem 'CREATE INDEX IF NOT EXISTS "i" ON "t"("n"); ALTER TABLE "t" ADD COLUMN IF NOT EXISTS "c" TEXT;')" "yes"
[ "$fails" -eq 0 ] && echo "All prisma heal tests passed." || { echo "$fails failed"; exit 1; }
