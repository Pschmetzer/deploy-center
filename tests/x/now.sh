#!/bin/bash
# deploys now, changed --why, --only-green-risk and the waiting list (lib/x-now.sh), named daily deploys
# (lib/schedule.sh) and notes --format (lib/notes.sh).
. "$(dirname "$0")/lib.sh"
fake_launchctl
lib() { DEPLOYS_LIB=1 bash -c 'SELF="$PWD/deploys"; . ./deploys; '"$1"; }

rows='[{"name":"shop","pendingCommits":2,"risk":{"level":"green"},"headSha":"aaa","latestSha":null},
 {"name":"api","pendingCommits":1,"risk":{"level":"red"},"platform":"vercel","latestState":"ERROR","headSha":"bbb","latestSha":"bbb"},
 {"name":"web","pendingCommits":1,"risk":null,"phase":"building"}]'
out="$(ROWS="$rows" lib 'changed_why <<<"$ROWS"')"
expect "why: click, failed build, running build" "$(jq -c '[.[].why.code]' <<<"$out")" '["click","failed","building"]'
expect "why: observer first" "$(ROWS="$rows" DEPLOYS_CONFIG="$tmp/obs" lib 'touch "$CONFIG_DIR/readonly"; changed_why <<<"$ROWS"' | jq -r '.[0].why.code')" observer
out="$(ROWS="$rows" lib 'list="$ROWS"; failskip="[]"; only_green; echo "$list" | jq -c "[.[].name]"; echo "$failskip" | jq -c "[.[] | [.name, .action]]"')"
expect "only green: kept and left out" "$out" "$(printf '["shop"]\n[["api","would-skip"],["web","would-skip"]]')"
ROWS="$rows" lib 'waiting_remember <<<"$ROWS"'
expect "waiting list for completion" "$(cut -f1 "$DEPLOYS_CONFIG/waiting" | paste -sd ' ' -)" "shop api web"
ROWS='[{"name":"other","pendingCommits":1}]' DEPLOYS_ONLY=other lib 'waiting_remember <<<"$ROWS"'
expect "a read of one project leaves the waiting list alone" "$(cut -f1 "$DEPLOYS_CONFIG/waiting" | paste -sd ' ' -)" "shop api web"
has "zsh completion offers what waits" "$(cli completion zsh)" "commits waiting"
plan='{"projects":[{"platform":"vercel","name":"api","action":"would-skip","reason":"its last build failed and its commit is not known","usd":null}],"total":{"builds":0,"usd":0,"unpriced":0},"window":{},"method":""}'
out="$(P="$plan" lib 'load_savings; plan_print <<<"$P"')"
has "plan names how to ship what is left out" "$out" "To ship api: deploys logs api"

d='{"commits":[{"msg":"feat: a <b> thing","pr":2},{"msg":"fix(ui): button"},{"msg":"bump x","bot":true}]}'
expect "notes: html groups and escapes" "$(D="$d" lib 'notes_format html shop <<<"$D"' | grep -cE '<h3>(Features|Fixes|Dependency updates)</h3>|<li>a &lt;b&gt; thing \(#2\)</li>')" 4
has "notes: slack" "$(D="$d" lib 'notes_format slack shop <<<"$D"')" "• button"

cli schedule daily 03:00 --name night --only shop >/dev/null
expect "named daily: its own job" "$(grep -c '<string>app.deploycenter.daily.night</string>' "$tmp/agents/app.deploycenter.daily.night.plist")" 1
cli schedule daily 09:00 >/dev/null
expect "the unnamed daily keeps the named one" "$(jq -c '[.daily.at, .named.night.at]' "$DEPLOYS_CONFIG/schedule.json")" '["09:00","03:00"]'
expect "status --json names it" "$(cli schedule status --json | jq -c '.named.night.args')" '["--only","shop"]'
cli schedule off --name night >/dev/null
expect "off --name: only that one" "$(ls "$tmp/agents" | paste -sd ' ' -) $(jq -c .named "$DEPLOYS_CONFIG/schedule.json")" "app.deploycenter.daily.plist null"
cli schedule daily 03:00 --name night >/dev/null; cli schedule off >/dev/null
expect "off: all of them" "$(ls "$tmp/agents" | wc -l | tr -d ' ')" 0

