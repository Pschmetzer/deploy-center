# shellcheck shell=bash
# lib/logintests-suggest.sh — `deploys logins test suggest|init`: what a repo could say in .deploy-center/test-login.json.
# Sourced by lib/logintests.sh. It only LOOKS at the local checkout: file names, package.json (script names, dependency names,
# the port in the dev script), prisma/schema.prisma, supabase/config.toml. It runs nothing and never opens a .env file.
# What it prints is a suggestion; a command from it still runs only after `deploys logins test approve`.
# Needs tl_checkout, tl_slug, tl_address, tl_describe, tl_projects, tl_project_ok, die, die_usage, require_write, atomic_write.

# TS_* of the last ts_suggest: TS_KIND = command|hint|no-login|described|no-checkout; TS_FW TS_CMD TS_URL TS_USER TS_PENV
# TS_SIGNALS TS_NOTES (one entry per line)
ts_clean() { LC_ALL=C tr -d '\000-\037\177' | cut -c1-80; }

ts_pkg_scripts() { jq -r '.scripts | if type == "object" then keys[] else empty end' "$1/package.json" 2>/dev/null | grep -E '^[A-Za-z0-9][A-Za-z0-9:._-]{0,59}$' || true; }
ts_pkg_deps() { jq -r '[.dependencies, .devDependencies] | map(select(type == "object") | keys[]) | .[]' "$1/package.json" 2>/dev/null | grep -E '^[@A-Za-z0-9][A-Za-z0-9@/._-]{0,79}$' || true; }

ts_runner() {  # <dir>: prefix to run a package.json script, and (second line) to run a package's binary
  if [ -f "$1/pnpm-lock.yaml" ]; then printf 'pnpm run\npnpm exec\n'
  elif [ -f "$1/yarn.lock" ]; then printf 'yarn run\nyarn\n'
  elif [ -f "$1/bun.lockb" ] || [ -f "$1/bun.lock" ]; then printf 'bun run\nbunx\n'
  else printf 'npm run\nnpx\n'; fi
}

ts_find_one() {  # <dir> <find tests…>: the first match below a few levels, outside node_modules and .git
  local d="$1"; shift
  find "$d" -maxdepth 5 \( -name node_modules -o -name .git -o -name vendor -o -name .venv -o -name venv -o -name dist -o -name build \) -prune -o "$@" -print 2>/dev/null | head -n 1
}

# <dir>: sets TS_PORT (a number) and TS_PORTWHY from the dev script, else the framework's default; 3000 when nothing says.
ts_port() {
  local d="$1" line deps="" re1='(-p|--port)[ =]+([0-9]{2,5})' re2='PORT=([0-9]{2,5})'
  TS_PORT=""; TS_PORTWHY=""
  if [ -f "$d/package.json" ]; then
    while IFS= read -r line; do
      if [[ "$line" =~ $re1 ]]; then TS_PORT="${BASH_REMATCH[2]}"; elif [[ "$line" =~ $re2 ]]; then TS_PORT="${BASH_REMATCH[1]}"; fi
      [ -z "$TS_PORT" ] || { TS_PORTWHY="the dev script says $TS_PORT"; return 0; }
    done < <(jq -r '[.scripts.dev, .scripts.start, .scripts["start:dev"], .scripts.serve] | .[] | strings' "$d/package.json" 2>/dev/null || true)
    deps="$(ts_pkg_deps "$d")"
    local pair n p
    for pair in next:3000 nuxt:3000 astro:4321 @sveltejs/kit:5173 @angular/core:4200 react-scripts:3000 @remix-run/dev:5173 vite:5173 @nestjs/core:3000; do
      n="${pair%:*}"; p="${pair##*:}"
      if printf '%s\n' "$deps" | grep -qxF "$n"; then TS_PORT="$p"; TS_PORTWHY="default port of $n"; return 0; fi
    done
  fi
  TS_PORT=3000; TS_PORTWHY="guessed: nothing in the repo names a port"
}

# <port> <why>: a framework's own default, unless the dev script of package.json named a port
ts_default_port() { case "$TS_PORTWHY" in "the dev script"*) ;; *) TS_PORT="$1"; TS_PORTWHY="$2"; TS_URL="http://localhost:$1" ;; esac; }

ts_add() { TS_SIGNALS="${TS_SIGNALS}${TS_SIGNALS:+
}$1"; }
ts_note() { TS_NOTES="${TS_NOTES}${TS_NOTES:+
}$1"; }

