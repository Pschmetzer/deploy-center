# shellcheck shell=bash disable=SC2034  # PRISMA_HEAL_WHY is read by autofix_run in deploys
# lib/prismaheal.sh — a Vercel build that fails on Prisma P3009/P3018 (a migration recorded as failed in production)
# where a retry is safe: the migration failed only because its objects already existed (Postgres 42701, 42710, 42P07,
# read from the migration's own log in the database) and its file in the deployed commit is idempotent (IF NOT
# EXISTS / IF EXISTS on every statement). Then `prisma migrate resolve --rolled-back <migration>` and one new deploy
# of that commit. Once per project and migration, ever: a second failure, or any case that does not fit, is left to
# the person with the reason (autofix's "needs you" line). The database address comes from `vercel env pull` into a
# private temporary folder that is deleted on every way out; it is never printed, logged or put on a command line.
# Sourced by deploys (autofix_run); uses gh, git, vercel, npx, jq, vercel_call, af_deploy, af_notify and journal_add.
# shellcheck source=lib/netbound.sh
declare -F git_net >/dev/null || . "${BASH_SOURCE[0]%/*}/netbound.sh"   # git with a time limit for fetch, push, clone

PRISMA_HEAL_STATE="$CONFIG_DIR/prisma-heal.json"

# The failed migration named in a build log (stdin): P3009 "The `x` migration started at …", P3018 "Migration name: x".
prisma_heal_migration() {
  grep -oE 'The `[0-9A-Za-z_-]+` migration started|Migration name: [0-9A-Za-z_-]+' | head -n 1 \
    | sed -E 's/^The `//; s/` migration started$//; s/^Migration name: //'
}

# Exit 0 when every statement of the migration SQL (stdin) can run twice: CREATE/ADD with IF NOT EXISTS, DROP with
# IF EXISTS, types and constraints only inside a DO block that catches duplicate_object; no RENAME, no plain INSERT.
prisma_idempotent() {
  local sql all
  sql="$(sed 's/--.*$//' | tr '[:lower:]' '[:upper:]' | tr '\n' ' ')"
  local st n=0
  sql="$(tr -s ' \t' ' ' <<<"$sql")"
  # A DO block that only creates a type or adds a constraint and catches duplicate_object can run twice.
  all="$sql"
  sql="$(sed -E 's/DO +\$\$ +BEGIN +(CREATE +TYPE [^;]*|ALTER +TABLE [^;]* ADD +CONSTRAINT [^;]*) *; +EXCEPTION +WHEN +DUPLICATE_OBJECT +THEN +NULL *; +END +\$\$/;/g' <<<"$sql")"
  # Every remaining statement must be one known idempotent operation; anything else is refused.
  while IFS= read -r st; do
    st="${st#"${st%%[![:space:]]*}"}"
    [ -n "$st" ] || continue
    n=$((n + 1))
    if grep -qE '(^|[ ,])(RENAME|UPDATE|DELETE|TRUNCATE) ' <<<"$st"; then return 1; fi
    if grep -qE '^ALTER +TABLE ' <<<"$st"; then
      grep -qE ', *(ADD|DROP|ALTER) ' <<<"$st" && return 1
      grep -qE '^ALTER +TABLE +(IF +EXISTS +)?[^ ]+ +(ADD +COLUMN +IF +NOT +EXISTS|DROP +COLUMN +IF +EXISTS|DROP +CONSTRAINT +IF +EXISTS) ' <<<"$st" || return 1
    elif grep -qE '^ALTER +TYPE +[^ ]+ +ADD +VALUE +IF +NOT +EXISTS ' <<<"$st"; then :
    elif grep -qE '^CREATE +(UNIQUE +)?(TABLE|INDEX|SEQUENCE|SCHEMA|EXTENSION) +IF +NOT +EXISTS ' <<<"$st"; then :
    elif grep -qE '^DROP +(TABLE|INDEX|TYPE|SEQUENCE|SCHEMA|EXTENSION) +IF +EXISTS ' <<<"$st"; then :
    elif grep -qE '^INSERT +INTO .* ON +CONFLICT ' <<<"$st" && ! grep -qE 'ON +CONFLICT .*DO +UPDATE' <<<"$st"; then :
    else return 1; fi
  done < <(tr ';' '\n' <<<"$sql")
  [ "$n" -gt 0 ] || [ "$sql" != "$all" ]   # nothing but such blocks is fine too
}

