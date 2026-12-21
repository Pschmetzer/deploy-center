#!/bin/bash
# Round 15 (docs/IDEEN-15.md, blocks B and C): CLI fixes. Locale, shared team window, exit codes, masking,
# hook hosts. No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_LIB=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
# shellcheck source=../deploys
. ./deploys
set +e
root="$PWD"
cli() { env -u DEPLOYS_LIB bash "$root/deploys" "$@"; }

# --- shared team window: over midnight reads the day before; every window has its own zone ---
team_on() { return 0; }
export TEAM_EFF_CACHE='{"projects":{"night":{"window":{"value":{"days":["fri"],"from":"22:00","to":"06:00","tz":"UTC"}}},
  "two":{"window":{"value":[{"days":["mon"],"from":"09:00","to":"10:00","tz":"UTC"},{"days":["mon"],"from":"09:00","to":"10:00","tz":"Pacific/Auckland"}]}}}}'
twd() { DEPLOYS_NOW="$1" team_window_denied "$2"; }
expect "team window: Fri 23:00 open" "$(twd "fri 23:00 2026-11-13" night)" ""
expect "team window: Sat 03:00 open (Friday night)" "$(twd "sat 03:00 2026-11-14" night)" ""
expect "team window: Fri 03:00 closed (Thursday night)" "$(twd "fri 03:00 2026-11-13" night | cut -c1-20)" "outside the shared d"
expect "team window: Sat 07:00 closed" "$(twd "sat 07:00 2026-11-14" night | cut -c1-20)" "outside the shared d"
# DEPLOYS_NOW stands in for every zone in tests; two windows still evaluate (any one open is enough)
expect "team window list: one open is enough" "$(twd "mon 09:30 2026-11-09" two)" ""
expect "team window list: none open" "$(twd "mon 11:00 2026-11-09" two | cut -c1-20)" "outside the shared d"

# --- LC_ALL=C for date parsing ---
cat > "$tmp/bin/openssl" <<'O'
#!/bin/bash
case "$1" in
  s_client) cat >/dev/null; echo x ;;
  x509) cat >/dev/null; echo "notAfter=Dec  1 12:00:00 2099 GMT" ;;
esac
O
chmod +x "$tmp/bin/openssl"
d="$(PATH="$tmp/bin:$PATH" LC_ALL=de_DE.UTF-8 cert_days_left example.test)"
case "$d" in [0-9]*) ok "cert_days_left reads English month names under de_DE" ;; *) fail "cert_days_left under de_DE" "got [$d]" ;; esac

# --- team list with no repos exits 0; dot paths are refused; unknown command --help is a usage error (2) ---
cli team list >/dev/null 2>&1; expect "team list: no repos exits 0" "$?" "0"
cli team add ../x >/dev/null 2>&1; expect "team add ../x refused" "$?" "1"
cli team add ./x >/dev/null 2>&1; expect "team add ./x refused" "$?" "1"
cli nosuchcmd --help >/dev/null 2>&1; expect "unknown command --help exits 2" "$?" "2"

# --- af_mask: formats that used to pass, spaces in a password, escaped quotes, database URLs ---
m() { printf '%s\n' "$1" | af_mask; }
# Obviously made-up values (like the samples in cli-r12b-tests.sh), only as long as the masker's patterns need.
for t in 'ya29.abcdefghijklmnopqrstu' 'GOCSPX-abcdefghijklmnop' 'shpat_abcdefghijklmnop' \
  'pypi-abcdefghijklmnop' 'dckr_pat_abcdefghijkl' 'SK00000000000000000000000000000000' \
  'ops_eyJabcdefghijklmnop'; do
  expect "af_mask: $t" "$(m "x $t y")" "x [masked] y"
