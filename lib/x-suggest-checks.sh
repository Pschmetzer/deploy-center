# shellcheck shell=bash
# lib/x-suggest-checks.sh — `deploys suggest-checks`: which addresses to ask after a deploy, and which text to expect, read from the
# routes in the code. For `deploys verify --path <path> --match <text>`.
#
#   deploys suggest-checks [<dir>] [--max 8] [--json]
#   deploys suggest-checks [<dir>] --save <platform:project>     the health route goes to health-paths.json (deploys verify reads it)
#
# Knows Next.js (app and pages), SvelteKit, Astro, Nuxt, and health routes of Express, Fastify, Hono, Flask and FastAPI. Routes with
# a parameter, admin and login pages are left out. The text is the page's first plain <h1>. By rules, no model, no network.
# Sourced by deploys; uses CONFIG_DIR, atomic_write, die, die_usage, json.
# x-command: suggest-checks | paths and texts to check after a deploy, read from the routes in the code (Next, SvelteKit, Astro, Nuxt, health routes) | deploys suggest-checks [<dir>] [--max 8] [--save <platform:project>] [--json]

# sugg_route <file relative to the project>: "<page|api> <path>" of that file, or nothing.
sugg_route() {
  local f="${1#./}" r="" k=page
  f="${f#apps/*/}"; f="${f#src/}"
  case "$f" in
    app/page.*|app/*/page.*) r="${f#app/}"; r="${r%page.*}" ;;
    app/*/route.*) r="${f#app/}"; r="${r%route.*}"; k=api ;;
    pages/api/*) r="${f#pages/}"; r="${r%.*}"; k=api ;;
    server/api/*|server/routes/*) r="${f#server/}"; r="${r#routes/}"; r="${r%.*}"; r="${r%.get}"; k=api ;;
    pages/_*|pages/*/_*) return 0 ;;
    pages/*) r="${f#pages/}"; r="${r%.*}" ;;
    routes/+page.svelte|routes/*/+page.svelte) r="${f#routes/}"; r="${r%+page.svelte}" ;;
    routes/*/+server.*) r="${f#routes/}"; r="${r%+server.*}"; k=api ;;
    *) return 0 ;;
  esac
  # A route group (name) is not part of the address; @slot, [id] and (.)intercept are no plain page.
  case "$r" in *"["*|*@*|*"(."*) return 0 ;; esac
  r="$(printf '%s' "/$r" | sed -E 's#\([^/)]*\)/##g; s#/index$#/#; s#//+#/#g; s#(.)/$#\1#')"
  [[ "$r" =~ ^/[A-Za-z0-9._~/-]{0,100}$ ]] || return 0
  case "$r" in */404|*/500|*/admin*|*/login*|*/signin*|*/logout*|*/auth/*|*/dashboard*|*/account*) return 0 ;; esac
  printf '%s %s\n' "$k" "$r"
}

