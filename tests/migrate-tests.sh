#!/bin/bash
# Tests for `deploys migrate` (lib/x-migrate.sh): status, dry run, run with restore point and health check, failure, the
# data loss stop, the note before a deploy, and that no credential reaches an output or the journal. Stand-ins for vercel,
# gh and curl; a local git repo; no network. Run: tests/migrate-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NOTIFY=0 DEPLOYS_JOURNAL="$tmp/journal.jsonl" DEPLOYS_VERCEL_NO_KEYCHAIN=1
export DEPLOYS_MIGRATE_RETRY=0 GIT_CONFIG_NOSYSTEM=1
MARK="$tmp/mark"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/remotes/acme" "$tmp/seed/web/migrations/20260101_init"
D="$PWD/deploys"
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[url "%s/remotes/"]\n\tinsteadOf = https://github.com/\n' "$tmp" > "$HOME/.gitconfig"

# acme/shop: commit A is live, commit B adds a migration that drops a table; "fork" is on no branch of the project.
git init -q -b main "$tmp/seed"
echo 'CREATE TABLE a (id int, b text, c int REFERENCES d ON DELETE CASCADE);' > "$tmp/seed/web/migrations/20260101_init/migration.sql"
echo 'Pending: 20260101_init' > "$tmp/seed/web/pending.txt"
git -C "$tmp/seed" add -A; git -C "$tmp/seed" commit -qm live; A="$(git -C "$tmp/seed" rev-parse HEAD)"
mkdir -p "$tmp/seed/web/migrations/20260202_drop_old"
printf -- '-- remove the old table\nDROP TABLE old;\n' > "$tmp/seed/web/migrations/20260202_drop_old/migration.sql"
echo 'Pending: 20260202_drop_old' > "$tmp/seed/web/pending.txt"
git -C "$tmp/seed" add -A; git -C "$tmp/seed" commit -qm drop; B="$(git -C "$tmp/seed" rev-parse HEAD)"
git clone -q --bare "$tmp/seed" "$tmp/remotes/acme/shop"
git -C "$tmp/remotes/acme/shop" config uploadpack.allowReachableSHA1InWant true

cat > "$tmp/bin/vercel" <<SH
#!/bin/bash
if [ "\$1 \$2" = "env run" ]; then
  echo "\$3 \$4" >> "$tmp/envrun.log"; while [ "\$1" != -- ]; do shift; done; shift
  DATABASE_URL="postgres://app:hunter2secret@db.example.com/shop" exec "\$@"
fi
case "\$*" in
  "api /v2/teams"*) echo '{"teams":[]}' ;;
  "api /v10/projects"*) echo '{"projects":[{"name":"shop","link":null,"targets":{"production":{"id":"dpl_1","alias":[],"createdAt":1000,"readyState":"READY","meta":{"githubCommitSha":"$A"}}}}],"pagination":{}}' ;;
  "api /v9/projects/shop"*) echo '{"id":"prj_shop","accountId":"team_x","name":"shop"}' ;;
  "api /v6/deployments"*) echo '{"deployments":[]}' ;;
  *) exit 1 ;;
esac
SH
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
case "\$2" in
  repos/acme/shop/commits/*) s="\${2##*/}"; for c in $A $B; do case "\$c" in "\$s"*) echo "\$c"; exit 0 ;; esac; done; echo "\$s"000000000000000000000000000000000 | cut -c1-40 ;;
  repos/acme/shop/compare/main...*) case "\$2" in *$A) echo behind ;; *$B) echo identical ;; *) echo diverged ;; esac ;;
  repos/acme/shop/compare/$A...*) echo '{"files":[{"status":"added","filename":"web/migrations/20260202_drop_old/migration.sql"},{"status":"modified","filename":"web/pending.txt"}],"commits":[{"sha":"$B"}]}' ;;
  *) exit 1 ;;
esac
SH
printf '#!/bin/bash\nfor a; do u="$a"; done; echo "$u" >> "%s/curl.log"; cat "%s/health" 2>/dev/null || printf 200\n' "$tmp" "$tmp" > "$tmp/bin/curl"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
echo '{"enabled":["vercel"]}' > "$DEPLOYS_CONFIG/providers.json"
echo '{"shop":{"org":"acme","repo":"shop","ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
conf() {  # conf [<jq filter on the entry>]
  jq -n --arg m "$MARK" '{projects: {shop: {folder: "web", status: "echo status; echo \"db $DATABASE_URL\"", dryRun: "cat pending.txt", run: "echo run >> \($m); echo \"using $DATABASE_URL, password hunter2secret\"",
    health: "https://shop.example.com/health"}}}' | jq ".projects.shop |= (${1:-.})" > "$DEPLOYS_CONFIG/migrate.json"
}
runs() { [ -f "$MARK" ] && wc -l < "$MARK" | tr -d ' ' || echo 0; }
m() { out="$("$D" migrate shop "$@" 2>&1)"; rc=$?; }
restores() { cat "$DEPLOYS_JOURNAL" 2>/dev/null | grep -c 'Restore point'; }

conf
m --status; expect "status: exit 0" "$rc" 0
has "status: the live commit" "$out" "at ${A:0:7} (live)"
has "status: ran under vercel env run" "$(cat "$tmp/envrun.log")" "-e production"
has "status: the variable is there, its value is not shown" "$out" "db [hidden]"
case "$out" in *"== dry run"*) fail "status: no dry run" "$out" ;; *) ok "status: no dry run" ;; esac

