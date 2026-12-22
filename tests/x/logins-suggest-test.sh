#!/bin/bash
# deploys logins test suggest|init (lib/logintests-suggest.sh): fake checkouts of several kinds. It only looks at files:
# nothing runs, and a .env is never opened.
. "$(dirname "$0")/lib.sh"
set +e
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }
c="$tmp/code"
names='[]'; repos=''
mk() { mkdir -p "$c/$1"; git init -q "$c/$1"; names="$(jq -c --arg n "$1" '. + [{name: $n, platform: "vercel"}]' <<<"$names")"; repos="$repos${repos:+,}\"$c/$1\""; }
for p in seeded nextauth site prisma pnpmseed django laravel rails drizzle supa nocheck; do mk "$p"; done
rm -rf "$c/nocheck"
echo "$names" > "$DEPLOYS_CONFIG/names.json"; echo "{\"repos\":[$repos]}" > "$DEPLOYS_CONFIG/repos.json"
sj() { cli logins test suggest "$1" --json; }
f() { sj "$1" | jq -r "$2"; }

# a seed script in package.json, a port in the dev script; a .env that must never be read
echo '{"scripts":{"dev":"next dev -p 3100","seed:test-user":"tsx scripts/seed.ts","db:seed":"x"},"dependencies":{"next":"15.0.0","next-auth":"5.0.0"}}' > "$c/seeded/package.json"
echo 'SECRET_TOKEN=do-not-read-me-1234' > "$c/seeded/.env"; chmod 000 "$c/seeded/.env"
out="$(sj seeded)"
expect "seed script: kind, command, address" "$(jq -c '[.kind,.command,.url]' <<<"$out")" '["command","npm run seed:test-user","http://localhost:3100"]'
expect "seed script: the port came from the dev script" "$(jq -r .portFrom <<<"$out")" "the dev script says 3100"
expect "seed script: password only via stdin or the named variable" "$(jq -r .passwordEnv <<<"$out")" "TEST_USER_PASSWORD"
hasnt "the .env value is nowhere" "$(cli logins test suggest --all; cli logins test suggest --all --json)" "do-not-read-me"
chmod 600 "$c/seeded/.env"
expect "suggest changes no file in the checkout" "$(git -C "$c/seeded" status --porcelain | grep -vc '^?? \.\?env\|^?? package.json')" "0"
expect "suggest: no state files made" "$([ -e "$DEPLOYS_CONFIG/test-logins.json" ] && echo rec)" ""

# the lockfile picks the runner; default port by framework
echo '{"scripts":{"seed":"x"},"devDependencies":{"vite":"6"}}' > "$c/pnpmseed/package.json"; : > "$c/pnpmseed/pnpm-lock.yaml"
expect "a general seed that does not know the test user: hint, no command" "$(jq -c '[.kind,.command]' <<<"$(sj pnpmseed)")" '["hint",null]'
echo 'process.env.DEPLOY_CENTER_TEST_USER' | tee "$c/pnpmseed/seed.ts" > "$c/prisma/seed.ts"
expect "pnpm lockfile: pnpm run, the vite port" "$(jq -c '[.command,.url]' <<<"$(sj pnpmseed)")" '["pnpm run seed","http://localhost:5173"]'

# a plain website says so honestly
echo '{"scripts":{"dev":"astro dev"},"dependencies":{"astro":"5"}}' > "$c/site/package.json"; mkdir -p "$c/site/src/pages"; echo x > "$c/site/src/pages/index.astro"
out="$(sj site)"
expect "plain website: no-login, no command" "$(jq -c '[.kind,.command,.url]' <<<"$out")" '["no-login",null,null]'
has "plain website: text says so" "$(cli logins test suggest site)" "no sign-in found"

# a login page without a way to make a user: a hint, never a made-up command
echo '{"dependencies":{"next":"15","next-auth":"5"},"scripts":{"dev":"next dev"}}' > "$c/nextauth/package.json"
out="$(sj nextauth)"
expect "auth package, no seed: a hint without command" "$(jq -c '[.kind,.command]' <<<"$out")" '["hint",null]'
has "hint names the next step" "$(jq -r '.notes[0]' <<<"$out")" "seed:test-user"

# prisma: with prisma.seed a command; without, a hint
mkdir -p "$c/prisma/prisma"; printf 'model User {\n  id Int @id\n}\n' > "$c/prisma/prisma/schema.prisma"
echo '{"dependencies":{"@prisma/client":"6","next":"15"}}' > "$c/prisma/package.json"
expect "prisma without a seed: hint" "$(f prisma '[.kind,.framework,.command]|@json')" '["hint","prisma",null]'
echo '{"dependencies":{"@prisma/client":"6","next":"15"},"prisma":{"seed":"tsx prisma/seed.ts"}}' > "$c/prisma/package.json"
expect "prisma with a seed: prisma db seed" "$(f prisma '[.kind,.command,.url]|@json')" '["command","npx prisma db seed","http://localhost:3000"]'

