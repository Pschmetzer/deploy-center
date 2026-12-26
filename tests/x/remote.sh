#!/bin/bash
# deploys remote: signed commands from the iPhone, checked before anything runs (lib/x-remote.sh, docs/REMOTE.md).
# A stand-in for deploys (DEPLOYS_REMOTE_SELF) records its argv and stdin; made-up names only; keys are made here.
. "$(dirname "$0")/lib.sh"
now=1797606000
export TZ=UTC DEPLOYS_REMOTE_NOW="$now"
k="$tmp/k"; mkdir -p "$k"
openssl ecparam -name prime256v1 -genkey -noout -out "$k/priv.pem" 2>/dev/null
openssl ec -in "$k/priv.pem" -pubout -out "$k/pub.pem" 2>/dev/null
openssl ecparam -name prime256v1 -genkey -noout -out "$k/other.pem" 2>/dev/null
fake="$tmp/fake-deploys"; calls="$tmp/calls"
cat > "$fake" <<'F'
#!/bin/bash
printf '%s\n' "$*" >> "$CALLS"
[ "$1" = control ] && [ "$2" = send ] && { printf 'stdin:' >> "$CALLS"; cat >> "$CALLS"; echo >> "$CALLS"; }
[ "$1" = freeze ] && echo "${FAKE_FREEZE:-{\"closedNow\":false\}}"
if [ "$1" = secrets ]; then
  case "${FAKE_SECRETS:-0}" in
    1) echo '{"found":1,"hits":[],"partial":false,"notScanned":[]}'; exit 1 ;;
    3) echo '{"found":0,"hits":[],"partial":true,"notScanned":["package-lock.json"]}'; exit 3 ;;
    die) echo '{"error":{"code":"auth","message":"gh is not logged in"}}'; exit 1 ;;
  esac
  exit 0