out="$(cli now --json 2>/dev/null)"
expect "now --json" "$(jq -c '[.waiting.projects, .failing.projects, .speed]' <<<"$out")" '[0,0,{"on":false,"deploy":false}]'
shared='[{"name":"web","repo":"Acme/Shop","ref":"main","pendingCommits":3},{"name":"api","repo":"https://github.com/acme/shop.git","ref":null,"pendingCommits":2},
 {"name":"next","repo":"acme/shop","ref":"develop","pendingCommits":4},{"name":"img","pendingCommits":1},{"name":"job","pendingCommits":1}]'
out="$(ROWS="$shared" lib 'changed_json() { printf "%s\n" "$ROWS"; }; json=1; x_now_main' 2>/dev/null)"
expect "now: one repo and branch counts its commits once" "$(jq -c '[.waiting.projects, .waiting.commits]' <<<"$out")" '[5,9]'

# A read that failed is not "nothing to do": unknown failing, and the doctor next.
out="$(ROWS='[]' lib 'changed_json() { echo "[]"; }; x_now_main' 2>/dev/null)"
expect "now: failing unreadable is not 0" "$(grep -E '^(Failing|Next)' <<<"$out" | paste -sd '|' -)" "Failing: unknown (deploys doctor)|Next:    deploys doctor"
out="$(lib 'changed_json() { return 1; }; failing() { :; }; x_now_main' 2>/dev/null)"
expect "now: nothing read says so" "$(grep -c 'not everything could be read' <<<"$out") $(grep -c 'nothing to do' <<<"$out")" "1 0"

# deploy --ref: the branch's newest commit, and the hook hears where it goes.
inst="$tmp/inst"; mkdir -p "$inst" "$tmp/gh" "$DEPLOYS_CONFIG/hooks.d"; cp -R deploys lib providers VERSION "$inst/"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"fake-host","noun":"project","defaultOn":false,"keyEnv":["X_KEY"],"keychain":"deploy-center-x","caps":{"off":false,"sha":true,"cancel":false,"rollback":false,"logs":false,"preview":true}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '[{"name":"fake-shop","id":"s1","repo":"acme/shop","deployable":true}]\n'; }
fake_has() { case "$1" in fake-shop) echo s1;; *) return 1;; esac; }
fake_deploy_json() { echo "deploy $* ref=${DEPLOYS_REF:-}" >> "$FAKE_CALLS"; printf '{"id":"d1","state":"building"}\n'; }
P
printf '#!/bin/bash\ncase "$2" in repos/acme/shop/commits/my-branch) printf "%%040d\\n" 0 ;; *) exit 1 ;; esac\n' > "$tmp/gh/gh"; chmod +x "$tmp/gh/gh"
printf '#!/bin/bash\necho "target=$DEPLOYS_TARGET" >> "$FAKE_CALLS"\n' > "$DEPLOYS_CONFIG/hooks.d/pre-deploy"; chmod +x "$DEPLOYS_CONFIG/hooks.d/pre-deploy"
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
export FAKE_CALLS="$tmp/calls"; : > "$FAKE_CALLS"
PATH="$tmp/gh:$PATH" bash "$inst/deploys" deploy fake-shop --ref my-branch --preview >/dev/null 2>&1; expect "--ref: exit 0" "$?" 0
expect "--ref: the branch head, its name, and a preview target" "$(cat "$FAKE_CALLS")" "$(printf 'target=preview\ndeploy s1 --preview --sha %040d ref=my-branch' 0)"
: > "$FAKE_CALLS"; PATH="$tmp/gh:$PATH" bash "$inst/deploys" deploy fake-shop --ref nope >/dev/null 2>&1; expect "--ref: unknown branch starts nothing" "$? $(wc -l < "$FAKE_CALLS" | tr -d ' ')" "1 0"
exit "$fails"
