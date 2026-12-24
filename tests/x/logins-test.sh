#!/bin/bash
# deploys logins test (lib/logintests.sh): a fake `security` (a keychain in a folder) and fake repos with a seed command.
# The password must show up nowhere but the fake keychain and the seed's own stdin.
. "$(dirname "$0")/lib.sh"
set +e
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }
export KC="$tmp/kc" SECCALLS="$tmp/seccalls" SEEDED="$tmp/seeded"
mkdir -p "$KC" "$tmp/bin" "$tmp/code/shop/.deploy-center" "$tmp/code/api/.deploy-center" "$tmp/code/web"
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
# items are files "<host>__<user>" holding the password (+ ".label"); the arguments of every call are logged
echo "argv $*" >> "$SECCALLS"
arg() { local k="$1"; shift; while [ "$#" -gt 0 ]; do [ "$1" = "$k" ] && { echo "$2"; return; }; shift; done; }
case "$1" in
  -i) read -r line; eval "set -- $line"; cmd="$1"; shift
      f="$KC/$(arg -s "$@")__$(arg -a "$@")"
      [ "$cmd" = add-internet-password ] || exit 1
      [ -e "$f" ] && exit 45
      printf '%s' "$(arg -w "$@")" > "$f"; printf '%s' "$(arg -l "$@")" > "$f.label" ;;
  find-internet-password) [ -e "$KC/$(arg -s "$@")__$(arg -a "$@")" ] || exit 44 ;;
  delete-internet-password) f="$KC/$(arg -s "$@")__$(arg -a "$@")"; [ -e "$f" ] && [ "$(cat "$f.label")" = "$(arg -l "$@")" ] || exit 44; rm -f "$f" "$f.label" ;;
