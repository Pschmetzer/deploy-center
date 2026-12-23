#!/bin/bash
# deploys worklog (lib/x-worklog.sh): what sessions checked on a pull request, kept on this Mac; the PR comment through a
# stand-in gh. Made-up repositories in a temporary folder; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in [$2]" ;; esac; }
hasnt() { case "$2" in *"$3"*) fail "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOW=1797674400   # 2026-12-19 10:00 UTC
mkdir -p "$DEPLOYS_CONFIG"
unset ANTHROPIC_MODEL
D="$PWD/deploys"
here="$PWD"

# A checkout of example/shop: main, origin/main, and a branch on top of it.
r="$tmp/shop"
git init -q -b main "$r"; git -C "$r" commit -q --allow-empty -m one
git -C "$r" remote add origin git@github.com:Example/Shop.git
git -C "$r" update-ref refs/remotes/origin/main HEAD
git -C "$r" checkout -q -b claude/cart; git -C "$r" commit -q --allow-empty -m two
cd "$r" || exit 1

expect "nothing yet: list says so" "$("$D" worklog)" 'No worklog yet. A session adds one: deploys worklog <pr> add tests ok "…"'
has "show without entries says how to add one" "$("$D" worklog 12)" "No worklog for example/shop#12 yet"

# --- before the pull request: entries on the branch ---
"$D" worklog claude/cart add rebased >/dev/null
e="$(tail -n 1 "$DEPLOYS_CONFIG/worklog/example__shop.jsonl")"
expect "rebased is measured: HEAD holds origin/main" "$(jq -c '[.check, .ok, (.base | length), (.head | length), .branch, .pr]' <<<"$e")" '["rebased",true,40,40,"claude/cart",null]'
expect "the file is for this user only" "$(stat -c %a "$DEPLOYS_CONFIG/worklog/example__shop.jsonl" 2>/dev/null || stat -f %Lp "$DEPLOYS_CONFIG/worklog/example__shop.jsonl")" "600"
expect "the time of the entry" "$(jq -r .at <<<"$e")" "1797674400"

# --- the pull request: number and branch both written ---
"$D" worklog '#12' add typecheck ok "./build.sh --typecheck" --model model-x --session s-1 >/dev/null
ANTHROPIC_MODEL=model-y "$D" worklog 12 add tests ok "tests/state-tests.sh, tests/worklog-tests.sh" >/dev/null
"$D" worklog 12 add note "the cache key changed on purpose" >/dev/null
j="$("$D" worklog 12 --json)"
expect "show --json: repo, pr, branch, count" "$(jq -c '[.repo, .pr, .branch, .entries]' <<<"$j")" '["example/shop",12,"claude/cart",4]'
expect "show --json: the branch entry from before the PR counts for it" "$(jq -r '.log[0].check' <<<"$j")" "rebased"
expect "show --json: type check green, no hint" "$(jq -c '[.typecheckOk, .hint]' <<<"$j")" '[true,null]'
expect "show --json: the model from --model, else ANTHROPIC_MODEL" "$(jq -c '.models' <<<"$j")" '["model-x","model-y"]'
expect "show --json: the session" "$(jq -r '.log[1].session' <<<"$j")" "s-1"
expect "a note has no result" "$(jq -c '.log[3].ok' <<<"$j")" "null"
t="$("$D" worklog 12)"
has "show: one line per entry" "$t" "✓ typecheck: ./build.sh --typecheck — model-x"
has "show: the base commit of rebased" "$t" "(origin/main $(git -C "$r" rev-parse --short=7 origin/main),"
hasnt "show: no hint when the type check is green" "$t" "nothing waits"

# --- a failed check, and the quiet hint ---
"$D" worklog 13 add tests failed "tests/state-tests.sh: 2 failed" >/dev/null
t="$("$D" worklog 13)"
has "a failed check is shown as such" "$t" "✗ tests: tests/state-tests.sh: 2 failed"
has "without a type check: a quiet note, never a stop" "$t" "(no \"typecheck ok\" entry yet; a note, nothing waits for it)"
"$D" worklog 13 add typecheck failed >/dev/null
expect "the newest type check failed: said so" "$("$D" worklog 13 --json | jq -r .hint)" "the newest type check says failed"
"$D" worklog 13 add typecheck ok >/dev/null
expect "the newest one wins" "$("$D" worklog 13 --json | jq -c '[.typecheckOk, .hint]')" '[true,null]'
"$D" worklog 13 --json >/dev/null; expect "show exits 0 with or without the entry" "$?" "0"

