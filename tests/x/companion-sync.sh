#!/bin/bash
# deploys companion-sync (lib/x-companion-sync.sh): main PRs without a companion PR or a section, with a made-up gh.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case "$*" in
  *"-R acme/app "*) cat <<'J'
[{"number":1,"title":"Has companion","body":"","url":"https://example.test/acme/app/pull/1","state":"OPEN","headRefName":"a"},
 {"number":2,"title":"Has section","body":"text\n\n## Comp\nnothing needed","url":"https://example.test/acme/app/pull/2","state":"OPEN","headRefName":"b"},
 {"number":3,"title":"Same branch","body":"","url":"https://example.test/acme/app/pull/3","state":"MERGED","headRefName":"same-branch"},
 {"number":4,"title":"Nothing","body":"no mention","url":"https://example.test/acme/app/pull/4","state":"OPEN","headRefName":"d"},
 {"number":5,"title":"Closed","body":"","url":"https://example.test/acme/app/pull/5","state":"CLOSED","headRefName":"e"}]
J
  ;;
  *"-R acme/comp "*) cat <<'J'
[{"number":90,"title":"Port of acme/app#1","body":"","url":"c90","state":"OPEN","headRefName":"x"},
 {"number":92,"title":"Port of acme/app#40","body":"","url":"c92","state":"OPEN","headRefName":"y"},
 {"number":91,"title":"Other","body":"","url":"c91","state":"OPEN","headRefName":"same-branch"}]
J
  ;;
  *) exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
run() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c 'a=("$@"); set --; . ./deploys 2>/dev/null; set +e; json="${a[0]}"; x_companion_sync_main "${a[@]:1}"' _ "$@"; }
has "nothing configured" "$(run 0 2>&1)" "nothing configured"
o="$(run 1 2>/dev/null)"; expect "nothing configured, --json: no prose, not ok" "$?:$o" "1:"
printf '{"pairs":[{"main":"acme/app","companion":"acme/comp"}]}' > "$DEPLOYS_CONFIG/chroma-sync.json"
expect "old config file: only the PR without companion and section" "$(run 1 2>&1 | jq -c 'map([.repo, .number])')" '[["acme/app",4]]'
o="$(run 0 2>&1)"
has "text" "$o" "acme/app#4  Nothing  (open)"
has "reads only" "$o" "Nothing was changed"
printf '{"section":"Other","pairs":[{"main":"acme/app","companion":"acme/comp"}]}' > "$DEPLOYS_CONFIG/companion-sync.json"
expect "new file wins, another section name" "$(run 1 2>&1 | jq -c 'map(.number)')" '[2,4]'
printf '{"pairs":[{"main":"acme/app","companion":"acme/gone"}]}' > "$DEPLOYS_CONFIG/companion-sync.json"
o="$(run 0 2>&1)"; expect "unreadable repo: exit 1" "$?" "1"
case "$o" in *"Every pull request has"*) fail "unreadable repo: no all-clear" "$o" ;; *) ok "unreadable repo: no all-clear" ;; esac
o="$(run 1 2>/dev/null)"; expect "unreadable repo, --json: no empty list" "$o" ""
printf '{"pairs":[{"main":"bad name","companion":"acme/comp"}]}' > "$DEPLOYS_CONFIG/companion-sync.json"
has "bad repo name skipped" "$(run 0 2>&1)" "skipped a pair with a bad repo name"
printf 'nope' > "$DEPLOYS_CONFIG/companion-sync.json"
has "broken config is said" "$(run 0 2>&1)" "not valid JSON"
run 0 --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
has "more lists it" "$(cli more)" "companion-sync"
has "the old name still works" "$(cli chroma-sync --bogus 2>&1)" "Usage: deploys companion-sync"
exit "$fails"