fi
[ "$1" = boom ] && exit 7
echo "ran $1 ghp_abcdefghijklmnopqrstuvwxyz0123456789"
F
chmod +x "$fake"; export DEPLOYS_REMOTE_SELF="$fake" CALLS="$calls"
fp="$(cli remote fingerprint < "$k/pub.pem")"
has "fingerprint is hex in groups of four" "$fp" " "
expect "fingerprint is 64 hex characters" "$(printf '%s' "$fp" | tr -d ' ' | wc -c | tr -d ' ')" 64
# --- pairing needs the fingerprint the user confirmed ---
o="$(cli remote pair phone-a --name "Test phone" --fingerprint "0000" < "$k/pub.pem" 2>&1)"; has "pair refuses another fingerprint" "$o" "does not match"
expect "nothing paired yet" "$(cli remote devices --json)" "[]"
cli remote pair phone-a --name "Test phone" --fingerprint "$fp" < "$k/pub.pem" >/dev/null
expect "paired" "$(cli remote devices --json | jq -c '[.[] | [.id, .name, .seq]]')" '[["phone-a","Test phone",0]]'
# --- classes: read, session, ops on; live off ---
expect "default classes" "$(cli remote classes --json)" '{"read":true,"session":true,"ops":true,"live":false,"shell":false,"screen":false,"control":false,"mac":false,"power":false,"files":false,"panic":true}'
# mk <id> <seq> <verb> <args> [pin] [iat] [exp] [dev]: the envelope, signed with the phone's key
mk() {
  local c sg key="$k/priv.pem"
  c="$(jq -S -c -n --arg id "$1" --argjson seq "$2" --arg verb "$3" --argjson args "$4" --argjson pin "${5:-null}" --argjson iat "${6:-$now}" --argjson exp "${7:-$((now+240))}" --arg dev "${8:-phone-a}" \
    '{v:1, id:$id, dev:$dev, seq:$seq, iat:$iat, exp:$exp, verb:$verb, args:$args, pin:$pin}')"
  [ -z "${KEY:-}" ] || key="$KEY"
  sg="$(printf '%s' "$c" | openssl dgst -sha256 -sign "$key" | openssl base64 -A)"
  jq -c -n --arg c "$c" --arg s "$sg" '{c:$c, s:$s}'
}
run() { cli remote exec --json "$@"; }
st() { jq -r '.state + ":" + (.reason // "")'; }
: > "$calls"
o="$(mk id-000001 1 status '{}' | run)"
expect "a read verb runs" "$(st <<<"$o")" "done:"
expect "its argv is fixed" "$(jq -c .argv <<<"$o")" '["status","--json","--no-github"]'
expect "the stand-in was called with it" "$(cat "$calls")" "status --json --no-github"
case "$o" in *ghp_abcdef*) fail "tokens in the output are masked" "$o" ;; *) ok "tokens in the output are masked" ;; esac
# --- replay ---
expect "same seq again: replay" "$(mk id-000002 1 status '{}' | run | st)" "rejected:seq is not above the last one of this device (replay)"
expect "lower seq: replay" "$(mk id-000003 0 status '{}' | run | st)" "rejected:seq is not above the last one of this device (replay)"
# --- signature, device, time ---
expect "another key: bad signature" "$(KEY="$k/other.pem" mk id-000004 2 status '{}' | run | st)" "rejected:the signature does not fit"
expect "unknown device" "$(mk id-000005 2 status '{}' null $now $((now+60)) phone-z | run | st)" "rejected:unknown device"
expect "expired" "$(mk id-000006 2 status '{}' null $((now-600)) $((now-300)) | run | st)" "rejected:the command has expired"
expect "exp more than 5 minutes after iat" "$(mk id-000007 2 status '{}' null $now $((now+400)) | run | st)" "rejected:exp is more than 5 minutes after iat"
expect "iat far in the future" "$(mk id-000008 2 status '{}' null $((now+500)) $((now+600)) | run | st)" "rejected:iat is in the future"
expect "not an envelope" "$(echo '{"x":1}' | run | st)" "rejected:not an envelope {c, s}"
env="$(mk id-000009 2 status '{}')"; tampered="$(jq -c '.c |= sub("status"; "jobs  ")' <<<"$env")"
expect "a changed command no longer fits its signature" "$(run <<<"$tampered" | st)" "rejected:the signature does not fit"
# --- verbs and arguments ---
expect "unknown verb" "$(mk id-000010 2 'rm -rf' '{}' | run | st)" "rejected:unknown verb"
expect "speed set deploy on is no verb" "$(mk id-000011 3 speed.set-deploy '{}' | run | st)" "rejected:unknown verb"
expect "autoship on is no verb" "$(mk id-000012 4 autoship.on '{}' | run | st)" "rejected:unknown verb"
expect "an extra argument is refused" "$(mk id-000013 5 session.show '{"session":"abc123","x":"y"}' | run | st)" "rejected:the arguments do not fit the verb"
expect "an argument starting with a dash is refused" "$(mk id-000014 6 session.show '{"session":"--yes"}' | run | st)" "rejected:argument session has no valid value"
expect "a shell character is refused" "$(mk id-000015 7 session.show '{"session":"a;b"}' | run | st)" "rejected:argument session has no valid value"
: > "$calls"
o="$(mk id-000016 8 session.send '{"session":"abc123","text":"Bitte weiter, schöne Grüße"}' | run)"
expect "session.send runs" "$(st <<<"$o")" "done:"
expect "the text goes over stdin, not in argv" "$(cat "$calls")" "control send abc123 --stdin
stdin:Bitte weiter, schöne Grüße"
: > "$calls"; mk id-000017 9 session.stop '{"session":"abc123"}' | run >/dev/null
has "session.stop asks to stop" "$(cat "$calls")" "control send abc123 --stop --stdin"
# --- classes off ---
cli remote classes set ops off >/dev/null
expect "ops off: refused" "$(mk id-000018 10 prs.run '{}' | run | st)" "rejected:the class ops is switched off on this Mac"
cli remote classes set ops on >/dev/null
: > "$calls"; expect "ops on: prs.run" "$(mk id-000019 11 prs.run '{}' | run | st)" "done:"; expect "prs.run argv" "$(cat "$calls")" "prs run --yes"
expect "jobs.set refuses a deploy job" "$(mk id-000020 12 jobs.set '{"name":"autoship","state":"on"}' | run | st)" "rejected:argument name has no valid value"
expect "jobs.set takes autofix" "$(mk id-000021 13 jobs.set '{"name":"autofix","state":"off"}' | run | st)" "done:"
# --- live ---
dep='{"project":"atlas","sha":"abcdef1234"}'; pin='{"project":"atlas","sha":"abcdef1234"}'
expect "live is off by default" "$(mk id-000022 14 deploy "$dep" "$pin" | run | st)" "rejected:the class live is switched off on this Mac"
cli remote classes set live on >/dev/null
expect "live without a pin" "$(mk id-000023 15 deploy "$dep" | run | st)" "rejected:the pin (project and sha) does not match the command"
expect "live with another sha in the pin" "$(mk id-000024 16 deploy "$dep" '{"project":"atlas","sha":"1111111"}' | run | st)" "rejected:the pin (project and sha) does not match the command"
FAKE_FREEZE='{"closedNow":true}' expect "live in a closed window" "$(FAKE_FREEZE='{"closedNow":true}' mk id-000025 17 deploy "$dep" "$pin" | FAKE_FREEZE='{"closedNow":true}' run | st)" "rejected:the deploy window is closed now"
expect "live with a secret in the waiting lines" "$(mk id-000026 18 deploy "$dep" "$pin" | FAKE_SECRETS=1 run | st)" "rejected:the waiting lines of atlas look like a secret"
: > "$calls"
o="$(mk id-000027 19 deploy "$dep" "$pin" | run)"
expect "live with a matching pin runs" "$(st <<<"$o")" "done:"
expect "deploy argv" "$(jq -c .argv <<<"$o")" '["deploy","atlas","--sha","abcdef1234","--yes"]'
expect "rollback pin carries the id" "$(mk id-000028 20 rollback '{"project":"atlas","id":"dpl123"}' '{"project":"atlas","sha":"dpl123"}' | run | jq -r .argv | jq -c .)" '["rollback","atlas","dpl123","--yes"]'
# --- dry run changes nothing ---
before="$(cli remote devices --json | jq -c '.[0].seq')"; : > "$calls"
expect "dry run: checks, runs nothing" "$(mk id-000029 21 status '{}' | run --dry-run | st)" "dry-run:"
expect "dry run: nothing was called" "$(cat "$calls")" ""
expect "dry run: the sequence number stays" "$(cli remote devices --json | jq -c '.[0].seq')" "$before"
expect "the same command then runs for real" "$(mk id-000029 21 status '{}' | run | st)" "done:"
# --- failing command, id replay by journal, journal ---
expect "the id was used" "$(mk id-000029 22 status '{}' | run | st)" "rejected:this id was seen before (replay)"
has "the journal says what happened" "$(cli remote journal --last 50)" "session.send  done"
expect "no key or text in the journal" "$(grep -c 'schöne' "$DEPLOYS_CONFIG/remote/journal.jsonl")" "0"
cli remote unpair phone-a >/dev/null
expect "an unpaired phone is unknown" "$(mk id-000030 23 status '{}' | run | st)" "rejected:unknown device"
expect "verbs list never has the forbidden ones" "$(cli remote verbs --json | jq -r '[.[].verb] | map(select(test("autoship|set-deploy|readonly"))) | length')" "0"
expect "live is class live" "$(cli remote verbs --json | jq -r '[.[] | select(.verb == "deploy") | .class] | .[0]')" "live"
# --- troubleshooting verbs (package 5) ---
cli remote pair phone-a --name "Test phone" --fingerprint "$fp" < "$k/pub.pem" >/dev/null
: > "$calls"
o="$(mk id-000101 $((now+1)) why '{"project":"atlas"}' | run)"
expect "why runs with its project" "$(jq -c .argv <<<"$o")" '["why","atlas","--json"]'
expect "logs takes a fixed number of lines" "$(mk id-000102 $((now+2)) logs '{"project":"atlas","lines":"100"}' | run | jq -c .argv)" '["logs","atlas","100"]'
expect "logs refuses another number" "$(mk id-000103 $((now+3)) logs '{"project":"atlas","lines":"99999"}' | run | st)" "rejected:argument lines has no valid value"
expect "control.abort is ops and goes with --yes" "$(mk id-000104 $((now+4)) control.abort '{"session":"abc123"}' | run | jq -c .argv)" '["control","abort","abc123","--yes"]'
expect "feed.refresh" "$(mk id-000105 $((now+5)) feed.refresh '{}' | run | jq -c .argv)" '["phone-feed","--refresh-all","--json"]'
o="$(mk id-000106 $((now+6)) diagnose '{}' | run)"
expect "diagnose collects the reads in one answer" "$(st <<<"$o")" "done:"
has "diagnose holds the doctor" "$(jq -r .output <<<"$o")" "== deploys doctor"
has "diagnose holds the channel journal" "$(jq -r .output <<<"$o")" "== deploys remote journal --last 30 --json"
case "$o" in *ghp_abcdef*) fail "diagnose is masked" "$o" ;; *) ok "diagnose is masked" ;; esac
cli remote classes set read off >/dev/null
expect "read off: the diagnostic bundle is refused too" "$(mk id-000107 $((now+7)) diagnose '{}' | run | st)" "rejected:the class read is switched off on this Mac"
cli remote classes set read on >/dev/null
cli remote unpair phone-a >/dev/null
# --- class shell (package 8): off, switched on on purpose, a time limit, a journal that names the command ---
cli remote pair phone-a --name "Test phone" --fingerprint "$fp" < "$k/pub.pem" >/dev/null
sh_cmd() { jq -c -n --arg c "$1" '{command: $c}'; }
expect "shell is off by default" "$(mk id-000201 $((now+11)) shell.run "$(sh_cmd 'echo hi')" | run | st)" "rejected:the class shell is switched off on this Mac"
o="$(cli remote classes set shell on 2>&1)"; has "shell on needs --yes" "$o" "--yes"
cli remote classes set shell on --yes >/dev/null
expect "shell runs the command" "$(mk id-000202 $((now+12)) shell.run "$(sh_cmd 'echo hello; echo "$HOME" >/dev/null')" | run | jq -r '.state + ":" + .output')" "done:hello"
expect "a failing command says its exit code" "$(mk id-000203 $((now+13)) shell.run "$(sh_cmd 'echo bad; exit 3')" | run | st)" "failed:exit 3"
expect "a command that turns on autoship is refused" "$(mk id-000204 $((now+14)) shell.run "$(sh_cmd 'deploys autoship on')" | run | st)" "rejected:a command that turns on automatic deploys is never sent over this channel"
expect "speed set deploy on is refused too" "$(mk id-000205 $((now+15)) shell.run "$(sh_cmd 'deploys speed set deploy on')" | run | st)" "rejected:a command that turns on automatic deploys is never sent over this channel"
expect "an empty command is refused" "$(mk id-000206 $((now+16)) shell.run "$(sh_cmd '')" | run | st)" "rejected:argument command has no valid value"
o="$(mk id-000207 $((now+17)) shell.run "$(sh_cmd 'echo token ghp_abcdefghijklmnopqrstuvwxyz0123456789')" | run)"
case "$o" in *ghp_abcdef*) fail "shell output is masked" "$o" ;; *) ok "shell output is masked" ;; esac
start=$SECONDS; o="$(DEPLOYS_REMOTE_SHELL_TIMEOUT=1 mk id-000208 $((now+18)) shell.run "$(sh_cmd 'sleep 20; echo late')" | DEPLOYS_REMOTE_SHELL_TIMEOUT=1 run)"
expect "a command over the time limit is ended" "$([ $((SECONDS - start)) -lt 12 ] && echo quick)" "quick"
has "the journal names a shell command" "$(cli remote journal --last 50)" "shell.run: echo hello"
cli remote classes set shell off >/dev/null
expect "shell off again: refused" "$(mk id-000209 $((now+19)) shell.run "$(sh_cmd 'echo hi')" | run | st)" "rejected:the class shell is switched off on this Mac"
cli remote unpair phone-a >/dev/null
# --- the Mac itself: apps, volume, power (classes mac and power, off until switched on) ---
cli remote pair phone-a --name "Test phone" --fingerprint "$fp" < "$k/pub.pem" >/dev/null
expect "mac is off by default" "$(mk id-000901 $((now+20)) app.open '{"app":"Notes"}' | run | st)" "rejected:the class mac is switched off on this Mac"
expect "power is off by default" "$(mk id-000902 $((now+21)) mac.lock '{}' | run | st)" "rejected:the class power is switched off on this Mac"
cli remote classes set mac on >/dev/null; cli remote classes set power on >/dev/null
expect "app.open takes a name with a space" "$(mk id-000903 $((now+22)) app.open '{"app":"Google Chrome"}' | run --dry-run | jq -c .argv)" '["mac","open","Google Chrome"]'
expect "an app name holds no quote" "$(mk id-000904 $((now+23)) app.quit '{"app":"x\"; rm"}' | run | st)" "rejected:argument app has no valid value"
expect "an app name does not start with a dash" "$(mk id-000905 $((now+24)) app.front '{"app":"-a"}' | run | st)" "rejected:argument app has no valid value"
expect "volume is 0 to 100" "$(mk id-000906 $((now+25)) volume.set '{"level":"101"}' | run | st)" "rejected:argument level has no valid value"
expect "volume.set" "$(mk id-000907 $((now+26)) volume.set '{"level":"40"}' | run --dry-run | jq -c .argv)" '["mac","volume","40"]'
expect "mac.restart goes with --yes" "$(mk id-000908 $((now+27)) mac.restart '{}' | run --dry-run | jq -c .argv)" '["mac","restart","--yes"]'
o="$(DEPLOYS_MAC_DRY=1 cli mac restart --yes)"; has "mac restart (dry) runs one fixed command" "$o" "would run: osascript"
has "mac restart needs --yes" "$(DEPLOYS_MAC_DRY=1 cli mac restart 2>&1)" "needs --yes"
# awake: only ever our own caffeinate. The stand-in carries its name, as ps shows it: the file
# name of what was run (Linux takes no `exec -a` there), so it goes through a link to sleep that is named like it.
mkdir -p "$tmp/awake/bin"; ln -sf "$(command -v sleep)" "$tmp/awake/bin/caffeinate"
printf '#!/bin/bash\nexec "%s" 30\n' "$tmp/awake/bin/caffeinate" > "$tmp/awake/caffeinate"; chmod +x "$tmp/awake/caffeinate"
awake() { PATH="$tmp/awake:$PATH" cli mac awake "$@"; }
# pmset is a stand-in too: this Mac's own app may be keeping it awake while the tests run.
printf '#!/bin/bash\ncat "%s" 2>/dev/null\n' "$tmp/assertions" > "$tmp/awake/pmset"; chmod +x "$tmp/awake/pmset"
echo '   pid 1(Deploy Center): PreventUserIdleSystemSleep named: "Deploy Center keeps this Mac awake"' > "$tmp/assertions"
expect "awake status: the app's own session counts" "$(awake status)" "on (Deploy Center app)"
has "awake off says the app follows" "$(awake off)" "within 30 seconds"
expect "awake off leaves the note the app reads" "$([ -f "$DEPLOYS_CONFIG/mac-awake-off" ] && echo yes)" "yes"
: > "$tmp/assertions"
sleep 30 & other=$!; mkdir -p "$DEPLOYS_CONFIG"; echo "$other" > "$DEPLOYS_CONFIG/mac-awake.pid"
expect "awake status: another program with that number is not us" "$(awake status)" "off"
awake off >/dev/null; expect "awake off leaves it running" "$(kill -0 "$other" 2>/dev/null && echo runs)" "runs"
kill "$other"; wait "$other" 2>/dev/null
awake on >/dev/null; sleep 1; first="$(cat "$DEPLOYS_CONFIG/mac-awake.pid")"; expect "awake on" "$(awake status)" "on"
awake on >/dev/null; sleep 1; expect "a second on ends the first caffeinate" "$(pid_alive "$first" && echo runs)" ""
second="$(cat "$DEPLOYS_CONFIG/mac-awake.pid")"; awake off >/dev/null; sleep 1
expect "awake off ends it" "$(pid_alive "$second" && echo runs)" ""
has "mac refuses an app name with a shell character" "$(DEPLOYS_MAC_DRY=1 cli mac open 'a;b' 2>&1)" "letters, digits"
# --- clipboard, files, screenshot, system, shortcuts, panic ---
cli remote classes set files on >/dev/null; cli remote classes set screen on >/dev/null
sh="$tmp/shared"; mkdir -p "$sh"; printf 'hello' > "$sh/a.txt"; ln -s /etc/hosts "$sh/link.txt"; head -c 20000 /dev/zero > "$sh/big.bin"
cli mac folders add docs "$sh" >/dev/null
expect "fileget reads a shared file as base64" "$(DEPLOYS_MAC_DRY=1 cli mac fileget docs/a.txt)" "aGVsbG8="
has "fileget refuses a big file" "$(cli mac fileget docs/big.bin 2>&1)" "over 12 KB"
has "fileget refuses a link" "$(cli mac fileget docs/link.txt 2>&1)" "not in a shared folder"
has "fileget refuses a path outside" "$(cli mac fileget docs/../x 2>&1)" "not in a shared folder"
has "fileget refuses an unknown folder" "$(cli mac fileget other/a.txt 2>&1)" "not in a shared folder"
printf 'aGk=' | cli mac fileput docs/new.txt >/dev/null; expect "fileput writes a new file" "$(cat "$sh/new.txt")" "hi"
has "fileput never overwrites" "$(printf 'aGk=' | cli mac fileput docs/a.txt 2>&1)" "exists already"
ln -s "$tmp/outside.txt" "$sh/dead.txt"
has "fileput refuses a link that points nowhere" "$(printf 'aGk=' | cli mac fileput docs/dead.txt 2>&1)" "not in a shared folder"
expect "and writes nothing outside the folder" "$([ -e "$tmp/outside.txt" ] && echo written)" ""
expect "file.get through the channel" "$(mk id-000921 $((now+40)) file.get '{"path":"docs/a.txt"}' | run --dry-run | jq -c .argv)" '["mac","fileget","docs/a.txt"]'
expect "file.put refuses a path with .." "$(mk id-000922 $((now+41)) file.put '{"path":"docs/../x","data":"aGk="}' | run | st)" "rejected:argument path has no valid value"
expect "video.export through the channel" "$(mk id-000931 $((now+42)) video.export '{"cut":"0123456789abcdef"}' | run --dry-run | jq -c .argv)" '["remote","video","0123456789abcdef"]'
expect "talk.open through the channel" "$(mk id-000933 $((now+42)) talk.open '{"key":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="}' | run --dry-run | jq -c .argv)" '["remote","talk","open"]'
expect "talk.open takes a public key only" "$(mk id-000934 $((now+42)) talk.open '{"key":"$(id)"}' | run --dry-run | st)" "rejected:argument key has no valid value"
expect "video.export takes an id, never a path" "$(mk id-000932 $((now+42)) video.export '{"cut":"/tmp/a.json"}' | run | st)" "rejected:argument cut has no valid value"
has "a video export outside a command is refused" "$(cli remote video 0123456789abcdef 2>&1)" "from the iPhone"
expect "files is off again" "$(cli remote classes set files off --json | jq -r .files)" "false"
expect "no shortcut is allowed at first" "$(cli mac shortcut-list)" ""
cli mac shortcuts add "Say Hi" >/dev/null
has "a shortcut on the list runs" "$(DEPLOYS_MAC_DRY=1 cli mac shortcut-run "Say Hi")" "shortcuts run Say Hi"
has "a shortcut off the list is refused" "$(cli mac shortcut-run Other 2>&1)" "not on the list"
expect "clip.set reaches stdin of the Mac action" "$(mk id-000923 $((now+43)) clip.set '{"text":"x"}' | run --dry-run | jq -c .argv)" '["mac","clip","set"]'
expect "proc.kill refuses a low pid" "$(mk id-000924 $((now+44)) proc.kill '{"pid":"1"}' | run | st)" "rejected:argument pid has no valid value"
expect "screenshot is class screen" "$(cli remote verbs --json | jq -r '[.[] | select(.verb == "screenshot") | .class] | .[0]')" "screen"
expect "panic needs no other class" "$(mk id-000925 $((now+45)) panic '{}' | run --dry-run | jq -c .argv)" '["mac","panic","--yes"]'
# Where the Mac's tools are missing (Linux), stand-ins answer in their format.
stats="$tmp/stats"; mkdir -p "$stats"
if ! command -v vm_stat >/dev/null 2>&1; then
  printf '#!/bin/sh\necho "CPU usage: 3.0%% user, 2.0%% sys, 95.0%% idle"\n' > "$stats/top"
  printf '#!/bin/sh\ncase "$2" in hw.memsize) echo 17179869184 ;; hw.pagesize) echo 16384 ;; vm.swapusage) echo "total = 0.00M" ;; esac\n' > "$stats/sysctl"
  printf '#!/bin/sh\necho "Pages active: 1000."\n' > "$stats/vm_stat"
  printf '#!/bin/sh\necho "  101  1.5 2048 /usr/bin/thing"\n' > "$stats/ps"
  printf '#!/bin/sh\necho "Now drawing from AC Power"\n' > "$stats/pmset"
  chmod +x "$stats"/*
fi
has "sys.stats has the fields" "$(PATH="$stats:$PATH" cli mac stats | jq -r 'keys | join(",")')" "cpuPercent"
expect "session.stopall is one fixed command" "$(mk id-000926 $((now+46)) session.stopall '{}' | run --dry-run | jq -c .argv)" '["mac","stopall"]'
expect "wolinfo is JSON" "$(DEPLOYS_MAC_DRY=1 cli mac wolinfo | jq -r .mac)" "aa:bb:cc:dd:ee:ff"
cli remote classes set screen off >/dev/null
cli remote classes set mac off >/dev/null; cli remote classes set power off >/dev/null
# a planned deploy is listed and taken back from the phone: fixed commands, the real deploy-at, nothing starts
printf '[{"at":4000000000,"platform":"vercel","name":"shop","sha":null,"grace":1800}]' > "$DEPLOYS_CONFIG/deploy-at.json"
keep_self="${DEPLOYS_REMOTE_SELF:-}"; export DEPLOYS_REMOTE_SELF="$PWD/deploys"
has "deploy-at.list shows the plan" "$(mk id-000941 $((now+47)) deploy-at.list '{}' | run | jq -r .output)" "vercel:shop"
o="$(mk id-000942 $((now+48)) deploy-at.cancel '{"project":"vercel:shop"}' | run)"
expect "deploy-at.cancel takes it back" "$(st <<<"$o")$(jq length "$DEPLOYS_CONFIG/deploy-at.json")" "done:0"
expect "deploy-at.cancel of nothing planned fails" "$(mk id-000943 $((now+49)) deploy-at.cancel '{"project":"shop"}' | run | jq -r .state)" "failed"
export DEPLOYS_REMOTE_SELF="$keep_self"
# --- the contract with the iPhone: the same fixtures ios/test.sh checks ---
expect "the verbs are those of the phone (ios/Tests/fixtures/remote-verbs-v1.json)" "$(cli remote verbs --json | jq -S -c .)" "$(jq -S -c . ios/Tests/fixtures/remote-verbs-v1.json)"
jq -r .publicKeyPEM ios/Tests/fixtures/remote-v1.json > "$k/fx.pem"
expect "the fingerprint is the phone's" "$(cli remote fingerprint < "$k/fx.pem")" "$(jq -r .fingerprint ios/Tests/fixtures/remote-v1.json)"
cli remote pair phone-a --name "Test phone" --fingerprint "$(jq -r .fingerprint ios/Tests/fixtures/remote-v1.json)" < "$k/fx.pem" >/dev/null
for i in 0 1; do
  e="$(jq -c --argjson i "$i" '.commands[$i] | {c: .canonical, s: .signature}' ios/Tests/fixtures/remote-v1.json)"
  expect "test vector $i: the phone's bytes and signature pass" "$(printf '%s' "$e" | cli remote exec --json --dry-run | jq -r .state)" "dry-run"
done
cli remote unpair phone-a >/dev/null

# --- class screen (package 7): off by default; the verb only leaves a 60-second request, nothing listens from here ---
cli remote pair phone-a --name "Test phone" --fingerprint "$fp" < "$k/pub.pem" >/dev/null
# screen.open becomes `deploys remote screen grant`: the real one here (it only writes a request file), not the stand-in
export DEPLOYS_REMOTE_SELF="$PWD/deploys"
expect "screen is off by default" "$(mk id-000301 $((now+30)) screen.open '{}' | run | st)" "rejected:the class screen is switched off on this Mac"
o="$(cli remote classes set control on 2>&1)"; has "control needs the screen on first" "$o" "screen on first"
cli remote classes set screen on >/dev/null
o="$(mk id-000302 $((now+31)) screen.open '{}' | run)"
expect "screen.open is accepted" "$(st <<<"$o")" "done:"
expect "screen.open becomes the fixed grant" "$(jq -c .argv <<<"$o")" '["remote","screen","grant"]'
expect "the request names the phone, 60 s, no control" "$(cli remote screen status | jq -c '[.dev, .exp - .at, .control]')" '["phone-a",60,false]'
cli remote classes set control on >/dev/null
mk id-000303 $((now+32)) screen.open '{}' | run >/dev/null
expect "control is part of the request when switched on" "$(cli remote screen status | jq -r .control)" "true"
o="$(DEPLOYS_REMOTE_DEV=phone-a cli remote screen note "opened for phone-a" 2>&1)"; has "the Mac app can write a journal line" "$o" "ok"
has "the journal holds the screen line" "$(cli remote journal --last 50)" "screen: opened for phone-a"
mk id-000304 $((now+33)) screen.close '{}' | run >/dev/null
expect "screen.close removes the request" "$(cli remote screen status)" "{}"
cli remote classes set screen off >/dev/null
expect "screen off again: refused" "$(mk id-000305 $((now+34)) screen.open '{}' | run | st)" "rejected:the class screen is switched off on this Mac"
o="$(cli remote screen grant 2>&1)"; has "grant outside a command is refused" "$o" "opened from the iPhone"
cli remote classes set control off >/dev/null
export DEPLOYS_REMOTE_SELF="$fake"
# --- class shell, the check and the run (audit 12/2026): resolved like the shell, output cut while read, the process group ended ---
cli remote devices --json | jq -e 'map(.id) | index("phone-a")' >/dev/null || cli remote pair phone-a --name "Test phone" --fingerprint "$fp" < "$k/pub.pem" >/dev/null
cli remote classes set shell on --yes >/dev/null
# the line is resolved like the shell before the check: quotes, backslashes, $'…', case and blanks do not hide autoship
i=1000
for c in "deploys auto''ship on" 'deploys "auto"ship on' 'deploys auto\ship on' "deploys \$'auto'ship on" 'deploys AUTOSHIP on' 'deploys "speed set"   deploy on'; do
  i=$((i+1)); expect "refused: $c" "$(mk "id-sh$i" $((now+i)) shell.run "$(sh_cmd "$c")" | run | st)" "rejected:a command that turns on automatic deploys is never sent over this channel"
done
for c in 'a=auto; deploys ${a}ship on' 'b=ship; deploys auto$b on' 'deploys $(printf %s auto ship) on' 'echo ZGVwbG95cw== | base64 -d | sh' 'eval "x"' '$(echo deploys) status' 'echo x | bash' "bash -c 'x'" '. ./x' "printf '\\x64eploys'" 'deploy{s,} status' '/usr/local/bin/deplo* status' 'echo `id`'; do
  i=$((i+1)); expect "refused: $c" "$(mk "id-sh$i" $((now+i)) shell.run "$(sh_cmd "$c")" | run | jq -r .state)" "rejected"
done
for c in 'git rev-parse --short HEAD' 'echo $HOME' 'ls -la | head -3' "awk '{print \$1}' /dev/null" "printf '%s\\n' a b"; do
  i=$((i+1)); expect "allowed: $c" "$(mk "id-sh$i" $((now+i)) shell.run "$(sh_cmd "$c")" | run | jq -r 'if .state == "rejected" then .reason else "ran" end')" "ran"
done
# output is cut while it is read (yes would fill the disk), and that is not a failure
i=$((i+1)); o="$(mk "id-sh$i" $((now+i)) shell.run "$(sh_cmd 'yes')" | run)"
expect "yes: output cut while read" "$(jq -r '.state' <<<"$o"):$(jq -r '.output' <<<"$o" | grep -c 'output cut at 8000')" "done:1"
# the time limit ends the whole process group: no sleep is left behind, and what was written before is kept
i=$((i+1)); start=$SECONDS
o="$(DEPLOYS_REMOTE_SHELL_TIMEOUT=1 mk "id-sh$i" $((now+i)) shell.run "$(sh_cmd 'echo first; sleep 47 & sleep 48; echo late')" | DEPLOYS_REMOTE_SHELL_TIMEOUT=1 run)"
expect "time limit: quick, output kept, said so" "$([ $((SECONDS - start)) -lt 12 ] && echo quick):$(jq -r .output <<<"$o" | head -1):$(jq -r .output <<<"$o" | grep -c 'ended after 1 seconds')" "quick:first:1"
sleep 0.3; expect "time limit: no child left running" "$(pgrep -f 'sleep 4[78]' >/dev/null && echo left || echo none)" "none"
cli remote classes set shell off >/dev/null
missing=""; for v in $(cli remote verbs --json | jq -r '.[].verb'); do grep -q "\"$v\":" ios/App/RemoteCommandsView.swift || missing="$missing $v"; done
expect "every verb has its words in the phone's list" "$missing" ""
# a deploy that is refused names the real reason: not scanned and an error are not a finding
cli remote classes set live on >/dev/null
expect "live with a file GitHub did not send" "$(mk id-sec003 $((now+9001)) deploy "$dep" "$pin" | FAKE_SECRETS=3 run | st)" "rejected:1 file(s) of the waiting changes of atlas were not checked for secrets (GitHub sent no patch): deploy from the Mac"
expect "live when the check itself fails" "$(mk id-secdie $((now+9002)) deploy "$dep" "$pin" | FAKE_SECRETS=die run | st)" "rejected:the waiting lines of atlas could not be checked for secrets: gh is not logged in"
exit "$fails"
