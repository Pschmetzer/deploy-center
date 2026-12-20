#!/bin/bash
# deploys dns-check (lib/x-dns-check.sh): custom domains against their host, with a stand-in dig and a stand-in
# project list (all_json). No real DNS query.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/dig" <<'D'
#!/bin/bash
t=""; n=""; for a; do case "$a" in CNAME|A) t="$a" ;; +*) ;; *) n="$a" ;; esac; done
echo "$t $n" >> "$DIG_LOG"
case "$t $n" in
  "CNAME err.example.com") echo ";; connection timed out; no servers could be reached"; exit 9 ;;
  "CNAME shop.example.com") echo "cname.vercel-dns.com." ;;
  "CNAME docs.example.com") echo "acme-docs.netlify.app." ;;
  "CNAME moved.example.com") echo "acme-moved.netlify.app." ;;
  "A example.org") echo "76.76.21.21" ;;
  "A proxied.example.com") printf '104.21.1.1\n172.67.1.1\n' ;;
  "A pages.example.net") printf '185.199.108.153\n185.199.109.153\n' ;;
esac
D
chmod +x "$tmp/bin/dig"
export DIG_LOG="$tmp/dig.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"Shop.Example.com\",\"url\":\"https://shop.vercel.app\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"domain\":\"docs.example.com\",\"url\":\"https://docs.netlify.app\"},
      {\"platform\":\"vercel\",\"name\":\"moved\",\"domain\":\"moved.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"apex\",\"domain\":\"example.org\",\"url\":null},
      {\"platform\":\"render\",\"name\":\"api\",\"domain\":\"proxied.example.com\",\"url\":null},
      {\"platform\":\"ghpages\",\"name\":\"site\",\"domain\":\"pages.example.net\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"dead\",\"domain\":\"gone.example.com\",\"url\":null},
      {\"platform\":\"vercel\",\"name\":\"plain\",\"domain\":null,\"url\":\"https://plain.vercel.app\"}]"; }
    json="$1"; shift; x_dns_check_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "problems first, platform addresses left out" "$(jq -c '.domains | map([.host, .state])' <<<"$j")" \
  '[["moved.example.com","elsewhere"],["gone.example.com","none"],["proxied.example.com","unknown"],["docs.example.com","ok"],["example.org","ok"],["pages.example.net","ok"],["shop.example.com","ok"]]'
expect "elsewhere names the host" "$(jq -c '.domains[0] | [.platform, .pointsTo]' <<<"$j")" '["vercel",["netlify"]]'
expect "a CNAME wins over A" "$(grep -c '^A shop.example.com' "$DIG_LOG")" "0"
expect "problems" "$(jq .problems <<<"$j")" "2"
expect "exit 1 with a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: elsewhere" "$o" "moved.example.com  POINTS AT netlify, not vercel (CNAME acme-moved.netlify.app)"
has "text: none" "$o" "gone.example.com  NO RECORD"
has "text: unknown" "$o" "proxied.example.com  unknown (A 104.21.1.1, A 172.67.1.1)"
has "text: ok" "$o" "shop.example.com  ok (CNAME cname.vercel-dns.com)"
has "text: changes nothing" "$o" "nothing was changed here"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
run2() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"err\",\"domain\":\"err.example.com\",\"url\":null}]"; }
    json="$1"; shift; x_dns_check_main "$@"' _ "$@"
}
j="$(run2 1)"; rc=$?
expect "a failed lookup is not NO RECORD" "$(jq -c '[.domains[0].state, .problems, .unchecked]' <<<"$j")" '["unknown",0,1]'
expect "and not an all-clear" "$rc" "1"
has "text: not checked" "$(run2 0 --exit-zero)" "err.example.com  NOT CHECKED"
exit "$fails"
