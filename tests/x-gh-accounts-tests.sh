#!/bin/bash
# deploys gh-accounts: the account per GitHub owner; gh is a made-up function, no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config"
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
case "$1 $2" in
  "auth token") case "$4" in work) echo tok-work ;; broke) echo tok-broke ;; *) exit 1 ;; esac ;;
  "api rate_limit") if [ "${GH_TOKEN:-}" = tok-broke ]; then echo '{"remaining":5,"limit":5000,"reset":1}'; else echo '{"remaining":4000,"limit":5000,"reset":1}'; fi ;;
  *) echo "token=${GH_TOKEN:-active}" ;;
esac
SH
chmod +x "$tmp/bin/gh"
lib() { PATH="$tmp/bin:$PATH" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" NO_COLOR=1 DEPLOYS_LIB=1 GH_TOKEN="" bash -c '. ./deploys; set +e; '"$1" 2>"$tmp/err" </dev/null; }

expect "set: a login gh does not know is refused" "$(lib '(x_gh_accounts_main set acme nobody) >/dev/null; echo $?')" 1
expect "set: an odd owner is refused" "$(lib '(x_gh_accounts_main set "a/b" work) >/dev/null; echo $?')" 2
lib 'x_gh_accounts_main set Acme work; x_gh_accounts_main set client broke' >/dev/null
expect "list" "$(lib 'x_gh_accounts_main list --json' | jq -c .)" '{"acme":"work","client":"broke"}'
expect "a repo of the owner goes with its login" "$(lib 'gh api repos/ACME/shop/commits/main')" "token=tok-work"
expect "-R names the repo too" "$(lib 'gh pr view 1 -R acme/shop')" "token=tok-work"
expect "another owner: the active account" "$(lib 'gh api repos/other/shop')" "token=active"
expect "the token does not stay behind" "$(lib 'gh api repos/acme/shop >/dev/null; echo "[${GH_TOKEN:-}]"')" "[]"
expect "parallel readers get it too" "$(lib 'echo x | xargs_par -n 1 bash -c "gh api repos/acme/shop" _')" "token=tok-work"
expect "low budget: only that account's owners" "$(lib 'gh_low_owners "[{\"repo\":\"acme/a\"},{\"repo\":\"client/b\"},{\"repo\":\"other/c\"}]"')" '["client"]'
expect "low budget: said once, with the account" "$(grep -c 'limit of broke' "$tmp/err")" 1
lib 'x_gh_accounts_main remove client' >/dev/null
echo '{"owners":{"acme":"gone"}}' > "$tmp/config/github-accounts.json"
expect "a login gh lost: the call fails, never another account" "$(lib 'gh api repos/acme/shop; echo $?')" 1
[ "$fails" = 0 ] && echo "All gh-accounts tests passed." || { echo "$fails failed."; exit 1; }
