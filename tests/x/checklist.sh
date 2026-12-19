#!/bin/bash
# deploys checklist (lib/x-checklist.sh) and deploys lint (lib/x-lint.sh).
. "$(dirname "$0")/lib.sh"
C="${DEPLOYS_CONFIG:?}"; rm -f "$C/providers.json"
clear_json() { find "${C:?}" -maxdepth 1 -name '*.json' -type f -delete; }
has "checklist: none yet" "$(cli checklist web)" "No points for web"
has "checklist: add" "$(cli checklist add web "run the migration dry run")" "Added to the checklist for web: run the migration dry run"
cli checklist add '*' "tell support" >/dev/null
cli checklist add web "second point" >/dev/null
out="$(cli checklist web)"
has "checklist: header" "$out" "Before you deploy web (a reminder; nothing waits for it):"
has "checklist: the all-projects point comes first" "$(printf '%s\n' "$out" | sed -n 2p)" "[ ] tell support   (all projects)"
expect "checklist: json" "$(cli checklist web --json | jq -c '[.points[] | [.scope,.n]]')" '[["*",1],["web",1],["web",2]]'
expect "checklist: another project sees only the * point" "$(cli checklist api --json | jq -c '[.points[].text]')" '["tell support"]'
has "checklist: all lists" "$(cli checklist)" "web:"
cli checklist add web "key ghp_abcdefghijklmnopqrstuvwxyz0123456789ABCD" >/dev/null 2>&1; expect "checklist: a secret is refused" "$?" "1"
cli checklist add 'we b' "x" >/dev/null 2>&1; expect "checklist: a bad project name is refused" "$?" "2"
cli checklist add web "" >/dev/null 2>&1; expect "checklist: an empty point is refused" "$?" "1"
cli checklist remove web 9 >/dev/null 2>&1; expect "checklist: a missing number is refused" "$?" "1"
has "checklist: remove" "$(cli checklist remove web 1)" "Removed point 1 of web."
expect "checklist: the second is now the first" "$(cli checklist web --json | jq -r '.points[1].text')" "second point"
cli checklist remove web 1 >/dev/null; expect "checklist: an empty list is dropped from the file" "$(jq -c 'has("web")' "$C/checklists.json")" "false"
DEPLOYS_READONLY=1 cli checklist add web "x" >/dev/null 2>&1; expect "checklist: observer mode refuses add" "$?" "1"
for i in $(seq 1 30); do cli checklist add many "p$i" >/dev/null; done
cli checklist add many "one too many" >/dev/null 2>&1; expect "checklist: 30 points at most" "$?" "1"
# lint
clear_json
has "lint: nothing there" "$(cli lint)" "nothing to check"
printf '{"deny":[{"days":["fri","funday"],"from":"25:00"},{"dates":["2026-13-01"]},"x"]}' > "$C/window.json"
printf '{"monthlyUsd":-3}' > "$C/budget.json"
printf '{"percent":95}' > "$C/slo.json"
printf '{"web":["ok",5]}' > "$C/checklists.json"
printf '{"a":' > "$C/rules.json"
printf '{}' > "$C/groups.json"
out="$(cli lint 2>&1)"; rc=$?
expect "lint: exit 1 with problems" "$rc" "1"
has "lint: a bad day" "$out" '"funday" is not mon'
has "lint: a bad time" "$out" 'rule 1: "from" must be HH:MM'
has "lint: a bad date" "$out" 'is not YYYY-MM-DD'
has "lint: a non-object rule" "$out" "rule 3 must be an object"
has "lint: budget" "$out" '"monthlyUsd" must be a number above 0'
has "lint: slo is fine" "$out" "ok       slo.json"
has "lint: checklist point" "$out" 'a point must be a text of 1 to 200 characters'
has "lint: broken JSON" "$out" "rules.json"
has "lint: the summary" "$out" "6 files checked, 4 with problems."
expect "lint: json" "$(cli lint --json 2>/dev/null | jq -c '[.checked,.withProblems]')" "[6,4]"
clear_json; printf '{"deny":[{"days":["sat"],"from":"09:00","to":"24:00"}]}' > "$C/window.json"
cli lint >/dev/null 2>&1; expect "lint: a good file exits 0" "$?" "0"
cli lint --bad >/dev/null 2>&1; expect "lint: unknown option exits 2" "$?" "2"
clear_json   # the window above is open on Saturdays only: it would refuse the deploys below on other days
# preview and deploy --dry-run show the points (IDEEN-21-cli-b #6); a fake host, nothing starts
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":true}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '[{"name":"shop","id":"s1","deployable":true}]\n'; }
fake_has() { case "$1" in shop) echo s1;; *) return 1;; esac; }
fake_deploy_json() { echo started >> "$FAKE_CALLS"; printf '{"id":"d1","state":"building"}\n'; }
P
export FAKE_CALLS="$tmp/calls"; : > "$FAKE_CALLS"
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
printf '{"shop":["run the migration dry run"],"*":["tell support"]}' > "$DEPLOYS_CONFIG/checklists.json"
c() { bash "$inst/deploys" "$@" 2>&1; }
out="$(c deploy shop --dry-run)"
has "deploy --dry-run: the points" "$out" "[ ] run the migration dry run"
has "deploy --dry-run: the ones for all" "$out" "[ ] tell support"
expect "deploy --dry-run --json: checklist" "$(c deploy shop --dry-run --json | jq -c .checklist)" '["tell support","run the migration dry run"]'
case "$(c deploy shop --dry-run --preview)" in *"[ ]"*) fail "a preview deploy shows no checklist" "shown" ;; *) ok "a preview deploy shows no checklist" ;; esac
expect "nothing was started" "$(wc -l < "$FAKE_CALLS" | tr -d ' ')" "0"
pj="$(DEPLOYS_LIB=1 bash -c '. ./deploys; preview_from "{\"name\":\"shop\",\"platform\":\"fake\"}" "{\"commits\":[]}" "{\"level\":\"green\"}" "[]" "{\"denied\":false}" null "[\"tell support\"]"')"
expect "preview_from: the checklist field" "$(jq -c .checklist <<<"$pj")" '["tell support"]'
has "preview text: the points" "$(DEPLOYS_LIB=1 bash -c '. ./deploys; preview_print' <<<"$pj")" "    [ ] tell support"
expect "preview_from without the argument: []" "$(DEPLOYS_LIB=1 bash -c '. ./deploys; preview_from "{\"name\":\"shop\"}" "{}" "{}" "[]" "{}" null' | jq -c .checklist)" "[]"
# checklists by kind of task: detection, the Markdown lists, your own file, the briefs (help, never a gate)
kind() { cli checklist kind "$@" --json | jq -r .kind; }
expect "kind: migration from text and file" "$(kind "Add a column for the invoice number" --file db/migrations/0042_invoice.sql)" "migration"
expect "kind: a .sql file alone" "$(kind --file sql/0001_init.sql)" "migration"
expect "kind: auth" "$(kind "Lock the account after five wrong passwords at login")" "auth"
expect "kind: build-fix" "$(kind "Build fails with a type error in checkout.ts")" "build-fix"
expect "kind: build-fix in German" "$(kind "Build kaputt: kompiliert nicht nach dem Update")" "build-fix"
expect "kind: api" "$(kind "New endpoint for the order export, a webhook on status change")" "api"
expect "kind: ui from files" "$(kind "Make it nicer" --file src/components/Cart.tsx --file src/styles/cart.css)" "ui"
expect "kind: docs from files" "$(kind --file docs/GUIDE.md --file README.md)" "docs"
expect "kind: a typo is small" "$(kind "Fix a typo in the footer")" "small"
expect "kind: nothing known is small" "$(kind "Make the thing better")" "small"
expect "kind: a strong kind beats a small word" "$(kind "Rename the users table column and migrate the database schema")" "migration"
expect "kind: a tie goes to the kind named first" "$(cli checklist kind "the login api" --json | jq -c '[.kind, .scores.auth, .scores.api]')" '["auth",2,2]'
expect "kind: small has no checklist" "$(cli checklist kind "typo" --json | jq -c .checklist)" "null"
out="$(cli checklist kind "Add a column and backfill" --json)"
expect "kind: the built-in list" "$(jq -r .checklist.source <<<"$out")" "builtin"
n="$(jq '.checklist.points | length' <<<"$out")"; [ "$n" -ge 5 ] && [ "$n" -le 8 ] && ok "kind: 5 to 8 points" || fail "kind: 5 to 8 points" "$n"
for k in migration auth build-fix api ui docs; do
  n="$(grep -c '^- ' "lib/checklists/$k.md")"; [ "$n" -ge 5 ] && [ "$n" -le 8 ] && ok "lib/checklists/$k.md: 5 to 8 points" || fail "lib/checklists/$k.md: 5 to 8 points" "$n"
done
has "kind: text output" "$(cli checklist kind "Add a column" --file db/migrations/1.sql)" "Migration or database (help, not a gate):"
has "kind: the reason" "$(cli checklist kind "Add a column" --file db/migrations/1.sql)" "files: db/migrations/1.sql"
has "kind: small says so" "$(cli checklist kind "typo")" "No checklist: small tasks need none."
expect "kind: --stdin" "$(echo "Login with passwords and sign out" | cli checklist kind --stdin --json | jq -r .kind)" "auth"
expect "kind: --task keeps a text that starts with -" "$(cli checklist kind --task "--json lock the login" --json | jq -r .kind)" "auth"
cli checklist kind >/dev/null 2>&1; expect "kind: nothing to go on exits 2" "$?" "2"
cli checklist kind --bad >/dev/null 2>&1; expect "kind: an unknown option exits 2" "$?" "2"
mkdir -p "$C/checklists"; printf '# My migrations\n\n- [ ] Ask the DBA\n- Run it on staging first\nnot a point\n' > "$C/checklists/migration.md"
out="$(cli checklist kind "migrate the schema" --json)"
expect "kind: your own list replaces the built-in one" "$(jq -c '[.checklist.source, .checklist.title, .checklist.points]' <<<"$out")" '["own","My migrations",["Ask the DBA","Run it on staging first"]]'
: > "$C/checklists/ui.md"
has "kind: an empty own file switches the list off" "$(cli checklist kind "a button on the page")" "No checklist for ui (your file"
expect "kinds: json" "$(cli checklist kinds --json | jq -c '[.[] | [.kind, .source]]')" '[["migration","own"],["auth","builtin"],["build-fix","builtin"],["api","builtin"],["ui","own"],["docs","builtin"]]'
has "kinds: text" "$(cli checklist kinds)" "small: no checklist."
rm -rf "$C/checklists"
# --git: the files of the branch against its base, and the ones not committed yet
g="$tmp/repo"; git init -q -b main "$g"; ( cd "$g" && git -c user.name=T -c user.email=t@example.com commit -q --allow-empty -m init && git checkout -q -b feat \
  && mkdir -p db/migrations && echo x > db/migrations/1.sql && git add -A && git -c user.name=T -c user.email=t@example.com commit -qm m && echo y > notes.md )
expect "kind --git: branch and new files" "$(cd "$g" && bash "$OLDPWD/deploys" checklist kind --git main --json | jq -c '[.kind, .files]')" '["migration",2]'
# the briefs: the autofix prompts end with the build-fix list; a dispatch bundle gets the list of its kind, small none
has "autofix prompt: the build-fix list" "$(cli autofix prompt)" "Checklist for this kind of task (Build fix; help, not a gate"
has "local autofix prompt: the build-fix list" "$(DEPLOYS_LIB=1 bash -c '. ./deploys; af_local_prompt')" "- [ ] Reproduce the failure first"
has "dispatch brief: the migration list" "$(DEPLOYS_LIB=1 bash -c '. ./deploys; dispatch_prompt acme/shop cloud "[{\"id\":\"1\",\"text\":\"Add a column for the invoice number and backfill\",\"file\":\"IDEEN.md\"}]"')" "Checklist for this kind of task (Migration or database"
case "$(DEPLOYS_LIB=1 bash -c '. ./deploys; dispatch_prompt acme/shop cloud "[{\"id\":\"1\",\"text\":\"Fix a typo in the footer\",\"file\":\"IDEEN.md\"}]"')" in
  *Checklist*) fail "dispatch brief: small gets no list" "a list" ;; *) ok "dispatch brief: small gets no list" ;; esac
exit "$fails"