# --- rebased that does not hold ---
git -C "$r" checkout -q main; git -C "$r" commit -q --allow-empty -m three; git -C "$r" update-ref refs/remotes/origin/main HEAD; git -C "$r" checkout -q claude/cart
"$D" worklog 12 add rebased ok 2>"$tmp/note" >/dev/null
expect "rebased behind origin/main: measured false, said so" "$(tail -n 1 "$DEPLOYS_CONFIG/worklog/example__shop.jsonl" | jq -c .ok):$(cut -c1-36 "$tmp/note")" "false:Note: HEAD does not hold origin/main"
"$D" worklog 12 add rebased --base main >/dev/null
expect "--base names another base" "$(tail -n 1 "$DEPLOYS_CONFIG/worklog/example__shop.jsonl" | jq -r '.base == "'"$(git -C "$r" rev-parse main)"'"')" "true"

# --- list ---
l="$("$D" worklog list --json)"
expect "list: one row per pull request, newest first" "$(jq -c '[.[] | [.repo, .pr, .entries]]' <<<"$l")" '[["example/shop",12,6],["example/shop",13,3]]'
has "list: a table" "$("$D" worklog)" "example/shop#12"
expect "list --repo narrows it" "$("$D" worklog list --repo other/thing --json)" "[]"

# --- elsewhere: --repo ---
cd "$tmp" || exit 1
expect "outside a checkout, the repository is needed" "$("$D" worklog 12 2>&1; echo "rc=$?")" $'Error: Which repository? Give --repo owner/name, or run it in a checkout whose origin is on GitHub.\nrc=2'
expect "--repo finds it, any case" "$("$D" worklog 12 --repo Example/Shop --json | jq -r .entries)" "6"
"$D" worklog 20 add rebased --repo example/shop >/dev/null
expect "rebased outside the checkout: not measured, no result" "$(tail -n 1 "$DEPLOYS_CONFIG/worklog/example__shop.jsonl" | jq -c '[.ok, .base]')" '[null,null]'

# --- refused ---
"$D" worklog 12 add tests ok "token ghp_abcdefghijklmnop1234" --repo example/shop >/dev/null 2>&1; rc=$?
expect "a text that looks like a secret is refused" "$rc:$(grep -c ghp_ "$DEPLOYS_CONFIG/worklog/example__shop.jsonl")" "1:0"
"$D" worklog 12 add merge ok --repo example/shop >/dev/null 2>&1; expect "an unknown check is a wrong call" "$?" "2"
"$D" worklog 12 add note --repo example/shop >/dev/null 2>&1; expect "a note needs a text" "$?" "2"
"$D" worklog 14 add typecheck "3 errors" --repo example/shop >/dev/null 2>&1; expect "a check without ok or failed is refused, not green" "$?:$("$D" worklog 14 --repo example/shop --json | jq -r .entries)" "2:0"
"$D" worklog '../x' --repo example/shop >/dev/null 2>&1; expect "a branch with .. is refused" "$?" "2"
"$D" worklog 12 add tests ok --model 'a b' --repo example/shop >/dev/null 2>&1; expect "--model with a space is refused" "$?" "2"

# --- the comment on the pull request (a stand-in gh) ---
mkdir -p "$tmp/bin"
printf '#!/bin/bash\necho "$*" >> "%s/gh.args"; cat > "%s/gh.body"; echo "{\\"html_url\\":\\"https://github.com/example/shop/pull/12#issuecomment-1\\"}"\n' "$tmp" "$tmp" > "$tmp/bin/gh"
chmod +x "$tmp/bin/gh"
p="$(PATH="$tmp/bin:$PATH" "$D" worklog 12 post --repo example/shop)"
has "post without --yes shows the comment" "$p" "| When (UTC) | Check | Result | Details | Model |"
has "post without --yes posts nothing" "$p" "Nothing was posted."
expect "post without --yes: gh not called" "$([ -f "$tmp/gh.args" ] && echo called || echo no)" "no"
p="$(PATH="$tmp/bin:$PATH" "$D" worklog 12 post --yes --repo example/shop)"
expect "post --yes: one comment through the GitHub API" "$(cat "$tmp/gh.args")" "api -X POST repos/example/shop/issues/12/comments --input -"
has "post --yes: the table is the body" "$(jq -r .body "$tmp/gh.body")" "| 2026-12-19 10:00 | typecheck | ok | ./build.sh --typecheck | model-x |"
has "post --yes: says where" "$p" "issuecomment-1"
"$D" worklog claude/cart post --yes --repo example/shop >/dev/null 2>&1; expect "post needs a pull request number" "$?" "2"
"$D" worklog 99 post --yes --repo example/shop >/dev/null 2>&1; expect "post with no entries is an error" "$?" "1"
cd "$here" || exit 1

echo; [ "$fails" = 0 ] && echo "worklog tests: all ok" || { echo "worklog tests: $fails failed"; exit 1; }
