# shellcheck shell=bash
# lib/risk.sh - the risk rules (RISK_DEF, a jq program: which files of a pending diff make a deploy yellow or red) and
# hook_run (the hooks.d scripts around a deploy), moved out of the script. Sourced by deploys; hook_run uses its
# helpers (with_timeout, journal_add) and CONFIG_DIR.

# One list of the commands and actions that deploy from CI (Vercel, Render, Netlify, Cloudflare, DigitalOcean, Amplify,
# Fly, Railway, Coolify, any deploy hook): `deploys triggers` greps workflows with it and the risk reason selfdeploy
# tests added workflow lines with it (IDEEN-44-big #3). POSIX ERE that jq (Oniguruma) reads the same; matched ignoring case.
WORKFLOW_DEPLOY_RE='vercel[[:space:]]+(deploy|--prod)|vercel[[:space:]].*--prod|vercel-action|api\.vercel\.com/v1/integrations/deploy/|api\.render\.com/deploy|render-deploy|deploy[-_]hook|netlify[[:space:]]+(deploy|api[[:space:]]+createSiteDeploy)|netlify-cli|actions-netlify|api\.netlify\.com/build_hooks/|wrangler[[:space:]]+(pages[[:space:]]+)?deploy|wrangler-action|cloudflare/pages-action|doctl[[:space:]]+apps[[:space:]]+(create-deployment|update)|digitalocean/app_action|aws[[:space:]]+amplify[[:space:]]+start-job|amplify[[:space:]]+publish|fly(ctl)?[[:space:]]+deploy|railway[[:space:]]+up|coolify[^ ]*/api/v1/deploy|/api/v1/deploy\?uuid=|COOLIFY_(WEBHOOK|TOKEN)'
export WORKFLOW_DEPLOY_RE

