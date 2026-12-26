# shellcheck shell=bash
# lib/x-error-kind.sh — `deploys error-kind`: what kind of failure a build log shows, by fixed rules, with the usual fix
# (IDEEN-3 #45). `deploys ai explain` needs a key and the network; this needs neither and says the same thing every time.
#
#   deploys error-kind <project> [--lines 300] [--json]     reads the end of the newest build log (deploys logs)
#   deploys error-kind --stdin [--json]                     reads a log you pipe in
#   deploys error-kind --failing [--json]                   each project that fails now (deploys failing), one line each
#
# Runtime kinds (runtime-oom, runtime-crash, health-check) come from the failure line deploys logs puts first for a deploy that
# built but then failed (Render update_failed).
# The first rule (in the order below) that matches a line wins; the line is shown, masked (af_mask). Exit 1 when no rule
# matches. Reads only. Sourced by deploys; uses SELF, af_mask, die, die_usage, json.
# x-command: error-kind | the kind of a build failure from its log by fixed rules (lockfile, missing module, types, memory, env …) with the usual fix; offline | deploys error-kind <project>|--stdin|--failing [--lines 300] [--json]

# One rule per line: kind <TAB> extended regular expression (case does not count) <TAB> the usual fix.
ERROR_KIND_RULES='runtime-oom	^runtime failure: (oom|evicted)	The new instance ran out of memory at start (exit 134/137, heap out of memory): lower memory use at boot (lazy loading, smaller caches), raise --max-old-space-size or the instance size.
runtime-crash	^runtime failure: crash	The new instance crashed while starting (exit code in the line): the lines above it in deploys logs say why; fix the start path.
health-check	^runtime failure: health-check|Port scan timeout|No open ports detected|health check (failed|timed out)	The build is fine but the service never answered the health check: it must listen on $PORT (0.0.0.0) and answer the health path in time.
database-state	P3009|P3018|migrate resolve|P100[0-9]|P1017|Can.t reach database server|(ECONNREFUSED|connection refused).*(5432|3306)|could not connect to (the )?database	Needs a person, code cannot fix it: the database itself (a failed migration: prisma migrate resolve; or it cannot be reached).
memory	JavaScript heap out of memory|ENOMEM|exit code 137|signal: killed|Killed$|out of memory	The build ran out of memory: raise the build machine size, or NODE_OPTIONS=--max-old-space-size for Node.
timeout	Build exceeded maximum duration|timed out after|deadline exceeded|build time limit	The build hit the time limit: cache dependencies, build less (a monorepo root folder), or raise the limit.
lockfile	frozen-lockfile|lockfile.*(out of date|not up to date|needs to be updated)|npm ci can only install|ERESOLVE|ERR_PNPM_OUTDATED_LOCKFILE|Your lockfile needs to be updated	The lockfile does not match package.json: run the install locally and commit the lockfile.
engine	Unsupported engine|engines?\b.*(node|npm).*(incompatible|required)|requires Node(\.js)? (version )?[>=~^0-9]|Node\.js version .* (is not supported|discontinued)	The Node version of the platform does not fit: set engines.node in package.json or .nvmrc.
module	Module not found|Cannot find module|Can.t resolve|ModuleNotFoundError|No module named|ERR_MODULE_NOT_FOUND|Could not resolve	A module is missing: a dependency not in package.json (only installed locally), or a path with the wrong case.
env	Missing required environment variable|environment variable .* (is )?(not set|missing|undefined|required)|Invalid environment variables|env\.[A-Z_]+ is (undefined|not defined)	A variable is missing in production: deploys env-check <project> names the ones the code reads.
types	error TS[0-9]{4}|Type error:|mypy.*error	A type check failed: run the type check locally (tsc --noEmit) and fix the file it names.
runtime-type	TypeError: .* is not a function|TypeError: Cannot read propert	The code threw while it ran (often while prerendering), so a type check may pass: follow the stack trace to the value that is undefined or not a function.
lint	ESLint|eslint.*error|Lint(ing)? failed|prettier.*(check|differ)	Linting failed in the build: run the linter locally, or keep it out of the production build.
syntax	SyntaxError|Unexpected token|Parse error|unexpected end of file	A syntax error in the file the line names.
database	prisma migrate|relation .* does not exist|P[0-9]{4}:|migration.*(failed|error)|ECONNREFUSED.*(5432|3306)|could not connect to (the )?(database|server)	The database step failed: a migration, or the build cannot reach the database (address, network rules).
network	ENOTFOUND|ECONNRESET|ETIMEDOUT|EAI_AGAIN|socket hang up|429 Too Many Requests|registry\.npmjs\.org.*(5[0-9][0-9]|timeout)	A network error while installing: often gone on a second try (deploys flaky shows whether it is usual).
permission	EACCES|permission denied|Operation not permitted	A file or folder could not be read or written: check the build command and file modes (chmod +x for scripts).
command	command not found|not found: |No such file or directory	A tool or file the build calls is not there: the build command, a missing script, or a tool the image lacks.
exit	exited with (code|status) [1-9]|Command ".*" exited with [1-9]|npm ERR! code ELIFECYCLE|error Command failed	The build command failed; the lines just above this one in deploys logs say why.'

