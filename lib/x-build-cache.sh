# shellcheck shell=bash
# lib/x-build-cache.sh — `deploys build-cache`: one remote cache for Turborepo (and Next.js builds through Turborepo)
# that this Mac, the Claude Code cloud sessions and the night runs share, so a build done once is not done again.
#
#   deploys build-cache setup vercel --team <slug>      Vercel Remote Cache (free on every plan, fair use; also without hosting there)
#   deploys build-cache setup self --url <https://…> [--team <name>]   a cache server of your own (e.g. ducktors/turborepo-remote-cache)
#   deploys build-cache set-token | forget-token       the cache token, from stdin, into the keychain (never on a command line)
#   deploys build-cache on|off <owner/repo>... | --all  use the cache for these repos (off by default)
#   deploys build-cache env <owner/repo> [--json]       the variables without the token (TURBO_TEAM, TURBO_API), to export
#   deploys build-cache exec [--repo <owner/repo>] -- <command> ...   runs the command with the cache on (the token from the keychain)
#   deploys build-cache cloud [<owner/repo>]            what to set in the Claude Code cloud environment
#   deploys build-cache check [<dir>]                   whether the repo in <dir> (default .) can use it: turbo.json, outputs, .gitignore
#   deploys build-cache status [--json]                 the backend, whether a token is saved (never the token), the repos
#
# Turborepo reads TURBO_TOKEN, TURBO_TEAM and TURBO_API (only for a server of your own). The token comes from the
# keychain (service deploy-center-build-cache) or from DEPLOYS_BUILD_CACHE_TOKEN; it is put into the environment of the
# one command `exec` runs and nowhere else: never printed, never in a file of the repo, never in the journal. In a cloud
# session the token is a network secret of the environment for the cache's host (the proxy puts it into the request),
# and TURBO_TOKEN there is only a stand-in. A plain Next.js repo gets the cache through a turbo.json (`check` prints one).
# Sourced by deploys; uses CONFIG_DIR, atomic_write, require_write, die, die_usage, json.
# x-command: build-cache | one Turborepo remote cache (Vercel's free one or your own) for this Mac, cloud sessions and night runs; token in the keychain | deploys build-cache [setup|set-token|forget-token|on|off|env|exec|cloud|check|status] [--json]

BC_FILE="$CONFIG_DIR/build-cache.json"   # {kind:"vercel"|"self", team, url, repos:[…]}
BC_KEYCHAIN="deploy-center-build-cache"
BC_REPO_RE='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'

bc_conf() {
  local c=""; [ -s "$BC_FILE" ] && c="$(jq -c 'select(type == "object")' "$BC_FILE" 2>/dev/null || true)"
  [ -n "$c" ] || c='{}'; jq -c '.repos = ((.repos // []) | map(select(type == "string")))' <<<"$c"
}
bc_save() { mkdir -p "$CONFIG_DIR"; atomic_write "$BC_FILE"; }
bc_token() {
  if [ -n "${DEPLOYS_BUILD_CACHE_TOKEN:-}" ]; then printf '%s' "$DEPLOYS_BUILD_CACHE_TOKEN"; return; fi
  command -v security >/dev/null 2>&1 || return 0
  security find-generic-password -a "${USER:-$(id -un)}" -s "$BC_KEYCHAIN" -w 2>/dev/null || true
}
bc_has_token() { [ -n "$(bc_token)" ]; }
bc_repo_on() { bc_conf | jq -e --arg r "$1" '.kind != null and (.repos | index($r)) != null' >/dev/null 2>&1; }

# bc_vars <owner/repo>: the variables without the token, "NAME=value" a line; nothing when the repo is off. Pure but for the file.
bc_vars() {
  bc_repo_on "$1" || return 0
  bc_conf | jq -r '"TURBO_TEAM=\(.team)", (if .kind == "self" then "TURBO_API=\(.url)" else empty end)'
}

# bc_repo_of <dir>: owner/repo of its GitHub origin, or nothing.
bc_repo_of() {
  local u; u="$(git -C "$1" remote get-url origin 2>/dev/null)" || return 0
  u="${u%.git}"; case "$u" in *github.com[:/]*) u="${u#*github.com[:/]}" ;; *) return 0 ;; esac
  [[ "$u" =~ $BC_REPO_RE ]] && echo "$u"
}