x_suggest_checks_main() {
  local dir="." max=8 save="" f kr k r h rows="" out usage="Usage: deploys suggest-checks [<dir>] [--max 1 to 50] [--save <platform:project>] [--json]" seen=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --max) max="${2:-}"; [[ "$max" =~ ^[0-9]{1,2}$ ]] && max=$((10#$max)) && [ "$max" -ge 1 ] && [ "$max" -le 50 ] || die_usage "$usage"; shift ;;
      --save) save="${2:-}"; [[ "$save" =~ ^[a-z]+:[A-Za-z0-9._-]+$ ]] || die_usage "--save takes platform:project, for example render:shop-api"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$seen" ] || die_usage "$usage"; dir="$1"; seen=1 ;;
    esac
    shift
  done
  [ -d "$dir" ] || die "$dir is not a folder."
  while IFS= read -r f; do
    kr="$(sugg_route "$f")"; [ -n "$kr" ] || continue
    k="${kr%% *}"; r="${kr#* }"; h=""
    # Only a health route of an API is asked: another one may need a login or change something.
    if [ "$k" = api ]; then case "$r" in */health|*/healthz|*/healthcheck|*/ping|*/ready|*/readyz|*/status) k=health ;; *) continue ;; esac
    else h="$(tr '\n' ' ' < "$dir/$f" 2>/dev/null | sed -nE 's/.*<h1[^>{]*>[[:space:]]*([^<>{}]{3,80})<\/h1>.*/\1/p' | head -n 1 | sed -E 's/[[:space:]]+/ /g; s/ $//')"; fi
    rows="$rows$(printf '%s\037%s\037%s\037%s' "$k" "$r" "$h" "$f")"$'\n'
  done < <(cd "$dir" && find . \( -name node_modules -o -name .git -o -name .next -o -name dist -o -name build -o -name .svelte-kit -o -name .venv \) -prune -o -type f \
    \( -name 'page.[jt]s*' -o -name 'route.[jt]s' -o -name '+page.svelte' -o -name '+server.[jt]s' -o -path '*/pages/*' -o -path '*/server/api/*' -o -path '*/server/routes/*' \) \
    \( -name '*.js' -o -name '*.jsx' -o -name '*.ts' -o -name '*.tsx' -o -name '*.vue' -o -name '*.astro' -o -name '*.svelte' -o -name '*.mdx' \) -print 2>/dev/null | LC_ALL=C sort | head -n 2000)
  # Health routes written in code: app.get("/healthz"), @app.route("/health").
  while IFS=: read -r f r; do
    [ -n "$r" ] || continue
    r="$(sed -E "s/.*[\"'\`](\/[A-Za-z0-9._~\/-]*)[\"'\`].*/\1/" <<<"$r")"
    case "$r" in /*) rows="$rows$(printf 'health\037%s\037\037%s' "$r" "$f")"$'\n' ;; esac
  done < <(cd "$dir" && grep -rnoE --include='*.js' --include='*.ts' --include='*.mjs' --include='*.py' --exclude-dir=node_modules --exclude-dir=.git --exclude-dir=dist --exclude-dir=.venv --exclude-dir=.next \
    "\.(get|route)\([\"'\`]/([a-z0-9/_-]*/)?(health|healthz|healthcheck|ping|ready|readyz)[\"'\`]" . 2>/dev/null | sed -E 's/^([^:]*):[0-9]+:/\1:/' | head -n 50)
  out="$(printf '%s' "$rows" | jq -Rnc --argjson max "$max" '[inputs | split("\u001f") | select(length >= 4) | {kind:.[0], path:.[1], text:(if .[2] == "" then null else .[2] end), file:(.[3] | ltrimstr("./"))}]
    | group_by(.path) | map(.[0]) | sort_by([(if .kind == "health" then 0 elif .path == "/" then 1 else 2 end), (.path | split("/") | length), .path]) | {routes:length, checks:.[0:$max]}')" || die "The routes could not be read."
  if [ -n "$save" ]; then
    r="$(jq -r '[.checks[] | select(.kind == "health")][0].path // empty' <<<"$out")"
    [ -n "$r" ] || die "No health route in $dir: nothing was saved."
    f="$CONFIG_DIR/health-paths.json"
    [ ! -s "$f" ] || jq -e 'type == "object"' "$f" >/dev/null 2>&1 || die "$f could not be read; it was left as it is (fix or remove it)."
    { if [ -s "$f" ]; then cat "$f"; else echo '{}'; fi; } | jq --arg k "$save" --arg v "$r" '. + {($k): $v}' | atomic_write "$f" || die "Could not write $f"
    echo "Saved: deploys verify asks $r for $save."; return 0
  fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; return 0; fi
  jq -r 'if (.checks | length) == 0 then "No route that this knows in the code." else (.checks[] | "  \(.path)\(if .kind == "health" then "  (health)" else "" end)\(if .text then "  expects: \(.text)" else "" end)  \(.file)"),
    (.checks[0] | "After a deploy: deploys verify <project> --path \(.path)\(if .text then " --match \(.text | @sh)" else "" end)") end' <<<"$out"
}
