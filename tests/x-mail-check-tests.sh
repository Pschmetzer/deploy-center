#!/bin/bash
# deploys mail-check: a fake dig answers for made-up domains; no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
cat > "$tmp/bin/dig" <<'EOS'
#!/bin/bash
n="${!#}"
case "$n" in *down.example) exit 9 ;; esac
echo ';; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 1'
rec() { printf '%s.\t300\tIN\tTXT\t%s\n' "$n" "$1"; }
case "$n" in
  good.example) rec '"v=spf1 include:_spf.mail.example " "-all"' ;;
  _dmarc.good.example) rec '"v=DMARC1; p=reject"' ;;
  s1._domainkey.good.example) rec '"v=DKIM1; k=rsa; p=MIGf"' ;;
  weak.example) rec '"v=spf1 +all"' ;;
  _dmarc.weak.example) rec '"v=DMARC1; p=none"' ;;
esac
EOS
chmod +x "$tmp/bin/dig"
export PATH="$tmp/bin:$PATH"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

r="$(lib x_mail_check_main good.example --json)"
expect "all three set, split strings joined" "$(jq -c '[.problems, .dkim, .dmarcPolicy, (.spf[0] | endswith("-all"))]' <<<"$r")" '[[],["s1"],"reject",true]'
rc=0; r="$(lib x_mail_check_main weak.example --json)" || rc=$?
expect "open SPF, policy none, no key" "$(jq '.problems | length' <<<"$r") $rc" '3 1'
rc=0; lib x_mail_check_main down.example >/dev/null 2>&1 || rc=$?
expect "no DNS answer is not a result" "$rc" 3
exit "$fails"