done
expect "af_mask: curl -u user:pass" "$(m 'curl -u admin:hunter2hunter2 https://x.test')" "curl -u [masked] https://x.test"
expect "af_mask: password with spaces" "$(m 'password: my secret pass phrase')" "password: [masked]"
expect "af_mask: password with a comma, then a space" "$(m 'password: a,b c')" "password: [masked]"
expect "af_mask: no space keeps what follows" "$(m 'password=x;next')" "password=[masked];next"
expect "af_mask: client_secret with a space" "$(m 'client_secret=abc def')" "client_secret=[masked]"
expect "af_mask: escaped quote in a quoted value" "$(m 'token="abc\"def ghi" ok')" "token=[masked] ok"
expect "af_mask: slash in a database password" "$(m 'postgres://user:p/ss@db/app x')" "postgres://user:[masked]@db/app x"
expect "af_mask: plain text stays" "$(m 'say hello world')" "say hello world"
# a long run of odd input: no crash, never longer than the cap
long="$(head -c 20000 /dev/zero | tr '\0' 'a')"
expect "af_mask: a very long line is cut" "$(printf '%s\n' "$long" | af_mask | wc -c | tr -d ' ' | awk '{ print ($1 < 4100) }')" "1"

# --- journal: the detail is masked when it is written ---
: > "$DEPLOYS_JOURNAL"
journal_add vercel web ok 'forced: token=ghp_abcdefghijklmnop1234 done'
expect "journal_add masks the detail" "$(grep -c ghp_ "$DEPLOYS_JOURNAL")" "0"
expect "journal_add keeps the rest" "$(jq -r .detail "$DEPLOYS_JOURNAL" | grep -c forced)" "1"

# --- hook hosts: every spelling of a private IPv6 address ---
. ./providers/hook.sh
for h in 0:0:0:0:0:ffff:7f00:1 0000:0000:0000:0000:0000:ffff:7f00:0001 ::127.0.0.1 ::ffff:10.0.0.1 0:0:0:0:0:0:7f00:1 '[::ffff:a9fe:a9fe]' zz::1; do
  hook_private_host "$h"; expect "hook_private_host: $h is private" "$?" "0"
done
for h in 2606:4700:4700::1111 2001:4860:4860::8888 0:0:0:0:0:ffff:808:808; do
  hook_private_host "$h"; expect "hook_private_host: $h is public" "$?" "1"
done

# --- hook hosts: the odd spellings of IPv4, the edges of each private range, names and trailing dots ---
for h in 2130706433 0x7f.1 0x7f000001 0x7f.0.0.1 017.0.0.1 0177.0.0.1 08.0.0.1 127.1 169.254.1 1.2.3 1.2.3.4.5 256.1.1.1 \
         localhost. LOCALHOST Localhost. 127.0.0.1. 127.0.0.1.. '' intranet db.internal x.local x.lan '[::1]' FE80::1 ff02::1 ::ffff:7f00:1 0::0 :: \
         64:ff9b::7f00:1 2002:7f00:1:: 2001:db8::1 0.0.0.0 10.0.0.0 10.255.255.255 172.16.0.0 172.31.255.255 192.168.0.0 192.168.255.255 \
         169.254.169.254 100.64.0.0 100.127.255.255 198.18.0.0 198.19.255.255 224.0.0.1 239.255.255.255 255.255.255.255 192.0.2.1 203.0.113.9; do
  hook_private_host "$h"; expect "hook_private_host edge: [$h] is private" "$?" "0"
done
for h in 8.8.8.8 1.1.1.1 9.255.255.255 11.0.0.1 172.15.255.255 172.32.0.1 192.167.255.255 192.169.0.0 169.253.255.255 169.255.0.0 \
         100.63.255.255 100.128.0.0 198.17.255.255 198.20.0.0 223.255.255.255 192.0.3.1 203.0.114.1 example.com Example.COM. a.b.c.d \
         1.1.1.1.nip.io 2606:4700:4700::1111 2a00:1450:4001:81b::200e; do
  hook_private_host "$h"; expect "hook_private_host edge: [$h] is public" "$?" "1"
done

