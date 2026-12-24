#!/bin/bash
# deploys speed (lib/x-speed.sh): the settings and the job. The rounds themselves run against a stand-in GitHub in
# tests/prs-tests.sh ("speed mode"). A stand-in launchctl, no real job.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/lc" "$tmp/agents"; printf '#!/bin/bash\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
export PATH="$tmp/lc:$PATH" DEPLOYS_LAUNCH_DIR="$tmp/agents" DEPLOYS_SPEED_CPUS=6 DEPLOYS_SPEED_LOAD=1
c() { bash ./deploys "$@" 2>&1; }
p="$tmp/agents/app.deploycenter.speed.plist"
expect "off by default" "$(c speed status --json | jq -c '[.on, .auto.enabled, .auto.threshold, .deploy, .autofix, .workers, .scheduled]')" '[false,false,50,false,true,6,false]'
has "status text" "$(c speed)" "speed mode: off"
c speed on >/dev/null
expect "on: the job every 300 s, at once" "$(grep -c '<integer>300</integer>.*' "$p")$(grep -c 'RunAtLoad' "$p")" "11"
has "on: a note when merging is off in deploys prs" "$(c speed on)" "resolving and merging are off"
c speed off >/dev/null
expect "off: no job" "$([ -f "$p" ] && echo there || echo gone)" "gone"
c speed auto on >/dev/null
expect "auto on: the job stays for the checks" "$([ -f "$p" ] && echo there || echo gone)" "there"
c speed set threshold 120 >/dev/null; expect "set threshold" "$(c speed status --json | jq .auto.threshold)" "120"
c speed set threshold 0 >/dev/null; expect "threshold 0 is refused" "$?" "2"
c speed set deploy off >/dev/null; c speed set autofix off >/dev/null
expect "set deploy|autofix off" "$(c speed status --json | jq -c '[.deploy, .autofix]')" '[false,false]'
c speed set workers 2 >/dev/null; expect "set workers" "$(c speed status --json | jq .workers)" "2"
c speed set workers 0 >/dev/null; expect "workers 0: one per core" "$(c speed status --json | jq .workers)" "6"
c speed auto off >/dev/null
expect "auto off: the job is gone" "$([ -f "$p" ] && echo there || echo gone)" "gone"
c speed fast >/dev/null; expect "unknown word: usage" "$?" "2"
expect "log --json without a journal is empty" "$(c speed log --json --day 2000-01-01)" ""
expect "log --json is JSON lines" "$(c speed log --json -n 1 | jq -r 'has("kind")')" "true"
expect "tick while off does nothing" "$(c speed tick --once)" "speed: off"
expect "jobs lists it" "$(c jobs --json | jq -c '.[] | select(.name == "speed") | [.enabled, .deploys]')" '[false,true]'
# after a merge, autofix runs without a routine on the local engine, not on the cloud one
printf '#!/bin/bash\necho "$*" >> "%s"\n' "$tmp/self.calls" > "$tmp/self.sh"
# a round writes its reason before anything follows it
after() { : > "$tmp/self.calls"; ( export DEPLOYS_AUTOFIX_ENGINE="$1"; DEPLOYS_LIB=1 . ./deploys; SELF="$tmp/self.sh"
    speed_conf() { echo '{"deploy":false,"autofix":true}'; }; speed_put '.reason = "on by hand"'; speed_after 0 ) >/dev/null 2>&1; cat "$tmp/self.calls"; }
expect "local engine, no routine: autofix runs" "$(after local)" "autofix"
expect "cloud engine, no routine: no autofix" "$(after cloud)" ""
: > "$tmp/self.calls"; ( DEPLOYS_AUTOFIX_ENGINE=local; DEPLOYS_LIB=1 . ./deploys; SELF="$tmp/self.sh"; speed_put '.reason = "off"'; speed_after 0 ) >/dev/null 2>&1
expect "switched off during the round: nothing follows it" "$(cat "$tmp/self.calls")" ""
# deploy on: the count comes from the --json records of deploy-changed, not from its text
cat > "$tmp/dc.sh" <<'DC'
#!/bin/bash
case "$*" in *"deploy-changed --yes --skip-failed --json"*) echo '[{"platform":"zfake","name":"shop","action":"started","reason":null,"url":"https://shop.example"},{"platform":"zfake","name":"blog","action":"skipped","reason":"failed at this commit"},{"platform":"zfake","name":"bare","action":"started"}]'; echo "3 started (text that must not count)" >&2 ;; esac
DC
out="$( ( DEPLOYS_LIB=1 . ./deploys; SELF="$tmp/dc.sh"; speed_conf() { echo '{"deploy":true,"autofix":false}'; }; speed_put '.reason = "on by hand" | .tally = null'; speed_after 100; speed_state | jq -r '.tally.deploys' ) 2>/dev/null)"
expect "deploy on: two started, counted from the JSON" "$(tail -n 1 <<<"$out")" "2"
has "deploy on: each record is a line" "$out" "[deploy] zfake/blog skipped: failed at this commit"
# Collecting the workers' state: more than an argument holds (the drafts marked ready are never dropped).
mkdir -p "$tmp/collect"; jq -nc '{events: [], readied: ([range(40000) | {key: "acme/web#\(.)", value: 1800000000}] | from_entries)}' > "$tmp/collect/acme__web.json"
rm -f "$DEPLOYS_CONFIG/prs-state.json"; ( DEPLOYS_LIB=1 . ./deploys; speed_collect "$tmp/collect" ) >/dev/null 2>&1
expect "collect: a large worker state is kept" "$(jq '.readied | length' "$DEPLOYS_CONFIG/prs-state.json" 2>/dev/null)" "40000"
echo; [ "$fails" = 0 ] && echo "speed tests: all ok" || { echo "speed tests: $fails failed"; exit 1; }