# <checkout>: its code (tracked or new files, not the ignored ones) names DEPLOY_CENTER_TEST_USER.
ts_reads_user() { git -C "$1" grep -qF --untracked DEPLOY_CENTER_TEST_USER -- . ':!*.md' 2>/dev/null; }

# <project>: fills TS_*; returns 0 always (TS_KIND says what was found).
ts_suggest() {
  local p="$1" d scripts deps r pm pmx s name seed="" w lib f
  TS_KIND=""; TS_FW=""; TS_CMD=""; TS_URL=""; TS_USER=""; TS_PENV=""; TS_SIGNALS=""; TS_NOTES=""
  if tl_describe "$p" 2>/dev/null; then TS_KIND=described; TS_CMD="$TL_CMD"; TS_URL="$TL_URL"; TS_USER="$TL_USER"; TS_NOTES="the project says already how its account is made ($TL_SRC)"; return 0; fi
  d="$(tl_checkout "$p")"
  if [ -z "$d" ] || [ ! -d "$d" ]; then TS_KIND=no-checkout; TS_NOTES="no checkout of $p found (repos.json)"; return 0; fi
  scripts=""; deps=""; pm="npm run"; pmx="npx"
  if [ -f "$d/package.json" ]; then
    scripts="$(ts_pkg_scripts "$d")"; deps="$(ts_pkg_deps "$d")"
    r="$(ts_runner "$d")"; pm="$(sed -n 1p <<<"$r")"; pmx="$(sed -n 2p <<<"$r")"
  fi
  # signs of a sign-in
  while IFS= read -r lib; do
    [ -n "$lib" ] && ts_add "auth package $(printf '%s' "$lib" | ts_clean)"
  done < <(printf '%s\n' "$deps" | grep -E '^(next-auth|@auth/.+|better-auth|lucia|lucia-auth|passport|passport-.+|@clerk/.+|@supabase/.+|@auth0/.+|firebase|@firebase/.+|iron-session|@kinde-oss/.+|@workos-inc/.+|@nuxt/auth|@sidebase/nuxt-auth|express-session|jsonwebtoken)$' | head -n 5)
  [ -f "$d/manage.py" ] && ts_add "Django project (accounts are built in)"
  if [ -f "$d/artisan" ]; then
    if [ -f "$d/app/Models/User.php" ] || grep -qsE 'laravel/(breeze|jetstream|fortify|sanctum|ui)' "$d/composer.json"; then ts_add "Laravel with users"; fi
  fi
  if [ -f "$d/config/routes.rb" ] || [ -f "$d/bin/rails" ]; then
    if [ -f "$d/app/models/user.rb" ] || grep -qsE "devise|has_secure_password|bcrypt" "$d/Gemfile"; then ts_add "Rails with users"; fi
  fi
  grep -qsiE '^model[[:space:]]+(User|Account)\b' "$d/prisma/schema.prisma" && ts_add "Prisma model User"
  grep -qsE '^\[auth\]' "$d/supabase/config.toml" && ts_add "local Supabase with auth"
  if [ -n "$(ts_find_one "$d" -type f \( -iname 'login*' -o -iname 'signin*' -o -iname 'sign-in*' -o -iname 'sign_in*' \))" ] \
     || [ -n "$(ts_find_one "$d" -type d \( -iname 'login' -o -iname 'signin' -o -iname 'sign-in' -o -iname 'sign_in' \))" ]; then ts_add "a login page in the code"; fi
  # a seed script by name
  for name in seed:test-user seed:test test-user test:user create-test-user create-user user:create db:seed:test db:seed seed; do
    if printf '%s\n' "$scripts" | grep -qxF "$name"; then seed="$name"; break; fi
  done
  [ -z "$seed" ] || ts_add "script \"$seed\" in package.json"
  # nothing that looks like a sign-in
  if [ -z "$TS_SIGNALS" ]; then
    TS_KIND=no-login; TS_SIGNALS=""; TS_NOTES="no sign-in found: no login page, no auth package, no user model, no seed script. Probably a plain website."
    return 0
  fi
  ts_port "$d"; TS_URL="http://localhost:$TS_PORT"
  s="$(tl_slug "$p")"
  # A general seed (demo data, into whatever database is set) is no suggestion unless the repo's code reads the test user's name:
  # it would run, exit 0 and be called "ready" without the account.
  case "$seed" in db:seed|seed) ts_reads_user "$d" || seed="" ;; esac
  if [ -n "$seed" ]; then
    TS_FW="package.json"; TS_CMD="$pm $seed"; TS_PENV="TEST_USER_PASSWORD"; TS_KIND="command"
    ts_note "The script must read the password from the first line of stdin (or the variable TEST_USER_PASSWORD) and the user name from DEPLOY_CENTER_TEST_USER. A seed that does not take them makes some other account. Read it before you approve."
  elif [ -f "$d/package.json" ] && jq -e '.prisma.seed | strings' "$d/package.json" >/dev/null 2>&1 && ts_reads_user "$d"; then
    TS_FW="prisma"; TS_CMD="$pmx prisma db seed"; TS_PENV="TEST_USER_PASSWORD"; TS_KIND="command"
    ts_note "prisma db seed runs the seed of the repo: it must create the user DEPLOY_CENTER_TEST_USER with the password from TEST_USER_PASSWORD."
  elif [ -f "$d/manage.py" ]; then
    TS_FW="django"; TS_KIND="command"; ts_default_port 8000 "Django's runserver default"
    TS_CMD="python manage.py shell -c 'import os,sys; from django.contrib.auth import get_user_model; U=get_user_model(); f=U.USERNAME_FIELD; u,_=U.objects.get_or_create(**{f: os.environ[\"DEPLOY_CENTER_TEST_USER\"]}); u.set_password(sys.stdin.readline().strip()); u.save()'"
    ts_note "Uses python from your PATH: start the virtualenv first or change the interpreter. If USERNAME_FIELD is an email, give a \"user\" that is one."
  elif [ -f "$d/artisan" ]; then
    TS_FW="laravel"; ts_default_port 8000 "artisan serve default"; TS_KIND="command"; TS_USER="dctest-$s@example.test"
    TS_CMD="php artisan tinker --execute='\$p = trim(fgets(STDIN)); \\App\\Models\\User::updateOrCreate([\"email\" => getenv(\"DEPLOY_CENTER_TEST_USER\")], [\"name\" => \"Test\", \"password\" => bcrypt(\$p)]);'"
    ts_note "Assumes App\\Models\\User with email, name and password columns (the default). The command needs tinker (Laravel 9 or newer)."
  elif [ -f "$d/bin/rails" ] || [ -f "$d/config/routes.rb" ]; then
    TS_FW="rails"; ts_default_port 3000 "Rails default"; TS_KIND="command"; TS_USER="dctest-$s@example.test"
    TS_CMD="bin/rails runner 'u = User.find_or_initialize_by(email: ENV[\"DEPLOY_CENTER_TEST_USER\"]); u.password = STDIN.gets.to_s.strip; u.save!'"
    ts_note "Assumes a User model with email and password (Devise or has_secure_password). Adjust it if yours differs."
  else
    TS_KIND=hint
    if [ -f "$d/prisma/schema.prisma" ]; then TS_FW="prisma"; ts_note "Prisma found, but no seed script: add a script seed:test-user (see docs/TEST-LOGINS.md) and run this again."
    elif printf '%s\n' "$deps" | grep -qE '^drizzle-(orm|kit)$'; then TS_FW="drizzle"; ts_note "Drizzle found, but no seed script: add a script seed:test-user that inserts the user (see docs/TEST-LOGINS.md) and run this again."
    elif [ -f "$d/supabase/config.toml" ]; then TS_FW="supabase"; ts_note "Local Supabase found: add a script seed:test-user that creates the user through the local auth API (see docs/TEST-LOGINS.md). Never supabase db reset."
    else ts_note "A sign-in exists, but nothing here says how to make a user: add a script seed:test-user (see docs/TEST-LOGINS.md) and run this again."; fi
    if [ -f "$d/prisma/schema.prisma" ] && [ -z "$TS_FW" ]; then TS_FW="prisma"; fi
    [ ! -f "$d/supabase/config.toml" ] || [ "$TS_FW" = supabase ] || ts_note "Local Supabase found as well."
    TS_URL=""
  fi
  [ -n "$TS_USER" ] || TS_USER="dctest-$s"
  if [ -n "$TS_URL" ] && ! tl_address "$TS_URL" >/dev/null; then TS_KIND=hint; TS_CMD=""; ts_note "The address $TS_URL is not a test address."; fi
  return 0
}

