#!/bin/bash
# The speed changes must not change what the CLI prints: a list of made-up projects (odd repos on purpose: an
# underscore, capitals in the host, a host that is not supported, no repo, a rebase merge without a PR number)
# read with a fake gh must equal tests/fixtures/perf/list.golden.json, which was made by the code before the changes.
# No network, no account. Run: bash tests/perf-tests.sh   (BLESS=1 writes the golden file from the code in this tree)
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
w="$(mktemp -d)"; trap 'rm -rf "$w"' EXIT
mkdir -p "$w/dd/providers" "$w/cfg" "$w/bin"
cp deploys "$w/dd/deploys"; cp -R lib "$w/dd/lib"
cat > "$w/dd/providers/fake.sh" <<'PROV'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":true,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() {
  jq -n '[
    {name:"a-plain",   repo:"acme/app",                     ref:"main", lastSha:"aaaa"},
    {name:"b-under",   repo:"acme/my_app",                  ref:"main", lastSha:"aaaa"},
    {name:"c-same",    repo:"acme/app",                     ref:"main", lastSha:"bbbb"},
    {name:"d-bare",    repo:"acme/rebased",                 ref:"main", lastSha:"aaaa"},
    {name:"e-bitb",    repo:"gitea.example.test/acme/app",       ref:"main", lastSha:"aaaa"},
    {name:"f-caps",    repo:"https://GitHub.com/acme/app.git", ref:"main", lastSha:"aaaa"},
    {name:"g-norepo",  repo:null,                           ref:null,   lastSha:null},
    {name:"h-noref",   repo:"acme/app",                     ref:null,   lastSha:"aaaa"},
    {name:"i-ssh",     repo:"git@github.com:acme/app.git",  ref:"main", lastSha:"aaaa"}
  ] | map(. + {id:.name, auto:true, deployable:true, paused:false, lastAt:1700000000, lastState:"ready", fetchError:null, phase:"ready"})';
}
PROV
echo '{"enabled":["fake"]}' > "$w/cfg/providers.json"
cat > "$w/bin/gh" <<'GH'
#!/bin/bash
case "$*" in
  *rate_limit*) echo '{"remaining":4000,"limit":5000,"reset":0}' ;;
  *"/commits/main"*) echo '{"sha":"bbbb","commit":{"message":"head bbbb (#12)\nbody","committer":{"date":"2026-01-02T00:00:00Z"}}}' ;;
  *"/commits/rb"*"/pulls"*) echo '[{"number":13}]' ;;
  *"compare/aaaa...main"*)
    if [[ "$*" == *rebased* ]]; then
      echo '{"ahead_by":2,"status":"ahead","commits":[{"sha":"rb1","commit":{"message":"rebased change","committer":{"date":"2026-01-01T00:00:00Z"}}},
        {"sha":"bbbb","commit":{"message":"head bbbb (#12)","committer":{"date":"2026-01-02T00:00:00Z"}}}]}'
    else
      echo '{"ahead_by":2,"status":"ahead","commits":[{"sha":"c1","commit":{"message":"fix: one (#11)","committer":{"date":"2026-01-01T00:00:00Z"}}},
        {"sha":"bbbb","commit":{"message":"head bbbb (#12)","committer":{"date":"2026-01-02T00:00:00Z"}}}]}'
    fi ;;
  *"pulls?state=open"*) echo '[{"draft":true,"user":{"type":"User"}},{"draft":false,"user":{"type":"Bot"}}]' ;;
  *) exit 1 ;;
esac
GH
sed -i.bak 's#\*"/commits/rb"\*"/pulls"\*#*"/commits/rb1/pulls"*#' "$w/bin/gh"
chmod +x "$w/bin/gh"
golden=tests/fixtures/perf/list.golden.json
got="$(PATH="$w/bin:$PATH" DEPLOYS_CONFIG="$w/cfg" DEPLOYS_DIR="$w/dd" HOME="$w" "$w/dd/deploys" fake json 2>"$w/err" | jq -S .)"
[ -n "$got" ] || { fail "list is printed" "$(head -3 "$w/err")"; echo "$fails failed"; exit 1; }
if [ -n "${BLESS:-}" ]; then printf '%s\n' "$got" > "$golden"; echo "wrote $golden"; exit 0; fi
if [ "$got" = "$(cat "$golden")" ]; then ok "fake json is the same as before the speed changes"
else fail "fake json is the same as before" "$(diff <(echo "$got") "$golden" | head -10)"; fi
n="$(printf '%s' "$got" | jq length)"; [ "$n" = 9 ] && ok "all 9 projects are in the list" || fail "all projects listed" "$n"
[ "$(printf '%s' "$got" | jq -r '.[] | select(.name=="e-bitb") | .noRepo')" = "the git host of gitea.example.test/acme/app is not supported" ] \
  && ok "an unsupported host is named" || fail "an unsupported host is named" "see the golden file"
