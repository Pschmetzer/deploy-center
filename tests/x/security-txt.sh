#!/bin/bash
# deploys security-txt (lib/x-security-txt.sh): /.well-known/security.txt, with a stand-in curl, a stand-in project
# list (all_json) and a fixed now (DEPLOYS_NOW, 2026-12-13). No real request.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
o=/dev/null; u=""
while [ "$#" -gt 0 ]; do case "$1" in -o) o="$2"; shift ;; -w|-A|--max-time|--max-redirs) shift ;; -*) ;; *) u="$1" ;; esac; shift; done
echo "$u" >> "$CURL_LOG"
host="${u#https://}"; host="${host%%/*}"
t() { printf '%b' "$1" > "$o"; printf '200 text/plain; charset=utf-8'; }
case "$host" in
  shop.example.com) t '# Our policy\r\nContact: mailto:security@example.com\r\nContact: https://example.com/report\r\nExpires: 2027-06-30T00:00:00.000Z\r\nPolicy: https://example.com/policy\r\n' ;;
  old.example.com) t 'Contact: mailto:sec@example.com\nExpires: 2026-01-31T23:00:00+01:00\n' ;;
  soon.example.com) t 'contact: mailto:sec@example.com\nexpires: 2026-12-20T00:00:00Z\n' ;;
  far.example.com) t 'Contact: mailto:sec@example.com\nExpires: 2030-01-01T00:00:00Z\n' ;;
  bare.example.com) t 'Policy: https://example.com/policy\n' ;;
  spa.example.com) printf '<!doctype html><html></html>' > "$o"; printf '200 text/html' ;;
  none.example.com) printf '404 text/html' ;;
  *) printf '000 '; exit 6 ;;
esac
C
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log" DEPLOYS_NOW=1797120000
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    # not printf "{…}" inside "$(…)": bash 3.2 brace-expands the JSON there
    all_json() { local h o=""; for h in shop old soon far bare spa none down; do o="$o,{\"platform\":\"vercel\",\"name\":\"$h\",\"domain\":\"$h.example.com\",\"url\":null}"; done; printf "[%s]" "${o#,}"; }
    json="$1"; shift; x_security_txt_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
st() { jq -c --arg p "vercel:$1" '.sites[] | select(.project == $p) | [.found, .problems, .notes]' <<<"$j"; }
expect "a good file" "$(jq -c '.sites[] | select(.project == "vercel:shop") | [.found, (.contacts | length), .expires, .policy, .daysLeft, .problems, .notes]' <<<"$j")" '[true,2,"2027-06-30T00:00:00.000Z","https://example.com/policy",199,[],[]]'
expect "expired" "$(st old)" '[true,["expired 316 days ago"],[]]'
expect "soon, fields in any case" "$(st soon)" '[true,[],["expires in 7 days"]]'
expect "too far ahead" "$(st far)" '[true,[],["Expires is more than a year ahead; RFC 9116 asks for less"]]'
expect "no Contact, no Expires" "$(st bare)" '[true,["no Contact field: nobody knows where to write","no Expires field (required by RFC 9116)"],[]]'
expect "an HTML page is no file" "$(st spa)" '[false,[],["no security.txt: a researcher who finds a hole has no address to report it"]]'
expect "a 404 is no file" "$(st none | jq -c '.[0]')" 'false'
expect "unreached: no note" "$(st down)" '[false,[],[]]'
expect "the well-known path" "$(grep -c '^https://shop.example.com/.well-known/security.txt$' "$CURL_LOG")" "1"
expect "totals" "$(jq -c '[.problems, .missing, .sites[0].project, .sites[-1].project]' <<<"$j")" '[3,2,"vercel:bare","vercel:down"]'
expect "exit 1 on a problem" "$rc" "1"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "missing alone is no problem: exit 0" "$(run 1 spa shop >/dev/null; echo $?)" "0"
o="$(run 0 --exit-zero)"
has "text: good" "$o" "vercel:shop  2 contacts, expires 2027-06-30"
has "text: none" "$o" "vercel:spa  none"
has "text: problem" "$o" "PROBLEM  expired 316 days ago"
has "text: advice" "$o" "serve it as /.well-known/security.txt"
run 1 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
