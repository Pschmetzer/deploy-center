# shellcheck shell=bash
# lib/x-env-check.sh — `deploys env-check <project>`: environment variables the waiting code reads that production has not.
#
#   deploys env-check <project> [--json]
#
# The lines added since the live commit (GitHub compare) are searched for process.env.X, import.meta.env.X, os.environ,
# os.getenv, Deno.env.get, ENV["X"], Go os.Getenv, Rust env::var, PHP and Java getenv; the names are compared with the production NAMES of the host (the same
# <p>_env_names that env-diff uses, values are never read into output). Only names and file names are printed, never a
# line of code. Tests, docs and example files are not searched; variables the host or the framework sets are not
# reported. Exit 1 when a name is missing (3 when none is, but not every file could be searched), so it can gate a deploy: `deploys env-check web && deploys deploy web`.
# Nothing is deployed. Sourced by deploys; uses resolve, safe_name, die, die_usage, githost_of, default_branch_of, SELF.
# x-command: env-check | environment variables the waiting code reads that production does not have (names only, exit 1 as a gate) | deploys env-check <project> [--json]

# envcheck_used: stdin is a GitHub compare answer. {used:[{name, files:[…]}], unread:<files without diff text>, capped}
envcheck_used() {
  jq -c '
    def skipfile: test("(^|/)(tests?|__tests__|__mocks__|spec|e2e|docs?|examples?)/|[._-](test|spec)\\.[a-z]+$|_test\\.[a-z]+$|\\.(md|mdx|txt|lock|snap)$|\\.(example|sample|template)($|\\.)");
    def code: test("\\.([cm]?[jt]sx?|go|rs|php|java|kt|py|rb|vue|svelte|astro|yml|yaml|toml)$");
    def builtin: test("^(NODE_ENV|CI|PORT|HOST|HOSTNAME|HOME|PATH|PWD|USER|SHELL|LANG|TZ|TMPDIR|DEBUG|NEXT_RUNTIME|NEXT_PHASE|MODE|DEV|PROD|SSR|BASE_URL)$|^(VERCEL|RENDER|NETLIFY|AWS_LAMBDA|npm)(_|$)|^NEXT_PUBLIC_VERCEL_");
    def names:
      (scan("(?:process\\.env|import\\.meta\\.env)\\.([A-Za-z_][A-Za-z0-9_]*)") | .[0]),
      (scan("(?:process\\.env|import\\.meta\\.env|os\\.environ|\\bENV)\\[\\s*[\"\u0027]([A-Za-z_][A-Za-z0-9_]*)[\"\u0027]\\s*\\]") | .[0]),
      (scan("(?:os\\.environ\\.get|os\\.getenv|Deno\\.env\\.get|\\bENV\\.fetch)\\(\\s*[\"\u0027]([A-Za-z_][A-Za-z0-9_]*)[\"\u0027]") | .[0]),
      (scan("(?:os\\.Getenv|os\\.LookupEnv|env::var(?:_os)?|\\bgetenv)\\(\\s*[\"\u0027]([A-Za-z_][A-Za-z0-9_]*)[\"\u0027]") | .[0]),
      (scan("\\$_ENV\\[\\s*[\"\u0027]([A-Za-z_][A-Za-z0-9_]*)[\"\u0027]") | .[0]),
      (scan("\\{([^{}]*)\\}\\s*=\\s*(?:process\\.env|import\\.meta\\.env)\\b") | .[0] | split(",")[]
        | capture("^\\s*(?<n>[A-Za-z_][A-Za-z0-9_]*)")? | .n);
    ([.files[]? | select((.filename | code) and (.filename | skipfile | not) and (.status != "removed"))]) as $f
    | { used: ([ $f[] | .filename as $n | (.patch // "") | split("\n")[] | select(startswith("+")) | names
                 | select(builtin | not) | {name: ., file: ($n | gsub("[\\x00-\\x1f\\x7f]"; "?"))} ]
               | group_by(.name) | map({name: .[0].name, files: ([.[].file] | unique)})),
        unread: ([$f[] | select(.patch == null and ((.additions // 0) > 0))] | length),
        capped: (((.files // []) | length) >= 300) }'
}

# envcheck_missing <names JSON>: stdin is envcheck_used; the used names that production does not have.
envcheck_missing() {
  jq -c --argjson have "$1" '
    ([ $have[] | select(.targets | if type == "array" then index("production") else . == "production" end) | .key ]) as $p
    | {checked: (.used | length), missing: [.used[] | select(.name as $n | $p | index($n) | not)], unread, capped}'
}

x_env_check_main() {
  local p="" j repo base ref cmp used names out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -*) die_usage "Unknown option $1. Usage: deploys env-check <project> [--json]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys env-check <project> [--json]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys env-check <project> [--json]"
  safe_name "$p"; resolve "$p"; p="$PNAME"
  if [ "$PLAT" = hook ] || ! declare -F "${PLAT}_env_names" >/dev/null; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$p" --arg pl "$PLAT" '{project:$p, platform:$pl, exposed:false}'
    else echo "$(meta_str "$PLAT" label) does not list environment variables here: nothing to compare."; fi
    return 0
  fi
  j="$(DEPLOYS_ONLY="$p" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null | jq -c --arg p "$p" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // empty')"
  [ -n "$j" ] || die "$p not found"
  repo="$(jq -r '.repo // empty' <<<"$j")"; base="$(jq -r '.lastSha // empty' <<<"$j")"; ref="$(jq -r '.ref // empty' <<<"$j")"
  [ -n "$repo" ] || die "$p has no known repo"
  [ -n "$base" ] || die "The live commit of $p is not known, so there is nothing to compare."
  [ -n "$ref" ] || ref="$(default_branch_of "$repo")"
  [ -n "$ref" ] || die "$p has no known branch"
  case "$(githost_of "$repo")" in gitlab|bitbucket) false ;; esac || die "env-check reads GitHub compare data; GitLab and Bitbucket repos are not covered."
  cmp="$(gh api --cache 5m "repos/$repo/compare/$base...$(ref_enc "$ref")" 2>/dev/null)" \
    || die "GitHub could not compare what is live with $ref (rewritten branch, or gh not logged in?)"
  used="$(envcheck_used <<<"$cmp")" || die "The waiting changes of $p could not be read."
  names="$("${PLAT}_env_names" "$PID")" || die "The environment variable names of $p could not be read."
  out="$(envcheck_missing "$names" <<<"$used")" || die "The environment variable names of $p could not be read (unexpected answer)."
  if [ "${json:-0}" = 1 ]; then jq -c --arg p "$p" --arg pl "$PLAT" '{project:$p, platform:$pl, exposed:true} + .' <<<"$out" | jq .
  else
    jq -r --arg p "$p" '
      (if (.missing | length) == 0 then "Every variable the waiting code of \($p) reads is set in production (\(.checked) checked)."
       else "Read by the waiting code of \($p), not set in production:", (.missing[] | "  \(.name)  (\(.files | join(", ")))"),
         "Shared or build-time variables of the host may not be listed here." end),
      (if .unread > 0 then "\(.unread) file(s) came without diff text and were not searched." else empty end),
      (if .capped then "GitHub lists 300 files at most: the rest were not searched." else empty end)' <<<"$out"
  fi
  [ "$(jq '.missing | length' <<<"$out")" = 0 ] || return 1
  # Nothing missing in what was searched, but not everything was: not the same as "all set".
  [ "$(jq '.unread > 0 or .capped' <<<"$out")" = false ] || return 3
}
