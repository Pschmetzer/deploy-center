#!/bin/bash
# deploys env: list, diff, set and rm (lib/x-env.sh: names only; set and rm ask first and never put a value on a command
# line or in the journal) and pull and push (lib/envfile.sh: made-up variables). The hosts' API calls are replaced;
# nothing leaves this Mac.
. "$(dirname "$0")/lib.sh"
calls="$tmp/calls"; export calls
run() {  # run <platform> <args of deploys env...>
  local plat="$1"; shift
  (
    DEPLOYS_LIB=1; . ./deploys
    resolve() { PLAT="$plat"; PID=p1; PNAME="$1"; }
    vercel_call() {
      case "$*" in
        *--method*) echo "vercel $1 $3" >> "$calls"; case "$*" in *--input*) cat "${@: -1}" >> "$calls.bodies"; echo >> "$calls.bodies" ;; esac ;;
        *) echo '{"envs":[{"id":"e1","key":"API_URL","value":"hidden-v","target":["production","preview"]},{"id":"e2","key":"TOKEN","value":"hidden-t","target":["production"]}]}' ;;
      esac
    }
    render_env_names() { echo '[{"key":"DB","targets":["production"]}]'; }
    render_call() { echo "render $1 $2" >> "$calls"; [ -z "${3:-}" ] || printf '%s\n' "$3" >> "$calls.bodies"; }
    netlify_call() {
      case "$1 $2" in
        "GET /sites/p1") echo '{"account_id":"acc1"}' ;;
        "GET "*) echo '[{"key":"A","values":[{"id":"v1","context":"production","value":"hidden-a"},{"id":"v2","context":"deploy-preview","value":"hidden-b"}]}]' ;;
        *) echo "netlify $1 $2" >> "$calls"; [ -z "${3:-}" ] || printf '%s\n' "$3" >> "$calls.bodies" ;;
      esac
    }
    x_env_main "$@"
  ) 2>&1
}
reset() { : > "$calls"; : > "$calls.bodies"; : > "$DEPLOYS_JOURNAL"; }
reset
out="$(run vercel web list)"
has "list: names and targets" "$out" "API_URL	production, preview"
expect "list: no value" "$(grep -c hidden <<<"$out")" 0
expect "list --json: no value" "$(run vercel web list --json | grep -c hidden)" 0
printf 'API_URL=x\nexport NEW_ONE=y\n' > "$tmp/.env"
out="$(run vercel web diff "$tmp/.env")"; rc=$?
expect "diff: a missing name is exit 1" "$rc" 1
has "diff: says which" "$out" "  - NEW_ONE"
has "diff: and what only the host has" "$out" "  - TOKEN"
out="$(printf 'sekret-1' | run vercel web set NEW_ONE)"
expect "set without --yes and no terminal: refused, nothing sent" "$(grep -c -- '--yes' <<<"$out"):$(wc -l < "$calls" | tr -d ' ')" "1:0"
reset; out="$(printf 'sekret-1' | run vercel web set NEW_ONE --yes)"
expect "set: a new variable is posted" "$(cat "$calls")" "vercel /v10/projects/p1/env POST"
expect "set: the body" "$(jq -c '[.key, .value, .target]' "$calls.bodies")" '["NEW_ONE","sekret-1",["production"]]'
expect "set: the value is not printed or journaled" "$(grep -c sekret <<<"$out"):$(grep -c sekret "$DEPLOYS_JOURNAL")" "0:0"
has "set: the journal names the variable" "$(cat "$DEPLOYS_JOURNAL")" "Variable NEW_ONE set"
reset; printf 'line one\nline two' | run vercel web set TOKEN --yes >/dev/null
expect "set: an existing one is changed, several lines kept" "$(cat "$calls"):$(jq -r .value "$calls.bodies" | wc -l | tr -d ' ')" "vercel /v9/projects/p1/env/e2 PATCH:2"
reset; out="$(printf s | run vercel web set API_URL --yes)"
has "set: a value shared with preview is not changed by itself" "$out" "Nothing was changed"
expect "set: nothing sent" "$(wc -l < "$calls" | tr -d ' ')" 0
has "rm: not one target of a shared value" "$(run vercel web rm API_URL --target preview --yes)" "cannot be removed"
reset; run vercel web rm TOKEN --yes >/dev/null
expect "rm" "$(cat "$calls")" "vercel /v9/projects/p1/env/e2 DELETE"
has "a value on the command line is refused" "$(run vercel web set NAME value --yes)" "never given on the command line"
reset; printf v | run render api set DB --yes >/dev/null; run render api rm DB --yes >/dev/null
expect "render: put and delete" "$(paste -sd' ' "$calls")" "render PUT /services/p1/env-vars/DB render DELETE /services/p1/env-vars/DB"
reset; printf v | run netlify site set A --target preview --yes >/dev/null; run netlify site rm A --target preview --yes >/dev/null; run netlify site rm A --yes >/dev/null
expect "netlify: one context, one value, the whole variable" "$(paste -sd' ' "$calls")" \
  "netlify PATCH /accounts/acc1/env/A?site_id=p1 netlify DELETE /accounts/acc1/env/A/value/v2?site_id=p1 netlify DELETE /accounts/acc1/env/A?site_id=p1"
has "digitalocean: no change" "$(printf v | run digitalocean app set X --yes)" "starts a deployment"

# deploys env pull|push (lib/envfile.sh): stand-in provider calls. No network, no account.
set +e
. lib/x-env.sh