ts_json() {  # <project>: the last ts_suggest as one JSON line
  local sig notes
  sig="$(printf '%s' "$TS_SIGNALS" | jq -Rsc 'split("\n") | map(select(. != ""))')"; notes="$(printf '%s' "$TS_NOTES" | jq -Rsc 'split("\n") | map(select(. != ""))')"
  jq -nc --arg p "$1" --arg k "$TS_KIND" --arg fw "$TS_FW" --arg c "$TS_CMD" --arg u "$TS_URL" --arg n "$TS_USER" --arg e "$TS_PENV" --arg pw "${TS_PORTWHY:-}" --argjson s "$sig" --argjson no "$notes" \
    '{project: $p, kind: $k, framework: (if $fw == "" then null else $fw end), command: (if $c == "" then null else $c end), url: (if $u == "" then null else $u end),
      user: (if $n == "" or $k == "no-login" or $k == "no-checkout" then null else $n end), passwordEnv: (if $e == "" then null else $e end),
      portFrom: (if $pw == "" or $u == "" then null else $pw end), signals: $s, notes: $no}'
}

ts_text() {  # <project>
  echo "Project:  $1"
  case "$TS_KIND" in
    command|hint) [ -z "$TS_FW" ] || echo "Found:    $TS_FW"; [ -z "$TS_SIGNALS" ] || printf '%s\n' "$TS_SIGNALS" | sed 's/^/Sign-in:  /'
      [ "$TS_KIND" = command ] && { echo "Command:  $TS_CMD"; echo "Address:  $TS_URL (${TS_PORTWHY:-})"; echo "User:     $TS_USER"; } ;;
    no-login) echo "State:    no sign-in found" ;;
    *) ;;
  esac
  [ -z "$TS_NOTES" ] || printf '%s\n' "$TS_NOTES" | sed 's/^/Note:     /'
}