# Django, Laravel, Rails: the framework's own console, one line, valid description
touch "$c/django/manage.py"; touch "$c/laravel/artisan"; mkdir -p "$c/laravel/app/Models" "$c/rails/bin" "$c/rails/config" "$c/rails/app/models"
touch "$c/laravel/app/Models/User.php" "$c/rails/bin/rails" "$c/rails/config/routes.rb" "$c/rails/app/models/user.rb"
expect "django: port 8000, manage.py shell" "$(f django '[.framework,.url,(.command|startswith("python manage.py shell -c"))]|@json')" '["django","http://localhost:8000",true]'
expect "laravel: port 8000, artisan tinker, an email user" "$(f laravel '[.framework,.url,(.command|startswith("php artisan tinker")),.user]|@json')" '["laravel","http://localhost:8000",true,"dctest-laravel@example.test"]'
expect "rails: port 3000, bin/rails runner" "$(f rails '[.framework,.url,(.command|startswith("bin/rails runner")),.user]|@json')" '["rails","http://localhost:3000",true,"dctest-rails@example.test"]'
for p in django laravel rails; do expect "$p: the command is one line of at most 500 characters" "$(f $p '.command|(length<=500 and (test("\n")|not))')" "true"; done
echo '{"scripts":{"dev":"python manage.py runserver 8001"}}' > "$c/django/package.json"

# drizzle and supabase: hints
echo '{"dependencies":{"drizzle-orm":"0.4"}}' > "$c/drizzle/package.json"; mkdir -p "$c/drizzle/src/app/login"; echo x > "$c/drizzle/src/app/login/page.tsx"
expect "drizzle with a login page, no seed: hint" "$(f drizzle '[.kind,.framework]|@json')" '["hint","drizzle"]'
mkdir -p "$c/supa/supabase"; printf '[api]\nport = 54321\n[auth]\nenabled = true\n' > "$c/supa/supabase/config.toml"
expect "supabase local: hint" "$(f supa '[.kind,.framework]|@json')" '["hint","supabase"]'
has "supabase note forbids a reset" "$(f supa '.notes|join(" ")')" "Never supabase db reset"

# a checkout that is not there; unknown project; an existing description
expect "no checkout: kind" "$(f nocheck .kind)" "no-checkout"
has "unknown project" "$(cli logins test suggest nope 2>&1)" "No project 'nope'"
echo '{"command":"true","url":"http://localhost:3000"}' > "$c/site/.deploy-center-x"; mkdir -p "$c/site/.deploy-center"; echo '{"command":"true","url":"http://localhost:3000"}' > "$c/site/.deploy-center/test-login.json"
expect "an existing description is reported, not replaced" "$(f site .kind)" "described"
rm -rf "$c/site/.deploy-center" "$c/site/.deploy-center-x"
expect "--all --json: one row per project" "$(cli logins test suggest --all --json | jq length)" "11"
expect "a suggestion address is always a test address" "$(cli logins test suggest --all --json | jq -r '[.[]|.url|select(.!=null)|select(test("^http://localhost:[0-9]+$")|not)]|length')" "0"

# a script name with shell characters is never put into a command
echo '{"scripts":{"seed:test-user;touch x":"x","seed":"y"}}' > "$c/pnpmseed/package.json"; rm -f "$c/pnpmseed/pnpm-lock.yaml"
expect "odd script name ignored" "$(f pnpmseed .command)" "npm run seed"

# init: shows, writes the file, never overwrites, no commit, nothing run
out="$(cli logins test init seeded 2>&1)"
has "init: shows the command" "$out" "Command:  npm run seed:test-user"
has "init: says where it wrote" "$out" "test-login.json (not committed)"
expect "init: the file is a valid description" "$(jq -c '[.command,.url,.passwordEnv]' "$c/seeded/.deploy-center/test-login.json")" '["npm run seed:test-user","http://localhost:3100","TEST_USER_PASSWORD"]'
expect "init: no commit was made" "$(git -C "$c/seeded" log --oneline 2>/dev/null | wc -l | tr -d ' ')" "0"
expect "init: state is now needs-approval (the approval stays)" "$(cli logins test show seeded --json | jq -r .state)" "needs-approval"
echo '{"command":"mine","url":"http://localhost:1"}' > "$c/seeded/.deploy-center/test-login.json"
has "init again: refused" "$(cli logins test init seeded 2>&1)" "Nothing written"
expect "init again: the file is untouched" "$(jq -r .command "$c/seeded/.deploy-center/test-login.json")" "mine"
has "init on a website: refused" "$(cli logins test init site 2>&1)" "has no sign-in"
expect "init on a website: nothing written" "$([ -e "$c/site/.deploy-center" ] && echo dir)" ""
has "init on a hint: refused" "$(cli logins test init nextauth 2>&1)" "no command to suggest"
expect "init: nothing was approved or run" "$([ -e "$DEPLOYS_CONFIG/test-logins-approved.json" ] && echo approved)" ""
# init --all: every project with a command gets its file, the rest is named with the reason; nothing is approved or run
rm -rf "$c/seeded/.deploy-center"
out="$(cli logins test init --all 2>&1)"
has "init --all: counts" "$out" "Wrote 6 file(s); 5 project(s) left alone."
has "init --all: a website is named" "$out" "site: not written; this repo has no sign-in"
has "init --all: a hint is named" "$out" "nextauth: not written; there is no command to suggest yet"
expect "init --all: the files are there" "$(for p in seeded pnpmseed prisma django laravel rails; do [ -f "$c/$p/.deploy-center/test-login.json" ] && printf y; done)" "yyyyyy"
expect "init --all: nothing else written" "$(for p in site nextauth drizzle supa; do [ -e "$c/$p/.deploy-center" ] && printf y; done)" ""
expect "init --all: nothing approved" "$([ -e "$DEPLOYS_CONFIG/test-logins-approved.json" ] && echo approved)" ""
has "init --all again: nothing is overwritten" "$(cli logins test init --all 2>&1)" "Wrote 0 file(s); 11 project(s) left alone."
[ "$fails" = 0 ]
