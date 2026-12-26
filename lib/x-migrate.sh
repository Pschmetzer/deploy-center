# shellcheck shell=bash
# lib/x-migrate.sh — `deploys migrate <project>`: a project's own database migration against production, without a
# credential on disk. The commands come from migrate.json in your config folder, never from the repository.
#
#   deploys migrate <project> --status [--sha <commit>]    the project's status command
#   deploys migrate <project> --dry-run [--sha <commit>]   status, then dry run (also what no flag does)
#   deploys migrate <project> --yes [--sha <commit>] [--allow-data-loss]
#                                    status, dry run, restore point (UTC) in the journal, run, health check
#
# The live commit (or --sha, which must be on the project's branch) is checked out into a temporary folder that goes
# on every way out. On Vercel each command runs under `vercel env run -e production`: the variables live in the
# process only. Their values are cut out of every output inside that process, before anything is written.
# Steps that delete data (DROP TABLE, DROP COLUMN, DELETE, TRUNCATE ...) in what the dry run prints, or in a .sql file
# of the commit that it names, never run without --allow-data-loss.
# Sourced by deploys; uses resolve, vercel_call, vercel_token, githost_of, git_net, af_mask, limit_run, job_lock,
# freeze_check, journal_add, require_write, atomic_write, die, die_usage.
# x-command: migrate | a project's database migration against production, commands from migrate.json; nothing runs without --yes | deploys migrate <project> [--status|--dry-run|--yes] [--sha <commit>] [--allow-data-loss]
# shellcheck source=lib/netbound.sh
declare -F git_net >/dev/null || . "${BASH_SOURCE[0]%/*}/netbound.sh"

MIGRATE_FILE="$CONFIG_DIR/migrate.json"
MIGRATE_STATE="$CONFIG_DIR/migrate-state.json"
MIGRATE_USAGE='Usage: deploys migrate <project> [--status|--dry-run|--yes] [--sha <commit>] [--allow-data-loss]'

# migrate_conf <platform> <name>: the project's entry ("platform:name" before the bare name), or nothing.
migrate_conf() {
  [ -s "$MIGRATE_FILE" ] || return 0
  jq -c --arg k "$1:$2" --arg n "$2" '(.projects[$k] // .projects[$n]) | objects' "$MIGRATE_FILE" 2>/dev/null || true
}

# migrate_row <platform> <name> <id>: the project as its provider lists it (repo, ref, lastSha, url).
migrate_row() {
  DEPLOYS_ONLY="$2" DEPLOYS_ONLY_ID="$3" DEPLOYS_NO_GITHUB=1 "$SELF" "$1" json </dev/null \
    | jq -c --arg p "$2" --arg id "$3" '[.[] | select(.id == $id or .name == $p)][0] // empty'
}

