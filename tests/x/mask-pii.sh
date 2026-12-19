#!/usr/bin/env bash
# af_mask with DEPLOYS_MASK_IPS (IDEEN-74 J758–J760): emails always, IP addresses as an option. The fixture is shared with
# the iPhone (ios/Tests/fixtures/pii-in.txt, pii-out.txt); made-up addresses from RFC 5737, RFC 3849 and RFC 2606.
. "$(dirname "$0")/lib.sh"
here="$PWD"; fx="$here/ios/Tests/fixtures"
out="$(DEPLOYS_LIB=1 DEPLOYS_MASK_IPS=1 bash -c '. "$1/deploys"; af_mask' _ "$here" < "$fx/pii-in.txt")"
expect "emails and IPs masked as the fixture says" "$out" "$(cat "$fx/pii-out.txt")"
out="$(DEPLOYS_LIB=1 bash -c 'unset DEPLOYS_MASK_IPS; . "$1/deploys"; af_mask' _ "$here" < "$fx/pii-in.txt")"
has "without the option an IP stays" "$out" "192.0.2.10"
case "$out" in *dev-one@example.com*) fail "emails are masked without the option" "an address is left" ;; *) ok "emails are masked without the option" ;; esac
out="$(DEPLOYS_LIB=1 DEPLOYS_MASK_IPS=1 AF_MASK_SCAN=1 bash -c '. "$1/deploys"; af_mask' _ "$here" < "$fx/pii-in.txt")"
has "deploys secrets (AF_MASK_SCAN) keeps addresses" "$out" "192.0.2.10"
exit "$fails"