# One list of "files that change how it runs" (re_*), used by risk and by details .risky.
# What a pending diff touches, from a GitHub comparison (its .files): migrations are red, lockfiles,
# environment files, config and a large diff yellow. The worst wins: only migrations are red, size alone never is.
# Each reason has a kind, so the app can say it in its own language.
# shellcheck disable=SC2089,SC2090  # a jq program, handed to jq as one argument
RISK_DEF='def re_mig: "(^|/)(migrations?|migrate|prisma|drizzle|alembic|flyway|liquibase)/|(^|/)db/seeds?(/|\\.rb$)|(^|/)[0-9]+[_-][^/]*\\.sql$|(^|/)(schema\\.(prisma|rb)|atlas\\.hcl|structure\\.dump)$";
  def re_lock: "(^|/)(package-lock\\.json|npm-shrinkwrap\\.json|pnpm-lock\\.yaml|yarn\\.lock|bun\\.lockb?|Pipfile\\.lock|poetry\\.lock|uv\\.lock|Gemfile\\.lock|Cargo\\.lock|go\\.sum|composer\\.lock|pdm\\.lock|mix\\.lock|pubspec\\.lock|Package\\.resolved|deno\\.lock|package\\.json|requirements\\.txt|go\\.mod|pyproject\\.toml|Pipfile|Gemfile|composer\\.json|Cargo\\.toml|build\\.gradle(\\.kts)?|pom\\.xml|pnpm-workspace\\.yaml|\\.npmrc|bunfig\\.toml)$";
  def re_runtime: "(^|/)(\\.nvmrc|\\.node-version|\\.python-version|\\.tool-versions|runtime\\.txt|\\.ruby-version)$";
  def re_gen: "(^|/)(package-lock\\.json|npm-shrinkwrap\\.json|pnpm-lock\\.yaml|yarn\\.lock|bun\\.lockb?|Pipfile\\.lock|poetry\\.lock|uv\\.lock|Gemfile\\.lock|Cargo\\.lock|go\\.sum|composer\\.lock|pdm\\.lock|mix\\.lock|pubspec\\.lock|Package\\.resolved|deno\\.lock)$|\\.snap$|(^|/)__generated__/|\\.min\\.[a-z]+$";
  def re_env: "(^|/)\\.env($|\\.(?!(example|sample|template|dist)$))";
  def re_cfg: "^(?!(?:.*/)?[0-9]+[_-][^/]*\\.sql$)(?!.*(?:migrations?|migrate|prisma|drizzle|alembic|flyway|liquibase)/).*\\.sql$|(^|/)(vercel\\.json|render\\.yaml|Dockerfile|docker-compose\\.ya?ml|Procfile|(next|vite|nuxt|astro|svelte|remix)\\.config\\.[a-z]+|netlify\\.toml|_redirects|_headers|wrangler\\.(toml|jsonc?)|amplify\\.yml|nixpacks\\.toml|fly\\.toml|railway\\.(json|toml)|firebase\\.json|app\\.yaml|serverless\\.yml|Makefile|\\.gitlab-ci\\.yml)$|^\\.do/app\\.yaml$|^\\.github/(workflows|actions)/";
  def only_docs: (.files // []) | length > 0 and length < 300 and all(.[] | .filename, (.previous_filename // empty); test("\\.(md|rst|adoc)$|(^|/)docs/"; "i"));
  def risky_files: [(.files // [])[] | .filename | select(test(re_mig) or test(re_lock) or test(re_runtime) or test(re_env) or test(re_cfg))];
  def risk:
  [(.files // [])[] | .filename] as $f
  | def hits(re): [$f[] | select(test(re))];
    def some(fs): fs[0:3] | join(", ") + (if (fs | length) > 3 then " and \((fs | length) - 3) more" else "" end);
  hits(re_mig) as $mig
  | hits(re_lock) as $lock
  | hits(re_env) as $env
  | hits(re_cfg) as $cfg
  | hits(re_runtime) as $rt
  # Lockfiles, snapshots and generated code have their own note: they do not make a diff "very large".
  | ([(.files // [])[] | select(.filename | test(re_gen) | not) | (.additions // 0) + (.deletions // 0)] | add // 0) as $sized
  | ([(.files // [])[] | (.additions // 0) + (.deletions // 0)] | add // 0) as $lines
  | ($f | length) as $n
  # Added lines of a patch (GitHub sends .patch per file, cut for very large files): what the diff itself says.
  | def added: (.patch // "") | split("\n") | map(select(startswith("+") and (startswith("+++") | not)) | .[1:]);
    def nocomment: map(select(test("^\\s*(--|#|//)") | not));
  # Destructive SQL in a migration: data that a rollback does not bring back.
  ([(.files // [])[] | select(.filename | test(re_mig)) | select(added | nocomment | any(.[];
      test("\\b(DROP\\s+(TABLE|COLUMN|INDEX|SCHEMA|DATABASE|VIEW)|TRUNCATE(\\s+TABLE)?\\s+\\w|DELETE\\s+FROM\\s+\\w+\\s*;|remove_column|drop_table|dropColumn|dropTable|op\\.drop_(table|column))\\b"; "i")
      or (test("ADD\\s+(COLUMN\\s+)?\\S+\\s+.*NOT\\s+NULL"; "i") and (test("DEFAULT"; "i") | not)))) | .filename]) as $drop
  # The tables the added SQL of a migration creates, alters, drops or empties (from the patch; none when GitHub sent no patch).
  | ([(.files // [])[] | select(.filename | test(re_mig)) | added | nocomment | .[]
      | scan("(?i)\\b(?:create|alter|drop|truncate)\\s+table\\s+(?:if\\s+(?:not\\s+)?exists\\s+)?(?:only\\s+)?(?:\"?\\w+\"?\\.)?\"?(\\w+)") | .[0]] | unique) as $tables
  # A workflow that deploys by itself: a deploy from CI goes past the app (and past its deploy window).
  | ([(.files // [])[] | select(.filename | test("^\\.github/workflows/|(^|/)\\.gitlab-ci\\.yml$")) | select(added | nocomment | any(.[];
      test("__DEPLOY_RE__"; "i"))) | .filename]) as $selfdeploy
  # A lockfile that changed while no manifest did: a regenerated lockfile can move versions nobody asked for.
  | ([$lock[] | select(test(re_gen))]) as $lockonly
  | ([$lock[] | select(test(re_gen) | not)]) as $manifest
  # A waiting commit that reverts the live commit: shipping it takes back what is live now.
  # An API description that loses lines (a path, a field, a response): clients built against it may break.
  | ([(.files // [])[] | select(.filename | test("(^|/)(openapi|swagger)[^/]*\\.(ya?ml|json)$|\\.graphqls?$|(^|/)[^/]+\\.proto$"; "i"))
      | select((.deletions // 0) > 0) | .filename]) as $api
  | ((.base_commit.sha // "") as $live | if $live == "" then [] else
      [(.commits // [])[] | select((.commit.message // "") | test("This reverts commit " + $live[0:7])) | .sha[0:7]] end) as $revert
  | [ (if ($mig | length) > 0 then {kind:"migrations", level:"red", files:$mig[0:10], tables:$tables[0:10], text:"database migrations: \(some($mig))\(if ($tables | length) > 0 then " (tables: \(some($tables)))" else "" end)"} else empty end),
      (if ($drop | length) > 0 then {kind:"destructive", level:"red", files:$drop[0:10], text:"destructive database change (drops or empties data): \(some($drop)). Back up first, e.g. pg_dump -Fc -f before-deploy.dump with PGHOST, PGUSER and PGDATABASE set (deploys backup-check shows how old the newest backup is)"} else empty end),
      (if ($lock | length) > 0 then {kind:"lockfile", level:"yellow", files:$lock[0:10], text:"dependencies changed: \(some($lock))"} else empty end),
      (if ($rt | length) > 0 then {kind:"runtime", level:"yellow", files:$rt[0:10], text:"runtime version changed: \(some($rt))"} else empty end),
      (if ($env | length) > 0 then {kind:"env", level:"yellow", files:$env[0:10], text:"environment files: \(some($env))"} else empty end),
      (if ($cfg | length) > 0 then {kind:"config", level:"yellow", files:$cfg[0:10], text:"build or platform config: \(some($cfg))"} else empty end),
      (if ($selfdeploy | length) > 0 then {kind:"selfdeploy", level:"yellow", files:$selfdeploy[0:10], text:"a CI workflow that deploys by itself: \(some($selfdeploy))"} else empty end),
      (if ($lockonly | length) > 0 and ($manifest | length) == 0 then {kind:"lockonly", level:"yellow", files:$lockonly[0:10], text:"a lockfile changed without its manifest: \(some($lockonly))"} else empty end),
      (if ($api | length) > 0 then {kind:"api", level:"yellow", files:$api[0:10], text:"API description loses lines (clients may break): \(some($api))"} else empty end),
      (if ($revert | length) > 0 then {kind:"revert", level:"yellow", files:[], text:"reverts the live commit: \($revert | join(", "))"} else empty end),
      (if $sized > 3000 or $n >= 100 then {kind:"size", level:"yellow", files:[], text:"a very large diff: \($n) files, \($sized) lines"}
       elif $sized > 500 or $n > 30 then {kind:"size", level:"yellow", files:[], text:"a large diff: \($n) files, \($sized) lines"} else empty end) ] as $r
  | {level:(if any($r[]; .level == "red") then "red" elif ($r | length) > 0 then "yellow" else "green" end),
     reasons:$r, files:$n, lines:$lines,
     # GitHub lists 300 files of a comparison at most: from there the picture is a floor, not the whole diff.
     partial:($n >= 300)};'
# The deploy commands go into the program as a jq string (backslashes and quotes escaped), once at load.
_risk_re="$(printf '%s' "$WORKFLOW_DEPLOY_RE" | sed 's/\\/\\\\/g; s/"/\\"/g')"
RISK_DEF="${RISK_DEF%%__DEPLOY_RE__*}${_risk_re}${RISK_DEF#*__DEPLOY_RE__}"; unset _risk_re
# shellcheck disable=SC2090
export RISK_DEF

# hooks.d: executable files named pre-deploy*, post-deploy* or on-failure* in $CONFIG_DIR/hooks.d, run around a start with
# DEPLOYS_PLATFORM, DEPLOYS_PROJECT, DEPLOYS_SHA, DEPLOYS_TARGET (production or preview) (and DEPLOYS_STATE and
# DEPLOYS_DEPLOY_ID after; on-failure runs when the start itself failed, with DEPLOYS_STATE=failed). A pre-deploy hook that exits non-zero
# stops that start; a post-deploy hook cannot. on-rollback* runs after a rollback went through, on-freeze* after the closed
# times changed (DEPLOYS_STATE: add, remove, match, clear or import). A file that others or the group can write to, or that another
# account owns (root excepted), is never run. With a hooks.d/sha256sums (the output of shasum -a 256) only a file listed
# there with its hash runs, and a pre-deploy hook that does not match stops the start: a check that was changed or added
# behind your back must not pass for yours. A hook that runs longer than DEPLOYS_HOOK_TIMEOUT seconds (default 300, 0 =
# no limit) is stopped and counts as failed. Their output goes to stderr.

# hook_file_no <path>: why this file or folder must not be trusted, or nothing. Rights and owner come from one ls, so they
# belong to the same moment; after it only the owner (you or root) can change the file. A "+" behind the rights is an ACL:
# Linux shows its mask as the group's rights (covered above), macOS lists the entries with ls -e.
hook_file_no() {
  local perm _ owner me; read -r perm _ owner _ < <(LC_ALL=C ls -ldH "$1" 2>/dev/null)
  [ -n "$perm" ] || { echo "cannot be looked at"; return 0; }
  if [ "${perm:8:1}" = w ]; then echo "is writable by everyone (chmod o-w)"; return 0; fi
  if [ "${perm:5:1}" = w ]; then echo "is writable by its group (chmod g-w)"; return 0; fi
  case "$perm" in *+) if LC_ALL=C ls -ldeH "$1" 2>/dev/null | sed 1d | grep -qE ' allow .*(write|append|delete|chown|add_file|add_subdirectory)'; then
    echo "can be changed by others through an access control list (chmod -N)"; return 0; fi ;; esac
  me="$(id -un 2>/dev/null)"
  if [ -n "$me" ] && [ "$owner" != "$me" ] && [ "$owner" != root ]; then echo "belongs to $owner, not to you"; fi
}

# hook_pinned <hooks.d> <file name>: true when there is no sha256sums, or when it lists this file with the hash it has now.
hook_pinned() {
  local now
  [ -e "$1/sha256sums" ] || [ -L "$1/sha256sums" ] || return 0
  [ -f "$1/sha256sums" ] && [ ! -L "$1/sha256sums" ] && [ -z "$(hook_file_no "$1/sha256sums")" ] || return 1
  now="$(sha256_stdin < "$1/$2")" && [ -n "$now" ] || return 1
  awk -v h="$now" -v n="$2" '{ f = $0; sub(/^[^ ]+ [ *]/, "", f); sub(/^\.\//, "", f); if (tolower($1) == h && f == n) ok = 1 } END { exit !ok }' "$1/sha256sums"
}

hook_run() {  # hook_run <pre-deploy|post-deploy|on-failure|on-rollback|on-freeze> <platform> <name> [<sha>] [<state>] [<deploy id>]
  local d="$CONFIG_DIR/hooks.d" h n no rc hto="${DEPLOYS_HOOK_TIMEOUT:-300}"
  # A production start from the terminal: one line in the project's memory (lib/x-state.sh); not for `deploys hooks test`.
  [ "$1" != post-deploy ] || [ -n "${HOOK_ONLY:-}" ] || [ "${DEPLOY_TARGET:-production}" = preview ] || ! declare -F state_note_deploy >/dev/null || state_note_deploy "$2" "$3" "${4:-}" "${6:-}"
  [ -d "$d" ] || return 0
  no="$(hook_file_no "$d")"
  case "$no" in
    "is writable"*) echo "hooks.d: the folder is writable by its group or by everyone; no hook was run (chmod go-w $d)" >&2; return 0 ;;
    *"access control list"*) echo "hooks.d: the folder $no; no hook was run" >&2; return 0 ;;
  esac
  for h in "$d/$1"*; do
    n="${h##*/}"
    # Backups and editor files are no hooks (pre-deploy.bak, pre-deploy.sh~), and a link may point anywhere.
    case "$h" in *'~'|*.bak|*.orig|*.swp|*.disabled|*.dpkg-*|*.rpmsave|*.rpmnew) continue ;; esac
    [ -z "${HOOK_ONLY:-}" ] || [ "$n" = "$HOOK_ONLY" ] || continue   # `deploys hooks test <name>`: just that one
    if [ -L "$h" ]; then echo "hooks.d: $n is a symbolic link and was not run" >&2; continue; fi
    [ -f "$h" ] && [ -x "$h" ] || continue
    no="$(hook_file_no "$h")"
    if [ -n "$no" ]; then echo "hooks.d: $n $no and was not run" >&2; continue; fi
    if ! hook_pinned "$d" "$n"; then
      echo "hooks.d: $n does not match hooks.d/sha256sums and was not run" >&2
      [ "$1" != pre-deploy ] || return 1
      continue
    fi
    rc=0
    DEPLOYS_HOOK="$1" DEPLOYS_PLATFORM="$2" DEPLOYS_PROJECT="$3" DEPLOYS_SHA="${4:-}" DEPLOYS_STATE="${5:-}" DEPLOYS_DEPLOY_ID="${6:-}" DEPLOYS_TARGET="${DEPLOY_TARGET:-production}" with_timeout "$hto" "$h" </dev/null >&2 || rc=$?
    if [ "$rc" != 0 ]; then
      case "$rc" in 124|142) echo "hooks.d: $n ran longer than ${hto}s (DEPLOYS_HOOK_TIMEOUT) and was stopped" >&2 ;; *) echo "hooks.d: $n exited $rc" >&2 ;; esac
      [ "$1" != pre-deploy ] || return 1
    fi
  done
  return 0
}

# Monorepos: a project that builds from a folder of its repo (rootDir: Vercel's root directory, Render's rootDir,
# Netlify's base directory) waits only for commits that touch that folder, or shared code: a path under no project
# folder of the repo (a package, the lockfile, CI). Used by pending_of (the paths of a compare) and with_heads.
#   rootpaths        the changed paths of a compare (a rename at both); GitHub lists 300 files at most, so pathsAll says
#                    whether the list is complete: an incomplete one leaves nobody out
#   rootnorm         a root folder as a path prefix ("apps/web"), null for the top of the repo
#   rootsof          over a list of {repo, rootDir}: {repo in lower case: [root folders]} (hosts spell a repo differently)
#   rootsfor(r)      the root folders of this project's repo in what rootsof gave
#   rootmark(x; r)   for one project and its compare record: {rootUntouched: true|false}, or {} when it cannot be told
#   rootask(x; r)    after rootmark, for a project that waits only because of shared code: {rootPaths: [the paths]}, so
#                    all_json can ask again with the folders of every host; {} for every other one
#   rootagain(r)     that second look, over the whole list; takes rootPaths away again
# A folder that is missing in the list only makes a project wait that need not (its paths count as shared). A folder that
# is no longer one would hide a change, so what is remembered of another host counts for a day only (roots_cached).
# shellcheck disable=SC2016,SC2089  # jq text, not shell
ROOT_DEF='def rootpaths: {paths:([(.files // [])[] | .filename, (.previous_filename // empty)] | unique | .[0:1000]),
    pathsAll:(((.files // []) | length) < 300)};
  def rootnorm: if type == "string" then sub("^(\\./|/)+"; "") | sub("/+$"; "") | if . == "" or . == "." then null else . end else null end;
  def rootsof: [.[] | select(.repo and (.rootDir | rootnorm))] | group_by(.repo | ascii_downcase) | map({key:(.[0].repo | ascii_downcase), value:(map(.rootDir | rootnorm) | unique)}) | from_entries;
  def rootsfor($roots): $roots[.repo // "" | ascii_downcase] // [];
  def rooted($paths; $r; $roots): any($paths[]; . as $f | ($f | startswith($r + "/")) or all($roots[]; . as $o | ($f | startswith($o + "/")) | not));
  def rootmark($x; $roots): (.rootDir | rootnorm) as $r
    | if $r and ($x.pathsAll == true) and (($x.paths // []) | length) > 0 and ($x.commits // 0) > 0
      then {rootUntouched: (rooted($x.paths; $r; rootsfor($roots)) | not)} else {} end;
  def rootask($x; $roots): (.rootDir | rootnorm) as $r
    | if rootmark($x; $roots).rootUntouched == false and (any($x.paths[]; startswith($r + "/")) | not)
      then rootsfor($roots) as $o | {rootPaths:[$x.paths[] | . as $f | select(all($o[]; . as $d | ($f | startswith($d + "/")) | not))]} else {} end;
  def rootagain($roots): map(if .rootPaths then (if rooted(.rootPaths; .rootDir | rootnorm; rootsfor($roots)) then . else . + {rootUntouched:true, changed:false} end) | del(.rootPaths) else . end);'
# shellcheck disable=SC2090  # a jq program, handed to jq as one argument
export ROOT_DEF   # read by pending_of in the parallel readers (xargs)
# roots_cached [<providers to leave out>]: the root folders the last list reads saw (names.json, written by remember_names),
# as [{platform, repo, rootDir}]. Only of providers that are on, and not older than a day.
roots_cached() {
  local f="$CONFIG_DIR/names.json" on out=""
  if grep -q '"rootDir"' "$f" 2>/dev/null; then
    on="$(enabled_providers 2>/dev/null)" || on=""
    out="$(jq -c --arg on "$on" --arg skip "${1:-}" '($on | split("\n")) as $on | ($skip | split(" ")) as $skip
      | map(select(type == "object" and (.repo | type) == "string" and (.rootDir | type) == "string" and (.rootAt | type) == "number")
          | select((now - .rootAt) as $age | $age > -60 and $age < 86400)
          | select(.platform as $p | ($on | index([$p])) and ($skip | index([$p]) | not)) | {platform, repo, rootDir})' "$f" 2>/dev/null)" || out=""
  fi
  printf '%s\n' "${out:-[]}"
}
# roots_known <list> <its provider, or ""> <provider when all_json asks, or "">: [{repo, rootDir}] of every project known: the
# list itself and what is remembered of the other hosts. all_json has the fresh lists of the others: it gets only this
# one (in DEPLOYS_ROOTS_DIR) and looks again.
roots_known() {
  local c='[]' out
  [ -n "$3" ] || c="$(roots_cached)"
  out="$(printf '%s\n%s\n' "$1" "$c" | jq -cs --arg p "$2" '.[1] as $c | .[0] | (map(.platform // $p) | unique) as $own
    | map(select(.repo and .rootDir) | {repo, rootDir}) + ($c | map(select(.platform as $q | $own | index([$q]) | not)))')" || out='[]'
  [ -z "$3" ] || printf '%s\n' "$out" > "$DEPLOYS_ROOTS_DIR/$3.roots"
  printf '%s\n' "$out"
}
# roots_again <folder of all_json>: its list ("all"), where the projects that wait only because of shared code are looked at
# again: is it shared for the projects of the other hosts too? Their folders come from the lists just read (<p>.roots); a
# host that was not read (failed, --platform) counts with what is remembered.
roots_again() {
  local t="$1" f got=""
  if ! grep -q '"rootPaths"' "$t/all"; then cat "$t/all"; return; fi
  for f in "$t"/*.roots; do [ ! -f "$f" ] || { f="${f##*/}"; got="$got ${f%.roots}"; }; done
  roots_cached "$got" > "$t/cached.roots"
  jq --slurpfile r <(cat "$t"/*.roots) "$ROOT_DEF"'($r | add | rootsof) as $roots | rootagain($roots)' "$t/all" 2>/dev/null || jq 'map(del(.rootPaths))' "$t/all"
}