bc_setup() {
  local kind="${1:-}" team="" url=""; [ "$#" -eq 0 ] || shift
  while [ "$#" -gt 0 ]; do
    case "$1" in --team) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; team="$2"; shift ;; --url) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; url="$2"; shift ;; *) die "Usage: deploys build-cache setup vercel --team <slug> | self --url <https://…> [--team <name>]" ;; esac; shift
  done
  case "$kind" in
    vercel) [[ "$team" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ ]] || die "Usage: deploys build-cache setup vercel --team <slug> (the Vercel team, or your own account's slug on Hobby)"
            [ -z "$url" ] || die_usage "--url is for a server of your own (setup self)" ;;
    self) url="${url%/}"
          [[ "$url" =~ ^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._/-]*)?$ ]] || [[ "$url" =~ ^http://(localhost|127\.0\.0\.1)(:[0-9]{1,5})?(/[A-Za-z0-9._/-]*)?$ ]] \
            || die "Usage: deploys build-cache setup self --url https://cache.example.com [--team <name>] (https, or http only on localhost)"
          [ -n "$team" ] || team="team_deploys"
          [[ "$team" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$ ]] || die_usage "--team is letters, digits, - and _" ;;
    *) die "Usage: deploys build-cache setup vercel --team <slug> | self --url <https://…> [--team <name>]" ;;
  esac
  require_write "build-cache setup"
  bc_conf | jq -c --arg k "$kind" --arg t "$team" --arg u "$url" '.kind = $k | .team = $t | (if $u == "" then del(.url) else .url = $u end)' | bc_save
  echo "Build cache: $kind, team $team${url:+, $url}."
  bc_has_token || echo "Save its token next: pbpaste | deploys build-cache set-token$([ "$kind" = vercel ] && echo " (a Vercel access token: vercel.com/account/tokens)")"
}

bc_token_cmd() {  # set|forget
  command -v security >/dev/null 2>&1 || die "No keychain here: set DEPLOYS_BUILD_CACHE_TOKEN in the environment instead"
  if [ "$1" = forget ]; then
    if security delete-generic-password -a "${USER:-$(id -un)}" -s "$BC_KEYCHAIN" >/dev/null 2>&1; then echo "Build cache token removed."; else echo "No build cache token was saved."; fi; return 0
  fi
  local key
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf '%s' "$key" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys build-cache set-token"
  case "$key" in *[!A-Za-z0-9._-]*) die "That does not look like a cache token" ;; esac
  printf 'add-generic-password -U -a %s -s %s -w %s\n' "${USER:-$(id -un)}" "$BC_KEYCHAIN" "$key" | security -i >/dev/null || die "The token could not be saved in the keychain"
  echo "Build cache token saved in the keychain."
}

bc_switch() {  # on|off <repo>... | --all
  local to="$1" all=0 want="[]" r; shift
  [ "$#" -gt 0 ] || die "Usage: deploys build-cache $to <owner/repo>... | --all"
  for r in "$@"; do
    case "$r" in --all) all=1 ;; -*) die_usage "unknown option: $r" ;;
      *) [[ "$r" =~ $BC_REPO_RE ]] || die_usage "not a repo: $r"; want="$(jq -c --arg r "$r" '. + [$r]' <<<"$want")" ;; esac
  done
  [ "$to" = off ] || [ "$(bc_conf | jq -r '.kind // ""')" != "" ] || die "Set up the cache first: deploys build-cache setup vercel --team <slug> (or setup self --url …)"
  if [ "$to" = on ] && [ "$all" = 1 ]; then
    declare -F ng_repos >/dev/null || die "--all needs lib/nightly.sh next to deploys (it lists the repos)."
    want="$(ng_repos | cut -f1 | jq -R . | jq -sc 'map(select(. != "")) | unique')"
  fi
  require_write "build-cache $to"
  if [ "$to" = on ]; then bc_conf | jq -c --argjson w "$want" '.repos = ((.repos + $w) | unique)' | bc_save
  elif [ "$all" = 1 ]; then bc_conf | jq -c '.repos = []' | bc_save
  else bc_conf | jq -c --argjson w "$want" '.repos -= $w' | bc_save; fi
  echo "The build cache is $to for $([ "$all" = 1 ] && [ "$to" = off ] && echo "every repo" || jq -r 'length | "\(.) repo(s)"' <<<"$want")."
}

bc_env() {
  local repo="${1:-}"; [[ "$repo" =~ $BC_REPO_RE ]] || die "Usage: deploys build-cache env <owner/repo> [--json]"
  if [ "${json:-0}" = 1 ]; then bc_vars "$repo" | jq -Rn '[inputs | capture("^(?<k>[A-Z_]+)=(?<v>.*)$") | {(.k): .v}] | add // {}'; return 0; fi
  bc_vars "$repo" | sed "s/^\([A-Z_]*\)=\(.*\)$/export \1='\2'/"
}

# bc_exec [--repo <owner/repo>] -- <command>: the command with the cache variables and the token in its environment.
# A repo that is off, or no token: the command runs all the same, without the remote cache (and says so on stderr).
bc_exec() {
  local repo=""
  while [ "$#" -gt 0 ]; do case "$1" in --repo) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; repo="$2"; shift 2 ;; --) shift; break ;; *) break ;; esac; done
  [ "$#" -gt 0 ] || die "Usage: deploys build-cache exec [--repo <owner/repo>] -- <command> ..."
  [ -n "$repo" ] || repo="$(bc_repo_of .)"
  local vars tok; vars="$(bc_vars "$repo")"
  if [ -z "$vars" ]; then echo "build-cache: off for ${repo:-this folder}; running without the remote cache." >&2; exec "$@"; fi
  tok="$(bc_token)"
  if [ -z "$tok" ]; then echo "build-cache: no token saved (deploys build-cache set-token); running without the remote cache." >&2; exec "$@"; fi
  local line; while IFS= read -r line; do [ -z "$line" ] || export "${line?}"; done <<< "$vars"
  # Turborepo then writes what came from the cache to .turbo/runs in the repo; `deploys perf stacks` counts it.
  ! declare -F perfstacks_note_dir >/dev/null || perfstacks_note_dir "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  export TURBO_RUN_SUMMARY="${TURBO_RUN_SUMMARY:-true}"
  TURBO_TOKEN="$tok" exec "$@"
}