# The one filter every output passes, inside the process that has the variables: their values become [hidden], and what
# deletes data is noted in the file named by the first argument (the kind of step only, never a line).
migrate_filter() {
  cat <<'PL'
my $flags = shift @ARGV;
my @s;
for my $k (keys %ENV) {
  next unless $k =~ /URL|URI|DSN|SECRET|PASS|TOKEN|KEY|CRED|AUTH|CONN|DATABASE|^PG|POSTGRES|MYSQL/i && $k !~ /^(OLD)?PWD$/;
  my $v = $ENV{$k};
  push @s, $v if length($v) >= 6;
  push @s, $1 if $v =~ m{://[^/\s:@]*:([^/\s@]{4,})@};
}
@s = sort { length($b) <=> length($a) } @s;
$| = 1;
my $all = "";
while (my $l = <STDIN>) {
  $all .= $l;
  $l =~ s/\Q$_\E/[hidden]/g for @s;
  print $l;
}
$all =~ s{/\*.*?\*/}{ }gs;
$all =~ s/^\s*--.*$//mg;
$all =~ s/\s+/ /g;
$all =~ s/\b(?:ON|AFTER|BEFORE|FOR|INSTEAD OF) (?:DELETE|TRUNCATE)\b/ /gi;
$all =~ s/\b(?:GRANT|REVOKE)\b[^;]*;/ /gi;
my @f;
push @f, "DROP TABLE" if $all =~ /\bDROP (?:FOREIGN )?TABLE\b|\bdrop_table\b/i;
push @f, "DROP COLUMN" if $all =~ /\bDROP COLUMN\b|\b(?:drop_column|remove_column)\b/i
  || $all =~ /\bALTER TABLE\b[^;]*?\bDROP (?!TABLE\b|CONSTRAINT\b|INDEX\b|DEFAULT\b|NOT\b|FOREIGN\b|PRIMARY\b|KEY\b|CHECK\b|EXPRESSION\b|IDENTITY\b)/i;
push @f, "DROP SCHEMA or DATABASE" if $all =~ /\bDROP (?:SCHEMA|DATABASE)\b/i;
push @f, "DELETE" if $all =~ /\bDELETE\b/i;
push @f, "TRUNCATE" if $all =~ /\bTRUNCATE\b/i;
if (@f) { open my $h, ">>", $flags or exit 90; print $h "$_\n" for @f; close $h }
PL
}

# migrate_exec <seconds, 0 = no limit> <env: vercel|none> <command>: runs it in $MIGRATE_DIR; the masked output
# goes to stdout. The data-loss notes go to $MIGRATE_TMP/flags. The exit status is the command's.
migrate_exec() {
  local secs="$1" how="$2" cmd="$3" child v
  # Inside: no token of the Vercel CLI for the repo's code; the filter reads the same variables the command had.
  child='unset VERCEL_TOKEN; bash -c "$1" 2>&1 | perl -e "$2" "$3"; s=("${PIPESTATUS[@]}"); [ "${s[1]}" = 0 ] || exit 90; exit "${s[0]}"'
  (
    cd "$MIGRATE_DIR" || exit 90
    # No inherited database address or secret of this shell reaches the command; vercel keeps its own token.
    unset DATABASE_URL DIRECT_URL SHADOW_DATABASE_URL POSTGRES_URL POSTGRES_PRISMA_URL POSTGRES_URL_NON_POOLING PRISMA_DATABASE_URL MYSQL_URL
    local t=""; [ "$how" != vercel ] || t="$(vercel_token)"
    while IFS= read -r v; do [ -z "$v" ] || unset "$v"; done < <(! declare -F prscheck_secret_env >/dev/null || prscheck_secret_env)
    [ -z "$t" ] || export VERCEL_TOKEN="$t"
    local run=(bash -c "$child" _ "$cmd" "$(migrate_filter)" "$MIGRATE_TMP/flags")
    [ "$how" != vercel ] || run=(vercel env run -e production -- "${run[@]}")
    if [ "$secs" = 0 ]; then exec "${run[@]}"
    else limit_run "$secs" "migrate: no end after ${secs}s, stopped" "$(type -P "${run[0]}")" "${run[@]:1}"; fi
  ) </dev/null 2>&1 | af_mask
  return "${PIPESTATUS[0]}"
}

# migrate_named_sql <dry run output file>: a dry run that only names its migrations (prisma migrate status) still gets
# them read: each .sql file of the commit whose name (or folder, for migration.sql and up.sql) is in the output.
migrate_named_sql() {
  local f n filter; filter="$(migrate_filter)"
  git -C "$MIGRATE_TMP/w" ls-files '*.sql' | while IFS= read -r f; do
    n="${f##*/}"
    case "$n" in
      down.sql|*.down.sql) continue ;;
      migration.sql|up.sql) n="${f%/*}"; n="${n##*/}" ;;
      *) n="${n%.sql}"; n="${n%.up}" ;;
    esac
    [ "${#n}" -ge 6 ] && grep -qF -- "$n" "$1" || continue
    perl -e "$filter" "$MIGRATE_TMP/flags" < "$MIGRATE_TMP/w/$f" >/dev/null || echo "unreadable $f" >> "$MIGRATE_TMP/flags"
  done
}

migrate_health() {  # migrate_health <url>: 0 when it answers 2xx or 3xx within three tries
  local i code
  for i in 1 2 3; do
    code="$(curl -sS -o /dev/null -m 20 -w '%{http_code}' "$1" 2>/dev/null)" || code=000
    case "$code" in [23]??) echo "Health: $1 answers $code."; return 0 ;; esac
    [ "$i" = 3 ] || sleep "${DEPLOYS_MIGRATE_RETRY:-5}"
  done
  echo "Health: $1 answers $code." >&2; return 1
}

