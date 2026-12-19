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
[ "$1" = secrets ] && exit "${FAKE_SECRETS:-0}"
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
expect "default classes" "$(cli remote classes --json)" '{"read":true,"session":true,"ops":true,"live":false}'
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
missing=""; for v in $(cli remote verbs --json | jq -r '.[].verb'); do grep -q "\"$v\":" ios/App/RemoteCommandsView.swift || missing="$missing $v"; done
expect "every verb has its words in the phone's list" "$missing" ""
exit "$fails"