bc_cloud() {
  local c kind host; c="$(bc_conf)"; kind="$(jq -r '.kind // ""' <<<"$c")"
  [ -n "$kind" ] || die "Set up the cache first: deploys build-cache setup vercel --team <slug>"
  if [ "$kind" = vercel ]; then host="api.vercel.com"; else host="$(jq -r '.url' <<<"$c" | sed -E 's#^https?://##; s#[:/].*$##')"; fi
  cat <<EOF
In the Claude Code cloud environment (claude.ai/code: the environment's settings), so cloud sessions and the nightly tests use the same cache:

1. Environment variables (no secret in them):
$(jq -r '"     TURBO_TEAM=\(.team)", (if .kind == "self" then "     TURBO_API=\(.url)" else empty end)' <<<"$c")
     TURBO_TOKEN=stand-in        (only switches the remote cache on; the proxy puts the real token in)
2. A network secret for the host $host: header Authorization, Bearer, the value of your cache token.
   Never put the token itself into an environment variable, the setup script or the repo.
3. In a session: turbo run build (or lint, typecheck, test) uses the cache; turbo prints "Remote caching enabled".
EOF
  [ -z "${1:-}" ] || bc_repo_on "$1" || echo "Note: $1 is off here; on this Mac: deploys build-cache on $1"
}

# bc_check <dir>: can this repo use the cache? One line per finding; exit 1 when it cannot yet.
bc_check() {
  local d="${1:-.}" rc=0
  [ -d "$d" ] || die "No folder: $d"
  if [ -f "$d/turbo.json" ]; then
    echo "ok    turbo.json is there"
    jq -e '[(.tasks // .pipeline // {}) | .[] | .outputs // empty] | length > 0' "$d/turbo.json" >/dev/null 2>&1 \
      && echo "ok    tasks name their outputs" || { echo "warn  no task names outputs: a cache hit restores nothing (e.g. \"outputs\": [\".next/**\", \"!.next/cache/**\", \"dist/**\"])"; }
  elif [ -f "$d/package.json" ] && jq -e '((.dependencies // {}) + (.devDependencies // {})) | has("next")' "$d/package.json" >/dev/null 2>&1; then
    rc=1
    echo "todo  a Next.js app without turbo.json: next build has no remote cache of its own. Add turbo (npm i -D turbo) and this turbo.json, then build with npx turbo run build:"
    echo '      {"$schema": "https://turborepo.com/schema.json", "tasks": {"build": {"outputs": [".next/**", "!.next/cache/**"]}, "lint": {}, "typecheck": {}, "test": {}}}'
  else rc=1; echo "todo  no turbo.json: the cache is for Turborepo (turbo run …)"; fi
  if [ -d "$d/.git" ] || git -C "$d" rev-parse --git-dir >/dev/null 2>&1; then
    git -C "$d" check-ignore -q .turbo 2>/dev/null && echo "ok    .turbo is ignored by git" || echo "warn  add .turbo to .gitignore (the local cache folder)"
  fi
  local r; r="$(bc_repo_of "$d")"
  if [ -n "$r" ]; then bc_repo_on "$r" && echo "ok    the cache is on for $r" || echo "todo  deploys build-cache on $r"; fi
  return "$rc"
}

bc_status_json() {
  local tok=false; bc_has_token && tok=true
  bc_conf | jq -c --argjson tok "$tok" '{kind:(.kind // null), team:(.team // null), url:(.url // null), tokenSaved:$tok, repos:.repos}'
}

x_build_cache_main() {
  local cmd="${1:-status}"; [ "$#" -eq 0 ] || shift
  case "$cmd" in
    setup) bc_setup "$@" ;;
    set-token) require_write "build-cache set-token"; bc_token_cmd set ;;
    forget-token) bc_token_cmd forget ;;
    on|off) bc_switch "$cmd" "$@" ;;
    env) bc_env "$@" ;;
    exec) bc_exec "$@" ;;
    cloud) bc_cloud "$@" ;;
    check) bc_check "$@" ;;
    status)
      if [ "${json:-0}" = 1 ]; then bc_status_json; return 0; fi
      bc_status_json | jq -r 'if .kind == null then "No build cache set up. Free: deploys build-cache setup vercel --team <slug>; your own: setup self --url <https://…>"
        else "Build cache: \(.kind), team \(.team)\(if .url then ", \(.url)" else "" end); token \(if .tokenSaved then "saved" else "missing (deploys build-cache set-token)" end)",
             "On for: \(if (.repos | length) == 0 then "no repo yet (deploys build-cache on <owner/repo>)" else .repos | join(", ") end)" end' ;;
    *) die "Usage: deploys build-cache [setup|set-token|forget-token|on|off|env|exec|cloud|check|status] [--json]" ;;
  esac
}