x_migrate_main() {
  local project="" mode=plan sha="" allow="" conf row repo ref url folder how health key prj full st flags lock at rc
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --status) [ "$mode" = plan ] || die_usage "$MIGRATE_USAGE"; mode=status ;;
      --dry-run|-n) [ "$mode" = plan ] || die_usage "$MIGRATE_USAGE"; mode=dry ;;
      --yes|-y) [ "$mode" = plan ] || die_usage "$MIGRATE_USAGE"; mode=run ;;
      --allow-data-loss) allow=1 ;;
      --sha) sha="${2:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die_usage "--sha takes a commit id (7 to 40 hex digits)"; shift ;;
      -*) die_usage "$MIGRATE_USAGE" ;;
      *) [ -z "$project" ] || die_usage "$MIGRATE_USAGE"; project="$1" ;;
    esac
    shift
  done
  [ -n "$project" ] || die_usage "$MIGRATE_USAGE"
  # Even the status runs the repo's code with the production variables: not for observers.
  require_write "migrate"
  [ -s "$MIGRATE_FILE" ] || die "No $MIGRATE_FILE: write the commands of your project there (docs/CLI.md)."
  jq -e '.projects | type == "object"' "$MIGRATE_FILE" >/dev/null 2>&1 || die "$MIGRATE_FILE is not {\"projects\": {...}} (damaged JSON?)"
  resolve "$project"
  conf="$(migrate_conf "$PLAT" "$PNAME")"
  [ -n "$conf" ] || die "$MIGRATE_FILE has no entry for $PNAME."
  jq -e '[.status, .dryRun, .run] | all(type == "string" and length > 0)' <<<"$conf" >/dev/null || die "$PNAME in $MIGRATE_FILE needs \"status\", \"dryRun\" and \"run\"."
  folder="$(jq -r '.folder // "."' <<<"$conf")"
  case "/$folder/" in //*|*/../*) die "$PNAME in $MIGRATE_FILE: \"folder\" must be a folder inside the repository." ;; esac
  how="$(jq -r --arg d "$([ "$PLAT" = vercel ] && echo vercel || echo none)" '.env // $d' <<<"$conf")"
  case "$how" in vercel|none) ;; *) die "$PNAME in $MIGRATE_FILE: \"env\" is \"vercel\" or \"none\"." ;; esac

  row="$(migrate_row "$PLAT" "$PNAME" "$PID")" || row=""
  [ -n "$row" ] || die "$PNAME could not be read from $PLAT."
  repo="$(jq -r --argjson c "$conf" '$c.repo // .repo // empty' <<<"$row")"; ref="$(jq -r '.ref // "main"' <<<"$row")"
  [[ "$repo" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]*/[A-Za-z0-9_.-]+$ ]] && [ "$(githost_of "$repo")" = github ] || die "$PNAME has no GitHub repository to check out."
  if [ -z "$sha" ]; then
    full="$(jq -r '.lastSha // empty' <<<"$row")"; [ -n "$full" ] || die "The live commit of $PNAME is not known: name it with --sha."
  else
    full="$(gh api "repos/$repo/commits/$sha" --jq .sha </dev/null 2>/dev/null)" || die "GitHub does not know $sha in $repo."
    # A fork's commit is fetchable through the repo too, and it would run with the production variables.
    st="$(gh api "repos/$repo/compare/$ref...$full" --jq .status </dev/null 2>/dev/null)" || st=""
    case "$st" in identical|behind) ;; *) die "${sha:0:7} is not on $repo $ref: nothing was run." ;; esac
  fi
  [[ "$full" =~ ^[0-9a-fA-F]{40}$ ]] || die "No full commit id for ${full:0:7}."

  lock="$CONFIG_DIR/locks/migrate-$(printf '%s' "$PLAT:$PNAME" | cksum | cut -d' ' -f1)"; mkdir -p "$CONFIG_DIR/locks"
  job_lock "$lock" || die "A migration of $PNAME is running already."
  trap_fn job_unlock "$lock"
  MIGRATE_TMP="$(mktemp -d)"; chmod 700 "$MIGRATE_TMP"; trap_fn exit_rmrf "$MIGRATE_TMP"
  git init -q "$MIGRATE_TMP/w"
  git_net -C "$MIGRATE_TMP/w" -c core.hooksPath=/dev/null -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
    fetch -q --no-tags --depth 1 "https://github.com/$repo" "$full" </dev/null >/dev/null 2>&1 \
    && git -C "$MIGRATE_TMP/w" -c core.hooksPath=/dev/null checkout -q --detach FETCH_HEAD </dev/null >/dev/null 2>&1 \
    || die "Could not check out ${full:0:7} of $repo."
  MIGRATE_DIR="$MIGRATE_TMP/w/$folder"; [ -d "$MIGRATE_DIR" ] || die "The folder $folder is not in ${full:0:7}."
  if [ "$how" = vercel ]; then
    prj="$(vercel_call "/v9/projects/$PID" </dev/null | jq -ce '{projectId: .id, orgId: .accountId} | select(.projectId and .orgId)')" || die "The Vercel project $PNAME could not be read."
    mkdir -p "$MIGRATE_DIR/.vercel" && printf '%s\n' "$prj" > "$MIGRATE_DIR/.vercel/project.json"   # ids only, so the CLI knows the project
  fi
  echo "$PNAME: $repo at ${full:0:7}$([ -n "$sha" ] || echo " (live)")"
  # What the project needs before its commands (npm ci): without the production variables.
  key="$(jq -r '.setup // empty' <<<"$conf")"
  if [ -n "$key" ]; then echo "== setup"; migrate_exec 900 none "$key" || die "The setup command failed: nothing was run."; fi

  echo "== status"
  rc=0; migrate_exec 600 "$how" "$(jq -r .status <<<"$conf")" || rc=$?
  # prisma migrate status ends with 1 when migrations wait: said, not taken for a failure. The dry run decides.
  [ "$rc" = 0 ] || echo "(the status command ended with $rc)"
  [ "$mode" != status ] || return "$rc"
  : > "$MIGRATE_TMP/flags"   # what the status says is history; the pending steps are what the dry run prints
  echo "== dry run"
  rc=0; migrate_exec 600 "$how" "$(jq -r .dryRun <<<"$conf")" > "$MIGRATE_TMP/dry" || rc=$?
  cat "$MIGRATE_TMP/dry"
  [ "$rc" = "$(jq -r '.dryRunExit // 0 | numbers' <<<"$conf")" ] || [ "$rc" = 0 ] || die "The dry run failed (exit $rc): nothing was run."
  migrate_named_sql "$MIGRATE_TMP/dry"
  flags="$(sort -u "$MIGRATE_TMP/flags" | paste -sd, - | sed 's/,/, /g')"
  [ -z "$flags" ] || echo "These pending steps delete data: $flags"
  if [ "$mode" != run ]; then
    echo "Nothing was changed. To run it: deploys migrate $PNAME --yes${sha:+ --sha $sha}${flags:+ --allow-data-loss}"
    return 0
  fi
  [ -z "$flags" ] || [ -n "$allow" ] || die "Not run: the pending steps delete data ($flags). After a backup: deploys migrate $PNAME --yes${sha:+ --sha $sha} --allow-data-loss"
  freeze_check "$PNAME"
  health="$(jq -r '.health // empty' <<<"$conf")"; url="$(jq -r '.url // empty' <<<"$row")"; [ -n "$health" ] || health="$url"
  [[ "$health" =~ ^https?://[^[:space:]]+$ ]] || die "No health URL for $PNAME: set \"health\" in $MIGRATE_FILE. Nothing was run."
  at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  # The point to restore the database to; without it in the journal nothing runs.
  DEPLOYS_JOURNAL_STRICT=1 journal_add "$PLAT" "$PNAME" migration "Restore point $at: before the migration at ${full:0:7}${flags:+ (deletes data: $flags)}"
  echo "Restore point (UTC): $at"
  echo "== run"
  rc=0; migrate_exec 0 "$how" "$(jq -r .run <<<"$conf")" || rc=$?
  if [ "$rc" != 0 ]; then
    journal_add "$PLAT" "$PNAME" migration "Migration at ${full:0:7} failed (exit $rc); restore point $at" || true
    die "The migration failed (exit $rc). Restore point (UTC): $at"
  fi
  if ! migrate_health "$health"; then
    journal_add "$PLAT" "$PNAME" migration "Migration at ${full:0:7} ran, but the health check failed; restore point $at" || true
    die "The migration ran, but the health check failed. Restore point (UTC): $at"
  fi
  journal_add "$PLAT" "$PNAME" migration "Migration at ${full:0:7} done, health check ok" || true
  ( umask 077; { cat "$MIGRATE_STATE" 2>/dev/null || echo '{}'; } | jq -c --arg k "$PLAT:$PNAME" --arg s "$full" '.[$k] = $s' | atomic_write "$MIGRATE_STATE" ) || true
  echo "Done."
}

# migrate_hint <platform> <name> <id> <commit or "">: before a deploy of a configured project, says when the commits
# to deploy add migration files, and offers the command. Never stops the deploy and runs nothing of the project.
migrate_hint() {
  [ -n "$(migrate_conf "$1" "$2")" ] || return 0
  local row repo live head n
  row="$(migrate_row "$1" "$2" "${3:-$2}" 2>/dev/null)" || return 0
  repo="$(jq -r --argjson c "$(migrate_conf "$1" "$2")" '$c.repo // .repo // empty' <<<"$row" 2>/dev/null)"
  live="$(jq -r '.lastSha // empty' <<<"$row" 2>/dev/null)"
  [ -n "$repo" ] && [ -n "$live" ] || return 0
  head="${4:-$(jq -r '.ref // "main"' <<<"$row")}"
  row="$(gh api "repos/$repo/compare/$live...$head" </dev/null 2>/dev/null | jq -r '
    "\([.files[]? | select(.status == "added" and (.filename | test("(^|/)(migrations?|migrate|drizzle|alembic|flyway|liquibase)/")))] | length) \(.commits[-1].sha // "")"' 2>/dev/null)" || return 0
  n="${row%% *}"; head="${row#* }"
  [[ "$n" =~ ^[1-9][0-9]*$ ]] && [ -n "$head" ] || return 0
  [ "$(jq -r --arg k "$1:$2" '.[$k] // empty' "$MIGRATE_STATE" 2>/dev/null)" != "$head" ] || return 0
  echo "Note: $2 has pending migrations ($n new file$([ "$n" = 1 ] || echo s) since the live commit). Look, then run them: deploys migrate $2 --sha ${head:0:12}" >&2
}
