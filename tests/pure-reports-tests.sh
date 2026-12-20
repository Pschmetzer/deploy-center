#!/bin/bash
# The pure report builders of three site and workflow checks (tls-check, access-check, actions-audit): rows in, report out.
# No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# call <function> <args...>: run one function of deploys without running a command.
call() { bash -c 'DEPLOYS_LIB=1 . ./deploys; "$@"' _ "$@" 2>/dev/null; }

# tls_alt_h3: only the last response of a redirect chain counts; CRLF line ends and any case.
expect "tls_alt_h3: h3 offered" "$(call tls_alt_h3 $'HTTP/2 200\r\nAlt-Svc: h3=":443"; ma=86400\r\n')" true
expect "tls_alt_h3: h3-29 draft offered" "$(call tls_alt_h3 $'HTTP/2 200\nalt-svc: h3-29=":443"\n')" true
expect "tls_alt_h3: only h2 offered" "$(call tls_alt_h3 $'HTTP/2 200\nalt-svc: h2=":443"\n')" false
expect "tls_alt_h3: an earlier response's offer does not count" "$(call tls_alt_h3 $'HTTP/2 301\nalt-svc: h3=":443"\n\nHTTP/2 200\n')" false
expect "tls_alt_h3: nothing at all" "$(call tls_alt_h3 '')" false

# tls_from: old TLS is the problem, notes never count as problems, worst first.
rows='[{"platform":"vercel","name":"b","url":"https://b.example","reached":true,"http":"1.1","h3":false,"tls13":false,"oldTls":false},
       {"platform":"vercel","name":"a","url":"https://a.example","reached":true,"http":"2","h3":true,"tls13":true,"oldTls":true},
       {"platform":"netlify","name":"c","url":"https://c.example","reached":false,"http":"0","h3":false,"tls13":false,"oldTls":true}]'
out="$(call tls_from "$rows")"
expect "tls_from: two problems (old TLS, also without an answer)" "$(jq .problems <<<"$out")" 2
expect "tls_from: worst first, then reached, then name" "$(jq -r '[.sites[].project] | join(",")' <<<"$out")" "vercel:a,netlify:c,vercel:b"
expect "tls_from: a host that speaks only old TLS says so" "$(jq -r '.sites[1].problems[0]' <<<"$out")" "answers only over TLS 1.0 or 1.1, which browsers dropped in 2020"
expect "tls_from: no TLS 1.3 and HTTP/1.1 are notes" "$(jq '.sites[2].notes | length' <<<"$out")" 2
expect "tls_from: an unreached site has no notes" "$(jq '.sites[1].notes | length' <<<"$out")" 0
expect "tls_from: no rows, no problems" "$(call tls_from '[]' | jq -c .)" '{"sites":[],"problems":0}'

# a11y_from: problems and notes from a page scan.
scan='{"links":3,"buttons":1,"fields":2,"unnamedLinks":["","/x"],"unnamedButtons":1,"unlabelled":["email","name","a","b"],"zoomBlocked":true,"h1":0,"skips":["h2 to h4"],"untitledFrames":1}'
rows="[{\"platform\":\"vercel\",\"name\":\"s\",\"url\":\"https://s.example\",\"reached\":true,\"scan\":$scan},
       {\"platform\":\"vercel\",\"name\":\"clean\",\"url\":\"https://c.example\",\"reached\":true,\"scan\":{\"links\":1,\"buttons\":0,\"fields\":0,\"unnamedLinks\":[],\"unnamedButtons\":0,\"unlabelled\":[],\"zoomBlocked\":false,\"h1\":1,\"skips\":[],\"untitledFrames\":0}},
       {\"platform\":\"vercel\",\"name\":\"down\",\"url\":\"https://d.example\",\"reached\":false,\"scan\":null}]"
out="$(call a11y_from "$rows")"
expect "a11y_from: four problems on the bad page" "$(jq .problems <<<"$out")" 4
expect "a11y_from: the bad page comes first" "$(jq -r '.sites[0].project' <<<"$out")" "vercel:s"
expect "a11y_from: plural of links" "$(jq -r '.sites[0].problems[0]' <<<"$out")" "2 links without text"
expect "a11y_from: singular of button" "$(jq -r '.sites[0].problems[1]' <<<"$out")" "1 button without text"
expect "a11y_from: fields list at most three names" "$(jq -r '.sites[0].problems[2]' <<<"$out")" "4 form fields without a label (email, name, a)"
expect "a11y_from: no h1 is a note, not a problem" "$(jq -r '.sites[0].notes[0]' <<<"$out")" "no <h1>"
expect "a11y_from: an unreached site has neither" "$(jq -c '[.sites[] | select(.project == "vercel:down") | (.problems, .notes)]' <<<"$out")" "[[],[]]"

# aa_from: unreadable repos are listed apart, the rest sorted worst first.
rows='[{"repo":"o/b","projects":["p"],"workflows":[{"file":"ci.yml","problems":[],"warnings":["w"]}]},
       {"repo":"o/a","projects":["p"],"workflows":[{"file":"x.yml","problems":["p1","p2"],"warnings":[]},{"file":"y.yml","problems":[],"warnings":[]}]},
       {"repo":"o/z","projects":["p"],"unreadable":true}]'
out="$(call aa_from "$rows")"
expect "aa_from: problems and warnings summed" "$(jq -c '[.problems,.warnings]' <<<"$out")" "[2,1]"
expect "aa_from: worst repo first" "$(jq -r '[.repos[].repo] | join(",")' <<<"$out")" "o/a,o/b"
expect "aa_from: unreadable repo listed apart" "$(jq -c .unreadable <<<"$out")" '["o/z"]'
expect "aa_from: worst workflow first within a repo" "$(jq -r '.repos[0].workflows[0].file' <<<"$out")" "x.yml"

[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