# the contents of .deploy-center/test-login.json for the last suggestion
ts_file_json() {
  jq -nc --arg c "$TS_CMD" --arg u "$TS_URL" --arg n "$TS_USER" --arg e "$TS_PENV" --arg dflt "dctest-$(tl_slug "$1")" \
    '{command: $c, url: $u} + (if $n != "" and $n != $dflt then {user: $n} else {} end) + (if $e != "" then {passwordEnv: $e} else {} end)'
}

ts_suggest_main() {  # <name> <all 0|1> <json 0|1>
  local p rows="[]" r
  if [ "$2" = 1 ] || [ -z "$1" ]; then
    for p in $(tl_projects); do
      ts_suggest "$p"
      if [ "$3" = 1 ]; then rows="$(jq -c --argjson r "$(ts_json "$p")" '. + [$r]' <<<"$rows")"; else ts_text "$p"; echo; fi
    done
    [ "$3" != 1 ] || printf '%s\n' "$rows"
    return 0
  fi
  tl_project_ok "$1" || die "No project '$1'. See: deploys list"
  ts_suggest "$1"
  if [ "$3" = 1 ]; then ts_json "$1"; else ts_text "$1"; fi
}

# <project>: writes the suggestion for one project. 0 when written; 1 with the reason in TS_WHYNOT when not (nothing was changed then).
ts_init_write() {
  local d f
  TS_WHYNOT=""
  ts_suggest "$1"
  case "$TS_KIND" in
    described|no-checkout) TS_WHYNOT="$TS_NOTES"; return 1 ;;
    no-login) TS_WHYNOT="this repo has no sign-in, so there is no test account to make"; return 1 ;;
    hint) TS_WHYNOT="there is no command to suggest yet (run: deploys logins test suggest $1)"; return 1 ;;
  esac
  d="$(tl_checkout "$1")"; f="$d/.deploy-center/test-login.json"
  if [ -e "$f" ] || [ -L "$f" ]; then TS_WHYNOT="$f exists already and is never overwritten"; return 1; fi
  mkdir -p "$d/.deploy-center" || { TS_WHYNOT="could not make $d/.deploy-center"; return 1; }
  ( set -C; ts_file_json "$1" | jq . > "$f" ) 2>/dev/null || { TS_WHYNOT="could not create $f (it may exist now)"; return 1; }
  TS_FILE="$f"
  return 0
}

ts_init_main() {  # <name> [<all 0|1>]
  local p w=0 n=0
  if [ "${2:-0}" = 1 ]; then
    for p in $(tl_projects); do
      if ts_init_write "$p"; then w=$((w + 1)); echo "$p: written $TS_FILE (not committed). Command: $TS_CMD"
      else n=$((n + 1)); echo "$p: not written; $TS_WHYNOT"; fi
    done
    echo "Wrote $w file(s); $n project(s) left alone. Nothing was approved or run: read each file, then deploys logins test approve <project>."
    return 0
  fi
  [ -n "$1" ] || die_usage "Usage: deploys logins test init <project>|--all"
  tl_project_ok "$1" || die "No project '$1'. See: deploys list"
  ts_suggest "$1"
  ts_text "$1"
  ts_init_write "$1" || die "Nothing written: $TS_WHYNOT"
  echo "Written: $TS_FILE (not committed). Read it, then: deploys logins test approve $1"
}