f="$tmp/in.env"
cat > "$f" <<'E'
# a comment
PLAIN=abc # note
export QUOTED="a \"b\" \$c\nd"
SINGLE='x $y # z'
EMPTY=
PLAIN=last
E
expect "read: quotes, escapes, comments, export, the last one counts" "$(envfile_read < "$f" | jq -c 'from_entries')" \
  "$(jq -nc '{PLAIN:"last", QUOTED:"a \"b\" $c\nd", SINGLE:"x $y # z", EMPTY:""}')"
round="$(jq -nc '[{key:"A",value:"it\u0027s \"here\" \\ $HOME"},{key:"B",value:"two\nlines"},{key:"C",value:"plain $x"}]')"
expect "write then read gives the same values" "$(envfile_write <<<"$round" | envfile_read | jq -cS .)" "$(jq -cS . <<<"$round")"
printf 'A=1\nnot a line\n' | envfile_read >/dev/null 2>&1; [ $? != 0 ] && ok "read: a bad line is an error" || fail "read: bad line" "accepted"

# The command with stand-ins for the provider.
resolve() { PLAT=fake; PNAME="$1"; PID=p1; }
meta_str() { echo Fake; }
die() { echo "Error: $*" >&2; exit 1; }
die_usage() { echo "Error: $*" >&2; exit 2; }
require_write() { [ -z "${RO:-}" ] || die "read only"; }
journal_cli() { echo "$*" >> "$tmp/journal"; }
fake_env_values() { echo '{"vars":[{"key":"API_KEY","value":"s3cret-value"}],"unreadable":["HIDDEN"]}'; }
fake_env_targets() { echo '[{"key":"OLD","type":"sensitive","branch":"","targets":["production"]},{"key":"BOTH","type":"encrypted","branch":"","targets":["production","preview"]}]'; }
fake_env_set() { cp "$2" "$tmp/sent.json"; }
mkdir -p "$tmp/w"; cd "$tmp/w" || exit 1

o="$( (env_pull shop) 2>&1)"; rc=$?
expect "pull: exit 0" "$rc" 0
expect "pull: the file is yours only" "$(stat -c %a .env.shop.production 2>/dev/null || stat -f %Lp .env.shop.production)" 600
has "pull: the value is in the file" "$(cat .env.shop.production)" "API_KEY='s3cret-value'"
has "pull: the unreadable name is said" "$o" "HIDDEN"
case "$o" in *s3cret*) fail "pull: no value on the screen" "$o" ;; *) ok "pull: no value on the screen" ;; esac
( env_pull shop ) >/dev/null 2>&1; expect "pull: an existing file is kept (exit 1)" "$?" 1
( env_pull shop --force ) >/dev/null 2>&1; expect "pull --force replaces it" "$?" 0
( env_pull shop --target moon ) >/dev/null 2>&1; expect "pull: an unknown target exits 2" "$?" 2

printf 'OLD=new-secret\nBOTH=zzz-secret\nNEW=1\n' > up.env
o="$( (env_push shop up.env --target production) 2>&1)"; rc=$?
expect "push without --yes: exit 0" "$rc" 0
has "push without --yes: says nothing was changed" "$o" "Nothing was changed"
[ ! -e "$tmp/sent.json" ] && ok "push without --yes: nothing sent" || fail "push without --yes" "sent"
case "$o" in *secret*) fail "push: no value on the screen" "$o" ;; *) ok "push: no value on the screen" ;; esac
o="$( (env_push shop up.env --target production --yes) 2>&1)"; rc=$?
expect "push --yes: exit 0" "$rc" 0
expect "push --yes: the shared one is left alone, sensitive stays sensitive" "$(jq -c 'map([.key, .type, .target]) | sort' "$tmp/sent.json")" \
  '[["NEW","encrypted",["production"]],["OLD","sensitive",["production"]]]'
case "$(cat "$tmp/journal")" in *secret*) fail "push: no value in the journal" "$(cat "$tmp/journal")" ;; *) ok "push: no value in the journal" ;; esac
( env_push shop up.env --yes ) >/dev/null 2>&1; expect "push without --target exits 2" "$?" 2
( RO=1 env_push shop up.env --target production --yes ) >/dev/null 2>&1; expect "push: read-only is refused" "$?" 1

# The provider functions, with a stand-in for the call to the host.
cd - >/dev/null || exit 1
die() { echo "Error: $*" >&2; exit 1; }
(
  . providers/vercel.sh 2>/dev/null
  vercel_call() { case "$1" in
    /v10/*) echo '{"envs":[{"id":"e1","key":"A","type":"encrypted","target":["production"]},{"id":"e2","key":"B","type":"sensitive","target":["production"]},{"id":"e3","key":"C","type":"encrypted","target":["preview"]},{"id":"e4","key":"VERCEL","type":"system","target":["production"]},{"id":"e5","key":"D","type":"encrypted","target":["production"],"gitBranch":"x"}]}' ;;
    /v1/projects/p1/env/e1) echo '{"key":"A","value":"va"}' ;;
    *) return 1 ;; esac; }
  vercel_env_values p1 production
) > "$tmp/v.json"
expect "vercel: values of the target, sensitive named, system and branch ones left out" "$(jq -c . "$tmp/v.json")" '{"vars":[{"key":"A","value":"va"}],"unreadable":["B"]}'
(
  . providers/render.sh 2>/dev/null
  render_call() { echo '[{"envVar":{"key":"A","value":"ra"},"cursor":"c"}]'; }
  render_env_values srv-1 production
) > "$tmp/r.json"
expect "render: values" "$(jq -c .vars "$tmp/r.json")" '[{"key":"A","value":"ra"}]'

exit "$fails"