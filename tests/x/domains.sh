#!/bin/bash
# deploys domains <project> (lib/domains.sh): what each host says about a project's domains. Nothing leaves this Mac.
. "$(dirname "$0")/lib.sh"
run() {  # run <platform> <args of deploys domains...>
  local plat="$1"; shift
  (
    DEPLOYS_LIB=1; . ./deploys; json="${J:-0}"
    resolve() { PLAT="$plat"; PID=p1; PNAME="$1"; }
    vercel_call() {
      case "$1" in
        */projects/*) echo '{"domains":[{"name":"shop.example.com","verified":true},{"name":"new.example.com","verified":false,"verification":[{"type":"TXT","domain":"_vercel.example.com","value":"vc-abc"}]}]}' ;;
        */shop.example.com/config) echo '{"misconfigured":false}' ;;
        *) echo '{"misconfigured":true}' ;;
      esac
    }
    render_call() { echo '[{"customDomain":{"name":"api.example.com","verificationStatus":"verified"}}]'; }
    netlify_call() {
      case "$2" in
        */ssl) echo '{"domains":["*.example.com"]}' ;;
        *) echo '{"id":"p1","custom_domain":"www.example.com","domain_aliases":["example.org"]}' ;;
      esac
    }
    domains_main "$@"
  ) 2>&1
}
o="$(run vercel web)"; rc=$?
expect "Vercel: exit 1 with an unverified domain" "$rc" 1
has "Vercel: verified and DNS" "$o" "shop.example.com  verified  DNS ok"
has "Vercel: the record to set" "$o" "set TXT _vercel.example.com = vc-abc"
has "Vercel: not verified, DNS wrong" "$o" "new.example.com  NOT VERIFIED  DNS WRONG"
o="$(run render web)"; rc=$?
expect "Render: all verified, exit 0" "$rc" 0
has "Render: verified" "$o" "api.example.com  verified"
o="$(J=1 run netlify web)"; rc=$?
expect "Netlify: exit 1 without a certificate for a name" "$rc" 1
expect "Netlify: covered by the wildcard or not" "$(jq -c '[.domains[].dns]' <<<"$o")" '["ok","no certificate"]'
o="$(run fly web)"
has "another host: says which are read" "$o" "Vercel, Render and Netlify only"
[ "$fails" = 0 ]