# --- API bases must be https ---
# provider:variable that sets the base:variable that holds it (the provider swaps an http:// base for https://refused.invalid)
for pv in heroku:HEROKU_API:HEROKU_API netlify:NETLIFY_API:NETLIFY_API cloudflare:CLOUDFLARE_API_BASE:CLOUDFLARE_API; do
  p="${pv%%:*}"; v="${pv#*:}"; r="${v#*:}"; v="${v%%:*}"
  got="$(env -u DEPLOYS_TESTING "$v=http://api.example.test" DEPLOYS_LIB=1 bash -c ". ./deploys >/dev/null 2>&1; . ./providers/$p.sh 2>/dev/null; echo \"\$$r\"")"
  case "$got" in https://*) ok "$p: http:// base is not used" ;; *) fail "$p: http:// base refused" "got [$got]" ;; esac
done

# --- robustness: huge numbers, budget 0, typo hint, export folder, risk of .sql ---
out="$(cli digest --days 99999999999999999999 2>&1)"
expect "--days with a huge number: our error only (2/1), no raw bash message" "$(printf '%s' "$out" | grep -c 'integer expression')" "0"
cli budget set 0 >/dev/null 2>&1; expect "budget set 0 is refused" "$?" "2"
cli budget set 5 >/dev/null 2>&1; expect "budget set 5 works" "$?" "0"
expect "typo hint: a three-letter word does not suggest fly/hook" "$(cli foo 2>&1 | grep -c 'Did you mean: fly')" "0"
expect "typo hint: a close command is named" "$(cli statu 2>&1 | grep -c 'Did you mean:.*status')" "1"
out="$(cli export --out /nonexistent/dir/x.csv 2>&1)"
expect "export into a missing folder: no raw mktemp text" "$(printf '%s' "$out" | grep -c 'mkstemp')" "0"
sqlrisk() { echo "{\"files\":[{\"filename\":\"$1\"}]}" | jq -c "${RISK_DEF%;}; "'[(.files // [])[] | .filename | {mig: test(re_mig), cfg: test(re_cfg)}] | .[0]'; }
expect "risk: a numbered .sql is a migration" "$(sqlrisk 20260101_add_users.sql)" '{"mig":true,"cfg":false}'
expect "risk: a seed .sql in a test folder is not red" "$(sqlrisk test/seed.sql | jq -r .mig)" "false"

# --- key_of: the command's complaint is shown (masked); hook_head encodes the ref ---
out="$(unset RENDER_API_KEY; RENDER_API_KEY_CMD='echo "vault is locked, token=ghp_abcdefghijklmnop1234" >&2' key_of render 2>&1)"
case "$out" in *"printed no key. It said: vault is locked"*) ok "key_of: the command's stderr line is named" ;; *) fail "key_of: stderr line" "[$out]" ;; esac
expect "key_of: and its token is masked" "$(printf '%s' "$out" | grep -c ghp_)" "0"
printf '#!/bin/bash\necho "$*" >> "%s/gh.args"\n' "$tmp" > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
. ./providers/hook.sh; PATH="$tmp/bin:$PATH" hook_head acme/shop 'feat/a#b?c%d' >/dev/null 2>&1
expect "hook_head: # ? % in a branch are encoded" "$(cat "$tmp/gh.args")" "api repos/acme/shop/commits/feat%2Fa%23b%3Fc%25d"

# --- deploys help <command> ---
expect "help <cmd> is <cmd> --help" "$(cli help freeze 2>&1 | head -n 1 | cut -c1-25)" "  deploys freeze [status]"
cli help nosuchcmd >/dev/null 2>&1; expect "help <unknown> is a usage error" "$?" "2"

