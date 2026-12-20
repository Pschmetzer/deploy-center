# shellcheck shell=bash
# lib/x-mail-check.sh — `deploys mail-check <domain>`: will mail from this domain arrive (SPF, DKIM, DMARC)?
#
#   deploys mail-check <domain> [--selector <name>] [--json]
#
# DNS lookups with dig, nothing else. DKIM keys sit under a name the sender chooses: the common ones are tried, so
# "not found" is a hint, not proof. Exit 1 with findings, 3 when DNS could not be asked. Sourced by deploys; uses die,
# die_usage, json.
# x-command: mail-check | SPF, DKIM and DMARC records of a mail domain (exit 1: something is missing or weak) | deploys mail-check <domain> [--selector <name>] [--json]

# mail_txt <name>: its TXT records, one per line, quotes and string splits removed; fails when DNS gave no answer
mail_txt() {
  local r
  r="$(dig +time=3 +tries=2 TXT "$1" 2>/dev/null)" || return 1
  grep -qE 'status: (NOERROR|NXDOMAIN)' <<<"$r" || return 1
  awk '$4 == "TXT" && $0 !~ /^;/' <<<"$r" | sed -E 's/^[^"]*"//; s/"[[:space:]]+"//g; s/"$//'
}

x_mail_check_main() {
  local usage="Usage: deploys mail-check <domain> [--selector <name>] [--json]" d="" sel="" s t spf dmarc dkim="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --selector) [ -n "${2:-}" ] || die_usage "$usage"; sel="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$d" ] || die_usage "$usage"; d="$1" ;;
    esac
    shift
  done
  [[ "$d" =~ ^[A-Za-z0-9][A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || die_usage "$usage"
  [[ "$sel" =~ ^[A-Za-z0-9._-]*$ ]] || die_usage "$usage"
  command -v dig >/dev/null 2>&1 || die "dig is missing"
  t="$(mail_txt "$d")" || { echo "Error: DNS did not answer for $d" >&2; return 3; }
  spf="$(grep -i '^v=spf1' <<<"$t" || true)"
  t="$(mail_txt "_dmarc.$d")" || { echo "Error: DNS did not answer for _dmarc.$d" >&2; return 3; }
  dmarc="$(grep -i '^v=DMARC1' <<<"$t" || true)"
  for s in ${sel:-default google selector1 selector2 k1 s1 s2 resend mail dkim}; do
    t="$(mail_txt "$s._domainkey.$d")" || continue
    ! grep -qE '(^|;)[[:space:]]*p=[A-Za-z0-9+/]' <<<"$t" || dkim+="$s "
  done
  out="$(jq -nc --arg d "$d" --arg spf "$spf" --arg dmarc "$dmarc" --arg dkim "${dkim% }" '
    ($spf | split("\n") | map(select(. != ""))) as $s
    | ($dmarc | split("\n")[0] // "") as $m
    | (($m | capture("(^|;)\\s*p=\\s*(?<p>[a-z]+)"; "i") | .p | ascii_downcase) // null) as $p
    | {domain: $d, spf: $s, dmarcPolicy: $p, dkim: ($dkim | split(" ") | map(select(. != ""))),
       problems: [
         (if ($s | length) == 0 then "No SPF record." elif ($s | length) > 1 then "More than one SPF record: receivers reject that."
          elif $s[0] | test("\\+all\\b") then "SPF ends in +all: anyone may send as this domain." else empty end),
         (if $p == null then "No DMARC record." elif $p == "none" then "DMARC policy is none: forged mail is still delivered." else empty end),
         (if $dkim == "" then "No DKIM key under the names tried (give yours with --selector)." else empty end) ]}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else jq -r 'if .problems == [] then "\(.domain): SPF, DKIM (\(.dkim | join(", "))) and DMARC (\(.dmarcPolicy)) are set." else (.problems[]) end' <<<"$out"
  fi
  [ "$(jq '.problems | length' <<<"$out")" = 0 ] || return 1
}
