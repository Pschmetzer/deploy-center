#!/bin/bash
# Round 62 (docs/IDEEN-62.md): issue-report, host-compare, env-age, whatsnew, repo-match, meta-check, image-check,
# health-paths, error-kind. Stand-ins and a local server only; nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# issue-report: a cut-off last journal line hides only itself.
printf '%s\n' '{"at":"2026-12-14T10:00:00Z","platform":"Vercel","result":"live"}' '{"at":"2026-12-14T11:00:00Z","platform":"Vercel","result":"failed"}' > "$DEPLOYS_JOURNAL"
printf '{"at":"2026-12-14T1' >> "$DEPLOYS_JOURNAL"
has "issue-report: the good lines stay" "$(cli issue-report 2>/dev/null)" "2026-12-14T11:00:00Z Vercel failed"

# issue-report: from doctor only booleans, versions and key sources get into the public text.
printf '#!/bin/bash\n[ "$1" = doctor ] && echo %s\n' "'{\"jq\":true,\"jqVersion\":\"1.7\",\"hooks\":[{\"name\":\"acme-shop\"}],\"providers\":{\"coolify\":{\"url\":\"https://coolify.shop.example\",\"keySource\":\"env\",\"keyOk\":false,\"error\":\"no answer from coolify.shop.example\"}}}'" > "$tmp/doc"; chmod +x "$tmp/doc"
o="$(strict 'SELF="$1"; x_issue_report_main' "$tmp/doc" 2>/dev/null)"
expect "issue-report: no hook name, URL or error text" "$(grep -cE 'acme-shop|shop\.example' <<<"$o")" "0"
expect "issue-report: what helps stays" "$(sed -n '/^```json/,/^```$/p' <<<"$o" | sed '1d;$d' | jq -c .)" '{"jq":true,"jqVersion":"1.7","providers":{"coolify":{"keySource":"env","keyOk":false,"error":"yes"}}}'

# host-compare: a price variable that is no number is left out, not a jq error.
expect "host-compare: a bad price is left out" "$(DEPLOYS_VERCEL_USD_PER_MIN=abc strict 'host_compare_prices' 2>&1)" "{}"

# env-age: a name that is no project, or a list that cannot be read, is an error.
printf '#!/bin/bash\n[ "$1" = list ] && echo %s\n' "'[{\"platform\":\"vercel\",\"name\":\"web\"}]'" > "$tmp/self"; chmod +x "$tmp/self"
o="$(strict 'SELF="$1"; x_env_age_main shop' "$tmp/self" 2>&1)"; rc=$?
expect "env-age: no such project: exit 1" "$rc" 1
has "env-age: names it" "$o" "No project named shop"
expect "env-age: an unreadable list: exit 1" "$(strict 'SELF=false; x_env_age_main' >/dev/null 2>&1; echo $?)" 1

# whatsnew: a literal \n in the changelog stays.
expect "whatsnew: a literal \\n stays" "$(printf '## 1.2.3 - 2026-12-01\n- `printf "a\\n"` ends lines\n' | strict 'whatsnew_sections' | jq -r .text)" '- `printf "a\n"` ends lines'

# repo-match: a bad name is a wrong call.
expect "repo-match: a bad name: exit 2" "$(strict 'x_repo_match_main "a b"' >/dev/null 2>&1; echo $?)" 2

# meta-check, image-check: a page over 800 KB is read in part, not a silent end.
{ printf '<html lang="en"><head><title>Shop</title></head><body>'; i=0; while [ $i -lt 30000 ]; do printf '<img src="/i%05d.png" alt="item %05d">\n' $i $i; i=$((i+1)); done; } > "$tmp/big.html"
expect "meta-check: a big page" "$(strict 'x="$(meta_parse < "$1")"; jq -r ".title" <<<"$x"' "$tmp/big.html" 2>&1)" "Shop"
expect "image-check: a big page" "$(strict 'x="$(img_parse / < "$1")"; jq -r "length == 20" <<<"$x"' "$tmp/big.html" 2>&1)" "true"

# error-kind: a big log with the error at the top is still known.
{ echo "npm ERR! Cannot find module 'left-pad'"; i=0; while [ $i -lt 20000 ]; do echo "    at step $i of the build, nothing wrong here at all"; i=$((i+1)); done; } > "$tmp/big.log"
expect "error-kind: a big log" "$(strict 'error_kind_of < "$1" | jq -r .kind' "$tmp/big.log" 2>&1)" "module"

# health-paths: the real curl against a local server: the fields are split.
mkdir -p "$tmp/www"; printf '{"ok":true}' > "$tmp/www/health"
port=$((20000 + RANDOM % 20000))
( cd "$tmp/www" && exec python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1 ) & srv=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -s --noproxy '*' -o /dev/null "http://127.0.0.1:$port/" && break; sleep 0.3; done
o="$(NO_PROXY='*' no_proxy='*' strict 'hp_probe "$1"' "http://127.0.0.1:$port/health" | cut -d $'\x1f' -f 1,3 | tr $'\x1f' ' ')"
kill "$srv" 2>/dev/null
expect "health-paths: status and size apart" "$o" "200 11"

[ "$fails" -eq 0 ] && echo "All round 62 tests passed." || { echo "$fails failed"; exit 1; }