# --- deploys lock / unlock: refused like a closed window, --force goes ahead ---
export DEPLOYS_LOCKS="$tmp/project-locks.json"; rm -f "$DEPLOYS_LOCKS"
export LOCKS_FILE="$DEPLOYS_LOCKS"
cli lock >/dev/null 2>&1; expect "lock: nothing locked lists nothing and exits 0" "$?" "0"
cli lock web >/dev/null 2>&1; expect "lock: a lock needs a reason (usage, 2)" "$?" "2"
expect "lock: locking says so" "$(DEPLOYS_LOCKS="$DEPLOYS_LOCKS" cli lock web "migration running" 2>&1 | head -n 1)" "web is locked: migration running. Starts are refused until: deploys unlock web"
expect "lock: --json lists it" "$(DEPLOYS_LOCKS="$DEPLOYS_LOCKS" cli lock --json | jq -r '.web.reason')" "migration running"
expect "lock_denied names the lock" "$(lock_denied web | grep -c '^web is locked: migration running (since ')" "1"
expect "lock_denied: platform:name is the same project" "$(lock_denied vercel:web | cut -c1-12)" "web is locke"
expect "lock_denied: another project is free" "$(lock_denied api)" ""
( export forced=0 window_checked=""; freeze_check web ) >/dev/null 2>&1; expect "freeze_check refuses a locked project" "$?" "1"
( export forced=1 window_checked=""; freeze_check web; [ -n "$frozen" ] ) >/dev/null 2>&1; expect "freeze_check --force goes ahead and notes it" "$?" "0"
( export forced=0 window_checked=""; freeze_check api ) >/dev/null 2>&1; expect "freeze_check lets another project through" "$?" "0"
DEPLOYS_LOCKS="$DEPLOYS_LOCKS" cli unlock web >/dev/null 2>&1
expect "unlock opens it again" "$(lock_denied web)" ""
cli lock 'a;b' x >/dev/null 2>&1; expect "lock: a strange name is refused" "$?" "2"

# --- selfupdate_newer and http_notfound_hint (no test named them before) ---
newer() { selfupdate_newer "$1" "$2" && echo yes || echo no; }
expect "selfupdate_newer: 0.10.0 is newer than 0.9.10" "$(newer 0.10.0 0.9.10)" yes
expect "selfupdate_newer: 0.9.10 is not newer than 0.10.0" "$(newer 0.9.10 0.10.0)" no
expect "selfupdate_newer: the same version is not newer" "$(newer 0.14.0 0.14.0)" no
expect "selfupdate_newer: 1.0 against 0.99.9" "$(newer 1.0 0.99.9)" yes
expect "selfupdate_newer: a missing part counts as 0" "$(newer 0.14 0.14.0)" no
expect "http_notfound_hint: a service id" "$(http_notfound_hint /v1/services/srv-1)" ' (not found: no service "srv-1"; renamed or deleted?)'
expect "http_notfound_hint: a path under /api/" "$(http_notfound_hint /api/)" ' (not found: the path /api/; renamed or deleted?)'
expect "http_notfound_hint: a bare versioned path" "$(http_notfound_hint /v1/projects)" ' (not found: the path /v1/projects; renamed or deleted?)'

# --- lib/perfdocker.sh: databases stop last and start first (a fake docker logs the calls) ---
printf '#!/bin/bash\necho "docker $*" >> "%s/docker.log"\nexit 0\n' "$tmp" > "$tmp/bin/docker"; chmod +x "$tmp/bin/docker"
stack='{"stack":"shop","ids":"web1 web2 db1","dbIds":"db1"}'
: > "$tmp/docker.log"; PATH="$tmp/bin:$PATH" perfdocker_act stop "$stack" >/dev/null 2>&1
expect "perfdocker: stop takes the web containers first, the database last" "$(grep -v inspect "$tmp/docker.log" | tr '\n' '|')" "docker stop web1 web2|docker stop db1|"
: > "$tmp/docker.log"; DEPLOYS_PERF_DB_WAIT=0 PATH="$tmp/bin:$PATH" perfdocker_act start "$stack" >/dev/null 2>&1
expect "perfdocker: start brings the database up first" "$(grep -v inspect "$tmp/docker.log" | tr '\n' '|')" "docker start db1|docker start web1 web2|"
: > "$tmp/docker.log"; PATH="$tmp/bin:$PATH" perfdocker_act stop '{"stack":"x","ids":"a b","dbIds":""}' >/dev/null 2>&1
expect "perfdocker: a stack without a database is one stop" "$(grep -v inspect "$tmp/docker.log" | tr '\n' '|')" "docker stop a b|"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