m --dry-run; expect "dry run: exit 0" "$rc" 0
has "dry run: status first, then the pending steps" "$out" "Pending: 20260101_init"
has "dry run: says how to run" "$out" "deploys migrate shop --yes"
case "$out" in *"delete data"*) fail "ON DELETE CASCADE is no data loss" "$out" ;; *) ok "ON DELETE CASCADE is no data loss" ;; esac
expect "dry run and status ran nothing, no restore point" "$(runs) $(restores)" "0 0"
m; expect "without a flag nothing runs" "$rc $(runs)" "0 0"

m --yes; expect "success: exit 0" "$rc" 0
[ "$rc" = 0 ] || echo "$out"
[ -f "$MARK" ] || echo "$out"
expect "success: ran once" "$(runs)" 1
has "success: restore point in UTC" "$out" "Restore point (UTC): $(date -u +%Y-%m-%d)T"
expect "success: the journal has the restore point and the end" "$(jq -r 'select(.result == "migration") | .detail' "$DEPLOYS_JOURNAL" | grep -cE '^Restore point .*Z: before|done, health check ok')" 2
has "success: health asked" "$(cat "$tmp/curl.log")" "https://shop.example.com/health"
case "$out$(cat "$DEPLOYS_JOURNAL")" in *hunter2secret*) fail "no credential in the output or the journal" "$out" ;; *) ok "no credential in the output or the journal" ;; esac
expect "no temporary checkout stays, nothing with the password on disk" "$(grep -rl --exclude=migrate.json hunter2secret "$DEPLOYS_CONFIG" "$DEPLOYS_JOURNAL" 2>/dev/null | wc -l | tr -d ' ')" 0

printf 500 > "$tmp/health"; m --yes; expect "health fails: exit 1" "$rc" 1
has "health fails: the restore point is named" "$out" "health check failed. Restore point (UTC):"; rm "$tmp/health"

conf ".run = \"echo run >> $MARK; exit 3\""; : > "$MARK"
m --yes; expect "a failing migration: exit 1" "$rc" 1
has "a failing migration: says so with the restore point" "$out" "failed (exit 3). Restore point (UTC):"
has "a failing migration: in the journal" "$(cat "$DEPLOYS_JOURNAL")" "failed (exit 3); restore point"

conf '.dryRun = "exit 7"'; : > "$MARK"
m --yes; expect "a failing dry run: nothing runs" "$rc $(runs)" "1 0"

: > "$MARK"; n="$(restores)"; conf
m --yes --sha "${B:0:8}"; expect "data loss (named migration file): refused" "$rc $(runs) $(($(restores) - n))" "1 0 0"
has "data loss: says what and how" "$out" "delete data (DROP TABLE)"
has "data loss: the flag is named" "$out" "--allow-data-loss"
m --sha "$B" --allow-data-loss; expect "data loss: --allow-data-loss alone runs nothing" "$rc $(runs)" "0 0"
m --yes --sha "$B" --allow-data-loss; expect "data loss: allowed with both flags" "$rc $(runs)" "0 1"
for sql in 'ALTER TABLE a DROP COLUMN b;' 'ALTER TABLE a DROP b;' 'delete from a;' 'TRUNCATE a;' 'DROP\nTABLE a;'; do
  : > "$MARK"; conf ".dryRun = \"printf '$sql'\""; m --yes
  expect "data loss: $sql" "$rc $(runs)" "1 0"
done
conf '.dryRun = "printf \"ALTER TABLE a DROP CONSTRAINT k; ALTER TABLE a ALTER COLUMN b DROP NOT NULL;\""'; : > "$MARK"; m --yes
expect "dropping a constraint is no data loss" "$rc $(runs)" "0 1"

conf; : > "$MARK"
m --yes --sha abcdef1; expect "a commit that is not on the branch: refused" "$rc $(runs)" "1 0"
m --yes --status; expect "two modes: exit 2" "$rc" 2
conf 'del(.run)'; m --yes; expect "an entry without run: refused" "$rc $(runs)" "1 0"
conf '.folder = "../.."'; m --yes; expect "a folder outside the repo: refused" "$rc $(runs)" "1 0"
DEPLOYS_READONLY=1 "$D" migrate shop --status >/dev/null 2>&1; expect "observers cannot run it" "$?" 1

conf; rm -f "$DEPLOYS_CONFIG/migrate-state.json"
out="$("$D" deploy shop --dry-run 2>&1)"
has "deploy: says that migrations are pending and offers the command" "$out" "shop has pending migrations (1 new file since the live commit). Look, then run them: deploys migrate shop --sha ${B:0:12}"
: > "$MARK"; "$D" migrate shop --yes --sha "$B" --allow-data-loss >/dev/null 2>&1
out="$("$D" deploy shop --dry-run 2>&1)"
case "$out" in *"pending migrations"*) fail "deploy: quiet once that commit is migrated" "$out" ;; *) ok "deploy: quiet once that commit is migrated" ;; esac
rm "$DEPLOYS_CONFIG/migrate.json" "$DEPLOYS_CONFIG/migrate-state.json"
out="$("$D" deploy shop --dry-run 2>&1)"
case "$out" in *"pending migrations"*) fail "deploy: quiet without migrate.json" "$out" ;; *) ok "deploy: quiet without migrate.json" ;; esac

[ "$fails" = 0 ] && echo "migrate: all passed" || { echo "migrate: $fails failed"; exit 1; }