esac
SEC
chmod +x "$tmp/bin/security"; export PATH="$tmp/bin:$PATH"
echo '[{"name":"shop","platform":"vercel","id":"shop"},{"name":"api","platform":"render","id":"api"},{"name":"web","platform":"vercel","id":"web"}]' > "$DEPLOYS_CONFIG/names.json"
echo "{\"repos\":[\"$tmp/code/shop\",\"$tmp/code/api\",\"$tmp/code/web\"]}" > "$DEPLOYS_CONFIG/repos.json"
for p in shop api web; do git init -q "$tmp/code/$p"; echo '{"dependencies":{"next-auth":"5"}}' > "$tmp/code/$p/package.json"; done   # each has a sign-in
# the seed keeps the password it reads on stdin in a file of its own and, like a careless script, prints it
cat > "$tmp/code/shop/seed.sh" <<'SH'
#!/bin/bash
read -r pw; printf '%s' "$pw" > "$SEEDED.pw"; echo "$DEPLOY_CENTER_TEST_USER" > "$SEEDED.user"; echo "seeded with $pw"
SH
d="$tmp/code/shop/.deploy-center/test-login.json"
t() { cli logins test "$@" 2>&1; }
state() { cli logins test list --json | jq -r --arg p "$1" '.[]|select(.project==$p)|.state'; }
clear_kc() { rm -f "${KC:?}"/*; }

has "no name: usage" "$(t create)" "Usage"
has "no description: says what is missing" "$(t create shop)" "no description"
expect "no description: no keychain item, no record" "$(ls "$KC" | wc -l | tr -d ' ')$([ -e "$DEPLOYS_CONFIG/test-logins.json" ] && echo rec)" "0"
has "list: state no-description" "$(t list)" "no-description"

echo '{"command":"bash seed.sh","url":"http://localhost:3000"}' > "$d"
has "not confirmed: create refuses" "$(t create shop)" "has not been confirmed"
expect "not confirmed: seed did not run" "$([ -e "$SEEDED.pw" ] && echo ran)" ""
has "approve without a terminal needs --yes" "$(t approve shop)" "--yes"
out="$(t approve shop --yes)"; has "approve shows the exact command" "$out" "Command:  bash seed.sh"; has "approve says confirmed" "$out" "Confirmed"
out="$(t create shop)"; has "create: made" "$out" "test account dctest-shop made"
pw="$(cat "$KC/localhost__dctest-shop")"
expect "password is 24 letters and digits in the keychain" "$(printf '%s' "$pw" | grep -cE '^[A-Za-z0-9]{24}$')" "1"
expect "seed got the password on stdin" "$(cat "$SEEDED.pw")" "$pw"
expect "seed got the user" "$(cat "$SEEDED.user")" "dctest-shop"
expect "keychain label is the test label" "$(cat "$KC/localhost__dctest-shop.label")" "Deploy Center test login"
hasnt "create: no password in the output" "$out" "$pw"
hasnt "no argument of security holds the password" "$(cat "$SECCALLS")" "$pw"
all="$(t list; t list --json; cat "$DEPLOYS_CONFIG/test-logins.json" "$DEPLOYS_CONFIG/test-logins-approved.json"; cat "$DEPLOYS_JOURNAL" 2>/dev/null)"
hasnt "list, json, files and journal: no password" "$all" "$pw"
expect "list --json: project, user, url, state" "$(cli logins test list --json | jq -c '.[]|select(.project=="shop")|[.project,.user,.url,.state]')" '["shop","dctest-shop","http://localhost:3000","ready"]'
expect "list --json: no password key" "$(cli logins test list --json | jq '[.. | objects | keys[]] | map(select(test("pass"; "i"))) | length')" "0"
expect "registry is private" "$(stat -c %a "$DEPLOYS_CONFIG/test-logins.json" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/test-logins.json")" "600"

# show: what the app displays before it asks; nothing runs, nothing is stored
js="$(cli logins test show shop --json)"
expect "show: command, address, user, state" "$(jq -c '[.command,.url,.user,.state]' <<<"$js")" '["bash seed.sh","http://localhost:3000","dctest-shop","ready"]'
has "show: text form names the command" "$(t show web)" "State:    no-description"
echo '{"command":"bash seed.sh; touch evil","url":"http://localhost:3000"}' > "$tmp/code/api/.deploy-center/test-login.json"
h="$(cli logins test show api --json | jq -r .hash)"
expect "show: a hash of 64 hex digits" "$(printf '%s' "$h" | grep -cE '^[0-9a-f]{64}$')" "1"
has "approve --hash of another text: refused" "$(t approve api --yes --hash 0000)" "changed while you looked"
expect "approve --hash refused: nothing confirmed" "$(cli logins test show api --json | jq -r .state)" "needs-approval"
has "approve --hash of this text: confirmed" "$(t approve api --yes --hash "$h")" "Confirmed"
expect "show: a refused address has no hash" "$(echo '{"command":"true","url":"https://shop.example.com"}' > "$tmp/code/web/.deploy-center-x"; mkdir -p "$tmp/code/web/.deploy-center"; echo '{"command":"true","url":"https://shop.example.com"}' > "$tmp/code/web/.deploy-center/test-login.json"; cli logins test show web --json | jq -c '[.state,.hash]')" '["address-refused",null]'
rm -f "$tmp/code/web/.deploy-center/test-login.json" "$tmp/code/api/.deploy-center/test-login.json"; jq 'del(.api)' "$DEPLOYS_CONFIG/test-logins-approved.json" > "$tmp/ap.json" && mv "$tmp/ap.json" "$DEPLOYS_CONFIG/test-logins-approved.json"

# a second create changes nothing
snap() { cat "$DEPLOYS_CONFIG/test-logins.json" "$KC/localhost__dctest-shop"; ls "$KC"; cat "$SECCALLS" | grep -c add-internet; }
before="$(snap)"; rm -f "$SEEDED.pw"
has "second create: exists already" "$(t create shop)" "exists already. Nothing changed."
expect "second create: same record, same password, seed not run" "$(snap)$([ -e "$SEEDED.pw" ] && echo ran)" "$before"

# a changed command or address asks again
echo '{"command":"bash seed.sh; touch evil","url":"http://localhost:3000"}' > "$d"
expect "an account that exists stays ready" "$(state shop)" "ready"
t remove shop >/dev/null
has "changed command: asks again" "$(t create shop)" "changed since you confirmed it"
expect "changed command: not run" "$([ -e "$tmp/code/shop/evil" ] && echo ran)" ""
t approve shop --yes >/dev/null; echo '{"command":"bash seed.sh; touch evil","url":"http://localhost:4000"}' > "$d"
expect "changed address asks again too" "$(state shop)" "changed"

# a failing command leaves nothing behind and does not claim an account
echo '{"command":"read -r p; echo \"got $p\"; exit 3","url":"http://localhost:3000"}' > "$d"; t approve shop --yes >/dev/null
out="$(t create shop)"; has "failed command: says so" "$out" "does not exist in the app"
has "failed command: a printed password is masked" "$out" "got [hidden]"
expect "failed command: no password in its output" "$(printf '%s' "$out" | grep -cE '[A-Za-z0-9]{24}')" "0"
expect "failed command: keychain item removed, no record" "$(ls "$KC" | grep -c dctest-shop)/$(jq -r '[.[]?|select(.project=="shop")]|length' "$DEPLOYS_CONFIG/test-logins.json" 2>/dev/null || echo 0)" "0/0"

# production and foreign addresses are refused, in code
for u in https://shop.example.com https://www.google.com https://app.dev https://test.google.com http://192.168.1.5 https://user:pw@localhost https://localhost.example.com "https://shop.example.test?x=1" https://dev.to ftp://localhost https://test.com; do
  echo "{\"command\":\"true\",\"url\":\"$u\"}" > "$d"
  expect "refused: $u" "$(state shop)" "address-refused"
done
has "create says the address is refused" "$(t create shop)" "refused"
has "approve refuses it too" "$(t approve shop --yes)" "refused"
expect "nothing was made for a refused address" "$(ls "$KC" | grep -c dctest)" "0"
rm -f "$DEPLOYS_CONFIG/test-logins-approved.json"
for u in http://localhost:3000 http://127.0.0.1:8080/app "http://[::1]:3000" https://shop.localhost https://shop.test https://staging.shop.example.com https://shop-dev.example.com https://qa.shop.example.org https://shop-git-preview.vercel.app; do
  echo "{\"command\":\"true\",\"url\":\"$u\"}" > "$d"
  expect "allowed: $u" "$(state shop)" "needs-approval"
done

# a real login with the same host and user is never overwritten, adopted or removed
echo '{"command":"true","url":"http://localhost:3000"}' > "$d"; t approve shop --yes >/dev/null
printf 'real-secret' > "$KC/localhost__dctest-shop"; printf 'Deploy Center browser login' > "$KC/localhost__dctest-shop.label"
has "existing login: left alone" "$(t create shop)" "is not a test account of Deploy Center"
expect "existing login: untouched" "$(cat "$KC/localhost__dctest-shop")" "real-secret"
has "remove: no record, nothing deleted" "$(t remove shop)" "Nothing removed"
expect "remove: the real login is still there" "$(cat "$KC/localhost__dctest-shop")" "real-secret"
clear_kc

# personal settings win; the user name must say test
echo '{"shop":{"command":"bash seed.sh","url":"https://staging.shop.example.org","user":"alice@corp.example"}}' > "$DEPLOYS_CONFIG/test-logins-config.json"
has "user without test: refused" "$(t approve shop --yes)" "must contain \"test\""
echo '{"shop":{"command":"bash seed.sh","url":"https://staging.shop.example.org","user":"qa-test@shop.example.test","passwordEnv":"SEED_PW"}}' > "$DEPLOYS_CONFIG/test-logins-config.json"
t approve shop --yes >/dev/null; has "personal settings: create" "$(t create shop)" "qa-test@shop.example.test made"
expect "keychain host has no port or path" "$(ls "$KC" | grep -c '^staging.shop.example.org__qa-test@shop.example.test$')" "1"
t remove shop >/dev/null; rm -f "$DEPLOYS_CONFIG/test-logins-config.json" "$DEPLOYS_CONFIG/test-logins-approved.json"

# remove deletes only its own
echo '{"command":"true","url":"http://localhost:3001"}' > "$tmp/code/api/.deploy-center/test-login.json"
t approve api --yes >/dev/null; t create api >/dev/null
printf 'other' > "$KC/localhost__someone-else"; printf 'Deploy Center browser login' > "$KC/localhost__someone-else.label"
has "remove: says the app keeps its account" "$(t remove api)" "account in the app itself stays"
expect "remove: only the own item is gone" "$(ls "$KC" | grep -c 'localhost__dctest-api')/$(ls "$KC" | grep -c 'localhost__someone-else$')" "0/1"
has "remove again: nothing" "$(t remove api)" "Nothing removed"

# --all: only the missing ones; the others are named with a reason
clear_kc; echo '{"command":"true","url":"http://localhost:3000"}' > "$d"; t approve shop --yes >/dev/null
out="$(t create --all)"; has "all: shop made" "$out" "dctest-shop made"; has "all: web skipped with the reason" "$out" "web: skipped (no-description"
has "all: counts" "$out" "Made 2 test account(s); 1 project(s) skipped."
# a damaged list of accounts: nothing is made and the file stays
cp "$DEPLOYS_CONFIG/test-logins.json" "$DEPLOYS_CONFIG/tl.bak"; echo '[{"project":' > "$DEPLOYS_CONFIG/test-logins.json"; before="$(ls "$KC")"
has "damaged list: create refuses" "$(t create shop)" "could not be read"
expect "damaged list: the file and the keychain stay" "$(cat "$DEPLOYS_CONFIG/test-logins.json") $(ls "$KC")" "[{\"project\": $before"
mv "$DEPLOYS_CONFIG/tl.bak" "$DEPLOYS_CONFIG/test-logins.json"
has "unknown project" "$(t create nope)" "No project 'nope'"
has "unknown option" "$(t list --bogus)" "Unknown option"
# list: a project in two sources shows once, one without a name not at all
echo '[{"name":"shop","platform":"vercel"},{"name":"shop","platform":"render"},{"name":"Shop","platform":"netlify"},{"name":""},{"platform":"vercel"},{"name":"api"},{"name":"web"}]' > "$DEPLOYS_CONFIG/names.json"
expect "list: duplicates merged, nameless left out" "$(cli logins test list --json | jq -r '[.[].project]|join(",")')" "api,shop,web"
expect "list: no dash as a project" "$(t list | awk 'NR>1{print $1}' | grep -cx -- '-')" "0"
# a repo with no sign-in is "no-login", not open; it is not counted as open and nothing is made for it
echo '{"dependencies":{"astro":"5"}}' > "$tmp/code/web/package.json"
expect "plain website: state no-login" "$(state web)" "no-login"
has "list: the summary counts ready, open and without sign-in" "$(t list)" "2 ready, 0 open, 1 without sign-in"
has "create: nothing to make" "$(t create web)" "nothing to make"
has "show: no-login" "$(t show web)" "State:    no-login"
has "all: web skipped as no-login" "$(t create --all)" "web: skipped (no-login"
expect "no-login: nothing made" "$(ls "$KC" | grep -c web)" "0"
# a lost entry: the record is there, the password is gone from the keychain
clear_kc
expect "lost: state" "$(state shop)" "lost"
has "lost: create says what to do" "$(t create shop)" "remove it and create it again"
has "lost: --all skips it with the reason" "$(t create --all)" "shop: skipped (lost"
has "lost: remove clears the record" "$(t remove shop)" "deleted"
expect "lost: after remove the account is made again" "$(t create shop >/dev/null; state shop)" "ready"
# list --json says why a project is not ready
expect "list --json: why for an open project" "$(cli logins test list --json | jq -r '[.[]|select(.state!="ready" and .state!="no-login")|.why]|map(. != null)|all')" "true"
# the checkout of a project whose folder is named differently: by the repo it deploys from, by other letters, by the repo's name
mkdir -p "$tmp/code/Frontend" "$tmp/code/Blog" "$tmp/code/old"; for p in Frontend Blog old; do git init -q "$tmp/code/$p"; echo '{"dependencies":{"next-auth":"5"}}' > "$tmp/code/$p/package.json"; done
git -C "$tmp/code/Frontend" remote add origin https://github.com/acme/store.git; git -C "$tmp/code/old" remote add origin git@github.com:acme/Portal.git
echo '[{"name":"storefront"},{"name":"blog"},{"name":"portal"},{"name":"Gone"}]' > "$DEPLOYS_CONFIG/names.json"
echo '{"storefront":{"org":"acme","repo":"store"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
echo "{\"repos\":[\"$tmp/code/Frontend\",\"$tmp/code/Blog\",\"$tmp/code/old\"]}" > "$DEPLOYS_CONFIG/repos.json"
kind() { cli logins test suggest "$1" --json | jq -r .kind; }
expect "checkout: by the deployed repo, by other letters, by the repo name, none" "$(kind storefront) $(kind blog) $(kind portal) $(kind Gone)" "hint hint hint no-checkout"
# two spellings of one name: the same one whatever the order of names.json, and the other one is still accepted
one() { cli logins test list --json | jq -r '.[].project' | grep -ix gone; }
echo '[{"name":"gone"},{"name":"Gone"}]' > "$DEPLOYS_CONFIG/names.json"; a="$(one)"; echo '[{"name":"Gone"},{"name":"gone"}]' > "$DEPLOYS_CONFIG/names.json"
expect "names: the order does not change the spelling" "$a $(one)" "Gone Gone"
expect "names: the other spelling is a project too" "$(kind gone)" "no-checkout"
# one account per repo: a project deployed from the same repo shares it, by the repo in names.json or vercel-repos.json, or by sameAs; login:false has none
clear_kc; echo "[\"$tmp/code/shop\"]" | jq -c '{repos: .}' > "$DEPLOYS_CONFIG/repos.json"
echo '[{"name":"shop","repo":"Acme/Shop"},{"name":"shop-api","repo":"acme/shop"},{"name":"shop-web"},{"name":"other","repo":"acme/other"},{"name":"front"},{"name":"flyer"}]' > "$DEPLOYS_CONFIG/names.json"
echo '{"shop-web":{"org":"acme","repo":"shop"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
echo '{"front":{"sameAs":"shop"},"flyer":{"login":false}}' > "$DEPLOYS_CONFIG/test-logins-config.json"
t remove shop >/dev/null; expect "shared: nothing is shared before the account exists" "$(state shop-api)" "no-description"
t approve shop --yes >/dev/null; t create shop >/dev/null
expect "shared: same repo and sameAs, not another repo" "$(state shop) $(state shop-api) $(state shop-web) $(state front) $(state other)" "ready shared shared shared no-description"
expect "login false: no sign-in" "$(state flyer)" "no-login"
has "shared: counts as ready" "$(t list)" "4 ready, 2 open, 1 without sign-in"
has "shared: create makes nothing" "$(t create shop-api)" "nothing to make: it uses the test account of shop"
# the worktree an account was made in is locked, so no cleanup removes its local settings
git -C "$tmp/code/shop" -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m x; git -C "$tmp/code/shop" worktree add -q "$tmp/code/shop-wt" 2>/dev/null
echo "{\"other\":{\"command\":\"true\",\"url\":\"http://localhost:3000\",\"path\":\"$tmp/code/shop-wt\"}}" > "$DEPLOYS_CONFIG/test-logins-config.json"
t approve other --yes >/dev/null; t create other >/dev/null
has "worktree of an account: locked" "$(git -C "$tmp/code/shop" worktree list --porcelain)" "locked Deploy Center test account"
clear_kc; expect "shared: not without the password" "$(state shop-api)" "no-description"
[ "$fails" = 0 ]