# The PRs of rebased commits are asked four at a time: that gh call has the time limit of every other one.
mkdir -p "$w/bin3"; sed 's#echo .\[{"number":13}\]. ;;#sleep 30 ;;#' "$w/bin/gh" > "$w/bin3/gh"; chmod +x "$w/bin3/gh"
t0=$SECONDS; n="$(PATH="$w/bin3:$PATH" DEPLOYS_CLI_TIMEOUT=2 DEPLOYS_CONFIG="$w/cfg" DEPLOYS_DIR="$w/dd" HOME="$w" "$w/dd/deploys" fake json 2>"$w/err3" | jq length)"; dt=$((SECONDS - t0))
grep -q 'sleep 30' "$w/bin3/gh" && [ "$n" = 9 ] && [ "$dt" -lt 20 ] && ok "a PR lookup that hangs ends at the time limit (${dt}s)" || fail "a hanging PR lookup is limited" "$n projects after ${dt}s: $(head -3 "$w/err3")"
# nonblank on a big list must be linear: "${x//[[:space:]]/}" took 20 s for 80 KB in bash 3.2 and hung `deploys changed` with 200 projects.
nb="$(awk '/^nonblank\(\)/' deploys)"; eval "$nb"
big="$(jq -n '[range(3000) | {a:"x", b:"y", c:[1,2,3]}]')"
t0=$SECONDS; nonblank "$big"; rcb=$?; dt=$((SECONDS - t0))
[ "$rcb" = 0 ] && [ "$dt" -le 2 ] && ok "nonblank on a ${#big}-byte list is quick (${dt}s)" || fail "nonblank is quick" "rc=$rcb after ${dt}s"
nonblank "$(printf ' \n\t ')" && fail "nonblank: whitespace only is blank" "said not blank" || ok "nonblank: whitespace only is blank"
nonblank "" && fail "nonblank: empty is blank" "said not blank" || ok "nonblank: empty is blank"
# The branch heads with ETags (lib/ghcache.sh): a gh that sends headers with -i and answers 304 to a known ETag.
# The list must still equal the golden file, on the first read (200) and on the second (304, from the kept answer).
mkdir -p "$w/bin2"
cat > "$w/bin2/gh" <<GH
#!/bin/bash
case "\$*" in
  *-i*"If-None-Match: W/\"e1\""*"/commits/main"*) echo "\$*" >> "$w/gh304"; printf 'HTTP/2.0 304 Not Modified\r\nEtag: W/"e1"\r\n\r\n'; echo "gh: HTTP 304" >&2; exit 1 ;;
  *-i*"/commits/main"*) printf 'HTTP/2.0 200 OK\r\nX-Other: 1\r\nEtag: W/"e1"\r\n\r\n'; exec "$w/bin/gh" "\$@" ;;
  *) exec "$w/bin/gh" "\$@" ;;
esac
GH
chmod +x "$w/bin2/gh"
for round in first second; do
  got2="$(PATH="$w/bin2:$PATH" DEPLOYS_CONFIG="$w/cfg2" DEPLOYS_DIR="$w/dd" HOME="$w" "$w/dd/deploys" fake json 2>"$w/err2" | jq -S .)"
  [ "$got2" = "$(cat "$golden")" ] && ok "etag, $round read: the list is the same" || fail "etag, $round read: same list" "$(diff <(echo "$got2") "$golden" | head -6; head -3 "$w/err2")"
done
[ -s "$w/gh304" ] && ok "etag: the second read asks with If-None-Match" || fail "etag: If-None-Match is sent" "no 304"
grep -q 'HTTP 304' "$w/err2" && fail "etag: a 304 is no error on stderr" "$(head -2 "$w/err2")" || ok "etag: a 304 is no error on stderr"
ls "$w/cfg2/etag"/*.cache >/dev/null 2>&1 && ok "etag: kept under the config folder" || fail "etag: kept" "$(ls "$w/cfg2")"
# A batch of answers is merged with one jq; a broken answer (or a head without a date) leaves only itself out.
eval "$(grep -E '^(json_esc(_v)?\(\)|HEAD_JQ=)' deploys | sed 's/; par_fn.*$//')"
eval "$(awk '/^git_merge\(\)/,/^}/' deploys)"
mkdir -p "$w/m"
printf '{"k":"%s","a":{"sha":"s1","commit":{"message":"one\\ntwo","committer":{"date":"2026-01-02T00:00:00Z"}}}}\n' "$(json_esc 'acme/a@fe"at')" > "$w/m/1.json"
printf '{"k":"acme/b@main","a":{"sha":"s2"' > "$w/m/2.json"
printf '{"k":"acme/c@main","a":{"sha":"s3","commit":{"message":"m","committer":{"date":null}}}}\n' > "$w/m/3.json"
printf '{"key":"acme/d@main","value":{"error":"GitHub did not answer"}}\n' > "$w/m/4.json"
mg="$(git_merge "$w/m" "$HEAD_JQ" | jq -c .)"
[ "$mg" = '{"acme/a@fe\"at":{"at":1767312000,"msg":"one","sha":"s1"},"acme/d@main":{"error":"GitHub did not answer"}}' ] \
  && ok "git_merge: one by one after a broken answer; a quote in the key" || fail "git_merge" "$mg"
[ "$(git_merge "$w/none" "$HEAD_JQ" | jq -c .)" = '{}' ] && ok "git_merge: no answers is {}" || fail "git_merge: no answers" "not {}"
[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "all ok"