# prisma_heal <platform> <project> <repo> <sha> <masked log file>: 0 = resolved and a deploy of <sha> asked for;
# 1 = nothing changed, PRISMA_HEAL_WHY says why (empty: the log shows no failed migration).
prisma_heal() {
  local plat="$1" p="$2" repo="$3" sha="$4" log="$5" mig path dir pk prj tmp rc
  PRISMA_HEAL_WHY=""
  grep -qE 'P3009|P3018' "$log" || return 1
  mig="$(prisma_heal_migration < "$log")"
  [ -n "$mig" ] || { PRISMA_HEAL_WHY="the failed migration is not named in the log"; return 1; }
  [ "$plat" = vercel ] || { PRISMA_HEAL_WHY="migration $mig failed; the automatic retry is for Vercel projects only: prisma migrate resolve --rolled-back $mig"; return 1; }
  if jq -e --arg k "$plat/$p/$mig" '.[$k]' "$PRISMA_HEAL_STATE" >/dev/null 2>&1; then
    PRISMA_HEAL_WHY="migration $mig was marked rolled back once already and the build failed again; not touched again"; return 1
  fi
  path="$(gh api "repos/$repo/git/trees/$sha?recursive=1" --jq ".tree[].path | select(endswith(\"migrations/$mig/migration.sql\"))" </dev/null 2>/dev/null | head -n 1)"
  [ -n "$path" ] || { PRISMA_HEAL_WHY="migrations/$mig/migration.sql is not in ${sha:0:7}"; return 1; }
  gh api -H 'Accept: application/vnd.github.raw' "repos/$repo/contents/$path?ref=$sha" </dev/null 2>/dev/null | prisma_idempotent \
    || { PRISMA_HEAL_WHY="migration $mig is not idempotent in ${sha:0:7} (IF NOT EXISTS / IF EXISTS on every statement); fix the file or resolve it by hand"; return 1; }
  prj="$(vercel_call "/v9/projects/$p" 2>/dev/null | jq -ce '{projectId: .id, orgId: .accountId} | select(.projectId and .orgId)')" \
    || { PRISMA_HEAL_WHY="the Vercel project $p could not be read"; return 1; }
  dir="${path%/migrations/*}"; case "$dir" in */*) pk="${dir%/*}" ;; *) pk=. ;; esac
  tmp="$(mktemp -d)"; chmod 700 "$tmp"
  # Everything that sees the database address runs in this subshell; the folder goes on every way out.
  # Called on the left of && (errexit is off in here), so every step is checked by hand.
  ( trap 'rm -rf "$tmp"' EXIT
    # No inherited database address may reach prisma: only what the production pull brings.
    unset DATABASE_URL DIRECT_URL SHADOW_DATABASE_URL POSTGRES_URL POSTGRES_PRISMA_URL POSTGRES_URL_NON_POOLING POSTGRES_URL_NO_SSL POSTGRES_HOST POSTGRES_USER POSTGRES_PASSWORD POSTGRES_DATABASE PRISMA_DATABASE_URL
    git init -q "$tmp/w" || exit 4
    cd "$tmp/w" || exit 4
    git_net -c credential.helper= -c 'credential.helper=!gh auth git-credential' fetch -q --depth 1 --filter=blob:none "https://${GITHUB_WEB_HOST:-github.com}/$repo" "$sha" || exit 4
    git checkout -q FETCH_HEAD -- "$dir" "$pk/package.json" || exit 4
    git checkout -q FETCH_HEAD -- "$pk/prisma.config.ts" 2>/dev/null || true
    cd "$pk" || exit 4
    mkdir -p .vercel || exit 4
    printf '%s' "$prj" > .vercel/project.json || exit 4
    vercel env pull "$tmp/env" --environment=production --yes >/dev/null 2>&1 || exit 4
    [ -s "$tmp/env" ] || exit 4
    # npx runs prisma.config.ts, the repo's own code: the tokens and keys of this shell stop here (gh and vercel are done).
    while IFS= read -r v; do [ -z "$v" ] || unset "$v"; done < <(prscheck_secret_env)
    while IFS= read -r l; do case "$l" in [A-Za-z_]*=*) v="${l#*=}"; v="${v#\"}"; export "${l%%=*}=${v%\"}" ;; esac; done < "$tmp/env" || exit 4
    [ -n "${DATABASE_URL:-}" ] || exit 4
    ver="$(jq -r '(.devDependencies.prisma // .dependencies.prisma // "latest") | ltrimstr("^") | ltrimstr("~")' package.json)" && [ -n "$ver" ] || exit 4
    schema="$(find "${dir#"$pk"/}" -maxdepth 1 -name '*.prisma' | head -n 1)"
    [ -n "$schema" ] || exit 4
    # First the connection itself: a database that cannot be reached, an npx error or a changed CLI flag is not a verdict
    # on the migration (exit 5). Only the check's own exception below means "not an already-exists failure" (exit 3).
    printf 'SELECT 1;' | npx --yes "prisma@$ver" db execute --stdin --schema "$schema" >/dev/null 2>&1 || exit 5
    # Only a failure on an object that already exists is retried: the migration's own log in the database says so.
    printf "DO \$\$ BEGIN IF NOT EXISTS (SELECT 1 FROM _prisma_migrations WHERE migration_name = '%s' AND finished_at IS NULL AND rolled_back_at IS NULL AND logs ~ '42701|42710|42P07') THEN RAISE EXCEPTION 'not an already-exists failure'; END IF; END \$\$;" "$mig" \
      | npx --yes "prisma@$ver" db execute --stdin --schema "$schema" >"$tmp/chk" 2>&1 \
      || { grep -q 'not an already-exists failure' "$tmp/chk" && exit 3; exit 5; }
    npx --yes "prisma@$ver" migrate resolve --rolled-back "$mig" --schema "$schema" </dev/null >/dev/null 2>&1 ) </dev/null >/dev/null 2>&1
  rc=$?; rm -rf "$tmp"
  case "$rc" in
    0) ;;
    3) PRISMA_HEAL_WHY="migration $mig did not fail on an object that already exists (42701, 42710, 42P07); resolve it by hand"; return 1 ;;
    5) PRISMA_HEAL_WHY="migration $mig could not be checked: the database was not reachable from here (or prisma failed to run the check); nothing was changed: prisma migrate resolve --rolled-back $mig"; return 1 ;;
    *) PRISMA_HEAL_WHY="migration $mig could not be marked rolled back from here (vercel env pull or prisma failed): prisma migrate resolve --rolled-back $mig"; return 1 ;;
  esac
  # Written before the deploy: a crash after this resolves and deploys nothing again.
  jq -n --slurpfile s <(cat "$PRISMA_HEAL_STATE" 2>/dev/null || echo '{}') --arg k "$plat/$p/$mig" --arg sha "$sha" --argjson t "$(date +%s)" \
    '($s[0] // {}) + {($k): {sha: $sha, at: $t}}' > "$PRISMA_HEAL_STATE.tmp" && mv "$PRISMA_HEAL_STATE.tmp" "$PRISMA_HEAL_STATE"
  journal_add "$plat" "$p" migration-resolved "$mig marked rolled back (it failed on objects that already existed, the file is idempotent); deploying ${sha:0:7} again" 2>/dev/null || true
  # The commit failed only on the database, which is fixed now: it may be built again (lib/shafail.sh), and the deploy
  # goes the usual way (af_deploy: closed deploy windows still hold it).
  # Only this commit is forgotten; other failed commits of the project stay held back.
  ! declare -F shafail_load >/dev/null || shafail_load | jq -c --arg k "$plat/$p" --arg s "$sha" '($s | ascii_downcase) as $h
    | if .[$k] then .[$k] |= with_entries(select(.key | ascii_downcase | . as $x | (($x | startswith($h)) or ($h | startswith($x))) | not)) else . end
    | if .[$k] == {} then del(.[$k]) else . end' | atomic_write "$(shafail_file)" 2>/dev/null || true
  if af_deploy "$plat" "$p" "$sha" </dev/null >/dev/null 2>&1; then
    af_notify "Autofix: $p failed on migration $mig, whose objects already existed: marked rolled back, deploying ${sha:0:7} again."
  else af_notify "Autofix: $p: migration $mig is marked rolled back, but the deploy of ${sha:0:7} did not start. Deploy it in Deploy Center."; fi
  return 0
}
