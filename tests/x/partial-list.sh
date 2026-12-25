#!/bin/bash
# A list that was only partly read, filtered or cut short is never "nothing", "never" or "all live".
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst" "$tmp/bin"; cp -R deploys lib providers VERSION "$inst/"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() {
  [ -z "${FAKE_DOWN:-}" ] || { echo "Error: HTTP 500" >&2; return 1; }
  echo '[{"name":"shop","id":"shop","deployable":true,"phase":null,"fetchError":null,"headAt":1000,"lastAt":null,"repo":null},
    {"name":"api","id":"api","deployable":true,"phase":null,"fetchError":"the deploys could not be read","lastAt":null,"repo":null}]'
}
fake_has() { return 1; }
P
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
for a; do case "$a" in repos/*/compare/*) printf '{"total_commits":400,"commits":[{"sha":"abcdef0123","html_url":"u","author":{"type":"Bot","login":"dependabot[bot]"},"commit":{"message":"Bump","author":{"name":"d"},"committer":{"date":"2026-11-01T00:00:00Z"}}}],"files":[]}'; exit 0 ;; esac; done
[ "$1 $2" = "pr list" ] && { echo '[]'; exit 0; }
exit 1
G
for t in curl security; do printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/$t"; done; chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" NO_COLOR=1
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
c() { bash "$inst/deploys" "$@" 2>"$tmp/err"; }

out="$(c idle)"; rc=$?
has "idle: the read project is listed" "$out" "shop"
case "$out" in *api*) fail "idle: an unread project is not 'never'" "$out" ;; esac
expect "idle: exit 0 as documented" "$rc" "0"
has "idle: the unread one is named" "$(cat "$tmp/err")" "fake:api"

out="$(FAKE_DOWN=1 c fake list)"; rc=$?
expect "list that failed: exit 1" "$rc" "1"
case "$out" in *"No projects."*) fail "list that failed: not 'No projects.'" "$out" ;; esac

out="$(c changed --since 1h)"
case "$out" in *"every project is on its newest"*) fail "filtered: no all-live" "$out" ;; esac
has "filtered: says what was filtered" "$out" "matches these filters"

j="$(c details acme/shop abcdef0 main)"
expect "a cut comparison is not only bots" "$(jq -c '[.commitsPartial, .onlyBots]' <<<"$j")" '[true,false]'
exit "$fails"
