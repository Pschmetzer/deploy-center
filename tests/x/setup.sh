#!/bin/bash
# deploys setup (lib/x-setup.sh): the first-run checklist from a stand-in deploys; reads only.
. "$(dirname "$0")/lib.sh"
set +e
# a stand-in for the calls setup makes (doctor, list --auto, guard status, schedule status), steered by files
cat > "$tmp/self" <<'S'
#!/bin/bash
d="$STATE"
case "$1 ${2:-}" in
  "doctor ") cat "$d/doctor" ;;
  "list --auto") cat "$d/auto" ;;
  "guard status") cat "$d/guard" ;;
  "schedule status") cat "$d/schedule" ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac
S
chmod +x "$tmp/self"; export STATE="$tmp/state"; mkdir -p "$STATE"
echo '{"jq":true,"githubCli":false,"githubLoggedIn":false,"vercelLoggedIn":false,"renderKey":false,"providers":{}}' > "$STATE/doctor"
echo '[]' > "$STATE/auto"; echo '{"enabled":false}' > "$STATE/guard"; echo '{"scheduled":false,"every":{"scheduled":false}}' > "$STATE/schedule"
run() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; shift; json="$1"; shift; x_setup_main "$@"' _ "$tmp/self" "$@" 2>&1; }
j="$(run 1)"
expect "a fresh Mac: the states" "$(jq -c '[.steps[] | .state]' <<<"$j")" '["todo","todo","unknown","todo","todo","optional","optional"]'
expect "the next step is the tools" "$(jq -r .next <<<"$j")" "tools"
expect "with the command" "$(jq -r '.steps[0].next' <<<"$j")" "brew install gh && gh auth login"
expect "no command carries words" "$(jq '[.steps[].next // empty | select(test("\\(|<"))] | length' <<<"$j")" "0"
expect "a platform: the command alone" "$(jq -r '.steps[1].next' <<<"$j")" "vercel login"
o="$(run 0)"
has "text: the first line" "$o" "✗ 1. Tools: the GitHub CLI is missing"
has "text: the next" "$o" "Next: brew install gh && gh auth login"
has "text: optional steps marked" "$o" "○ 6. A deploy window"
# connected, two projects still on auto-deploy
echo '{"jq":true,"githubCli":true,"githubLoggedIn":true,"vercelLoggedIn":true,"renderKey":false,"providers":{"netlify":{"keyOk":true}}}' > "$STATE/doctor"
echo '[{"name":"a","platform":"vercel"},{"name":"b","platform":"Render"}]' > "$STATE/auto"
j="$(run 1)"
expect "platforms named" "$(jq -r '.steps[1].says' <<<"$j")" "connected: Vercel, netlify"
expect "auto-deploy: two still on" "$(jq -r '.steps[2] | [.state, .says] | join("|")' <<<"$j")" "todo|2 project(s) still build on every push"
expect "auto-deploy: one command per platform" "$(jq -r '.steps[2].next' <<<"$j")" "deploys render autodeploy-off --all && deploys vercel autodeploy-off --all"
expect "connected: no command carries words" "$(jq '[.steps[].next // empty | select(test("\\(|<"))] | length' <<<"$j")" "0"
expect "--offline leaves auto-deploy out" "$(run 1 --offline | jq -r '.steps[2].state')" "unknown"
# everything set up
expect "a first deploy: the command alone" "$(jq -r '.steps[4].next' <<<"$j")" "deploys deploy-changed"
echo '[]' > "$STATE/auto"; echo '{"enabled":true}' > "$STATE/guard"; echo '{"scheduled":true}' > "$STATE/schedule"
echo '{"deny":[]}' > "$DEPLOYS_CONFIG/window.json"
echo '{"at":"2026-12-01T10:00:00Z","platform":"Vercel","name":"web","result":"live"}' > "$DEPLOYS_JOURNAL"
j="$(run 1)"
expect "all done" "$(jq -c '[.done, .todo, .next]' <<<"$j")" "[7,0,null]"
has "text: everything set up" "$(run 0)" "Everything needed is set up."
echo '{"at":"2026-12-01T10:00:00Z","platform":"cli","name":"disk","result":"live"}' > "$DEPLOYS_JOURNAL"
expect "disk upkeep is no first deploy" "$(run 1 | jq -r '.steps[4].state')" "todo"
echo '{"at":"2026-12-01T10:00:00Z","platform":"vercel","name":"web","result":"other","detail":"Started from the terminal"}' > "$DEPLOYS_JOURNAL"
expect "a start from the terminal is one" "$(run 1 | jq -r '.steps[4].state')" "done"
o="$(run 0 --bogus)"; has "an unknown option: usage" "$o" "Usage: deploys setup"
has "the real command answers" "$(cli setup --offline)" "Setting up Deploy Center:"
has "more lists it" "$(cli more)" "setup"
exit "$fails"