# error_kind_of: stdin is a log. One JSON object {kind, fix, line, n} for the first rule that matches, else nothing.
error_kind_of() {
  local log kind re fix hit
  # A warning names no cause (npm warn ERESOLVE comes before the line that failed the build): blanked, so the line
  # numbers stay.
  log="$(sed -E 's/^.*npm (warn|WARN)[ :!].*$//')"
  while IFS=$'\t' read -r kind re fix; do
    [ -n "$kind" ] || continue
    hit="$(grep -n -i -E -m 1 -- "$re" <<<"$log" 2>/dev/null)" || continue  # no pipe: grep -m 1 would end printf with SIGPIPE
    jq -nc --arg k "$kind" --arg f "$fix" --arg l "${hit#*:}" --argjson n "${hit%%:*}" '{kind:$k, fix:$f, line:($l | .[0:300]), n:$n}'
    return 0
  done <<<"$ERROR_KIND_RULES"
  return 1
}

# The line that makes a build one for a person (the database, not the code); fails when the code may fix it.
error_kind_needs_human() { error_kind_of | jq -er 'select(.kind == "database-state") | .line'; }  # stdin: a masked log

# error_kind_fix <kind>: the usual fix of a kind, as the rules above write it.
error_kind_fix() { awk -F'\t' -v k="$1" '$1 == k { print $3; exit }' <<<"$ERROR_KIND_RULES"; }

# error_kind_failing <lines>: for each project `deploys failing` names, the kind of its newest build log.
error_kind_failing() {
  local f names n log k rows='[]'
  f="$("$SELF" failing --json 2>/dev/null)" || true
  names="$(jq -r '(.projects // [])[] | select((.platform // "") != "github") | if (.platform // "") == "" then (.name // empty) else (if .name then "\(.platform):\(.name)" else empty end) end' <<<"$([ -n "$f" ] && printf '%s' "$f" || echo '{}')" 2>/dev/null | sort -u)" || names=""
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    log="$("$SELF" logs "$n" "$1" 2>/dev/null)" || true
    k="$(printf '%s\n' "$log" | af_mask | error_kind_of)" || k='{"kind":null,"fix":null,"line":null,"n":null}'
    rows="$(jq -c --arg n "$n" --argjson k "$k" --argjson read "$([ -n "$log" ] && echo true || echo false)" '. + [{project:$n, read:$read} + $k]' <<<"$rows")"
  done <<<"$names"
  if [ "${json:-0}" = 1 ]; then jq -c '{projects:.}' <<<"$rows"
  else jq -r 'if length == 0 then "Nothing fails right now (deploys failing)."
    else .[] | "\(.project): " + (if .read | not then "the log could not be read (deploys logs \(.project))"
      elif .kind == null then "no known kind (deploys logs \(.project))" else "\(.kind) – \(.fix)" end) end' <<<"$rows"; fi
}

x_error_kind_main() {
  local p="" stdin=0 lines=300 log out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --stdin) stdin=1 ;;
      --failing) stdin=2 ;;
      --lines) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--lines takes a number" ;; esac; lines="$2"; shift ;;
      -*) die_usage "Usage: deploys error-kind <project>|--stdin [--lines 300] [--json]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys error-kind <project>|--stdin [--lines 300] [--json]"; p="$1" ;;
    esac
    shift
  done
  if [ "$stdin" = 2 ]; then [ -z "$p" ] || die_usage "Either a project or --failing"; error_kind_failing "$lines"; return $?; fi
  if [ "$stdin" = 1 ]; then [ -z "$p" ] || die_usage "Either a project or --stdin"; log="$(cat)"
  else
    [ -n "$p" ] || die_usage "Usage: deploys error-kind <project>|--stdin [--lines 300] [--json]"
    log="$("$SELF" logs "$p" "$lines" 2>/dev/null)" || [ -n "$log" ] || die "Could not read the build log of $p (deploys logs $p)"
  fi
  out="$(printf '%s\n' "$log" | af_mask | error_kind_of)" || out=""
  if [ "${json:-0}" = 1 ]; then
    if [ -n "$out" ]; then echo "$out"; else echo '{"kind":null,"fix":null,"line":null,"n":null}'; fi
  elif [ -n "$out" ]; then
    jq -r '"Kind: \(.kind)", "Line \(.n): \(.line)", "Fix:  \(.fix)"' <<<"$out"
  else
    echo "No known kind of failure in these lines. deploys ai explain${p:+ $p} reads them with a model (needs a key)."
  fi
  [ -n "$out" ]
}
