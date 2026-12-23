#!/bin/bash
# deploys codex mark, note, set, stats, night and the scan's checks on Codex' answer (lib/x-codexfindings.sh, x-codexwork.sh).
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 FAKE_DIR="$tmp" DEPLOYS_CODEX="$tmp/codex"
g() { git -c init.defaultBranch=main -c core.hooksPath=/dev/null -c user.name=t -c user.email=t@example.invalid "$@"; }
mkdir -p "$tmp/roots" "$tmp/bin"; g init -q --bare "$tmp/origin.git"; g clone -q "$tmp/origin.git" "$tmp/roots/app" 2>/dev/null
mkdir -p "$tmp/roots/app/gen"; echo a > "$tmp/roots/app/x.py"; echo b > "$tmp/roots/app/gen/y.py"
g -C "$tmp/roots/app" add .; g -C "$tmp/roots/app" commit -qm "first commit"; g -C "$tmp/roots/app" push -q origin HEAD:main 2>/dev/null
printf '{"roots":["%s"]}' "$tmp/roots" > "$DEPLOYS_CONFIG/repos.json"
cat > "$tmp/codex" <<'SH'
#!/bin/bash
printf '%s\n' "$*" > "$FAKE_DIR/args"; cat > "$FAKE_DIR/prompt"
while [ $# -gt 0 ]; do [ "$1" != --output-last-message ] || out="$2"; shift; done
printf 'tokens used\n1,234\n' >&2; cp "$FAKE_DIR/answer" "$out"
SH
# The path is written in: Claude gets a cleaned environment.
cat > "$tmp/bin/claude" <<SH
#!/bin/bash
cat > "$tmp/claude-in"; jq -nc --arg r "\$(cat "$tmp/claude-says")" '{type:"result",is_error:false,result:\$r}'
SH
chmod +x "$tmp/codex" "$tmp/bin/claude"; export PATH="$tmp/bin:$PATH"
f() { jq -nc --arg s "$1" --arg p "$2" --argjson l "$3" --arg t "$4" '{severity:$s, file:$p, line:$l, title:$t, detail:"d", category:"crash", confidence:"high"}'; }
answer() { printf '%s\n' "$@" | jq -s '{findings: ., resolved: []}' > "$tmp/answer"; }
push() { echo "$RANDOM" >> "$tmp/roots/app/x.py"; g -C "$tmp/roots/app" commit -qam more; g -C "$tmp/roots/app" push -q origin HEAD:main 2>/dev/null; }
titles() { cli codex open --json | jq -c '[.repos[].findings[].title]'; }
id() { cli codex open --json | jq -r --arg t "$1" '.repos[].findings[] | select(.title == $t) | .id'; }

cli codex set skip gen >/dev/null; cli codex set model test-model --repo app >/dev/null; cli codex set secondOpinion on >/dev/null
echo 'Sure: [{"n":0,"real":false,"why":"cannot happen"}]' > "$tmp/claude-says"
answer "$(f high x.py 1 "null cart crash")" "$(f low gen/y.py 1 generated)" "$(f high nowhere.py 1 invented)" "$(f low x.py 1 "null cart crashes again")"
o="$(cli codex --json)"
expect "a left-out folder and a file that is not there: dropped" "$(jq -c '.repos[0] | [.dropped, .tokens]' <<<"$o")" '[2,1234]'
has "the model of the repo" "$(cat "$tmp/args")" "--model test-model"
expect "the same place in other words is one finding" "$(titles | jq length)" "1"
expect "second opinion: Claude doubts the high one" "$(jq -c '.repos[0].findings[0] | [.confirmed, .opinion]' <<<"$o")" '[false,"cannot happen"]'

push; answer "$(f high x.py 2 "wrong total")"; cli codex >/dev/null 2>&1
has "Codex is told what is open" "$(cat "$tmp/prompt")" "null cart crash"
a="$(id "wrong total")"; expect "an id of 14 digits" "$(printf '%s' "$a" | grep -cE '^[0-9]{14}$')" "1"
cli codex note "$a" "prices are in cents" >/dev/null; expect "a note stays with the finding" "$(cli codex open --json | jq -r '.repos[0].findings[] | select(.note) | .note')" "prices are in cents"
cli codex mark "$a" accepted --why "known" >/dev/null; case "$(titles)" in *"wrong total"*) fail "accepted: gone" "still there" ;; *) ok "accepted: gone" ;; esac
expect "and listed as settled, by you" "$(cli overview --no-prs --json | jq -c '.repos[0].codex.settled[0] | [.result, .by, .reason]')" '["accepted","you","known"]'
cli codex mark "$a" open >/dev/null; has "taken back: open again" "$(titles)" "wrong total"
expect "the note is still there" "$(cli codex open --json | jq '[.repos[0].findings[] | select(.note)] | length')" "1"
cli codex mark "$a" later 2099-01-01 >/dev/null; expect "later: not open, not settled" "$(cli overview --no-prs --json | jq -c '.repos[0].codex | [(.later | length), (.settled | length)]')" "[1,0]"
cli codex mark "$a" later 2020-01-01 >/dev/null; has "the day has come: open again" "$(titles)" "wrong total"
cli codex mark 12 accepted >/dev/null 2>&1; expect "an unknown id: an error" "$?" "1"

push; jq -n --arg i "$a" '{findings: [], resolved: [$i]}' > "$tmp/answer"; cli codex mark "$a" open >/dev/null; cli codex >/dev/null 2>&1
case "$(titles)" in *"wrong total"*) fail "resolved by the scan: gone" "still there" ;; *) ok "resolved by the scan: gone" ;; esac
expect "blame names the commit" "$(cli codex blame "$(id "null cart crash")" --json 2>/dev/null | jq -r .summary)$(cli codex blame "$(id "null cart crash")" | grep -c "first commit")" "first commit1"
expect "stats: two found, one settled" "$(cli codex stats --json | jq -c '[.total, .days[-1].open, .tokens]')" '[3,2,3702]'
echo "It stops working when the cart is empty." > "$tmp/claude-says"
has "explain: Claude's words" "$(cli codex explain "$(id "null cart crash")")" "cart is empty"
has "an issue text that sends nothing" "$(cli codex issue "$(id "null cart crash")")" "# null cart crash"
has "the code around it" "$(cli codex code "$(id "null cart crash")" --json | jq -r '.lines[0].text')" "a"
cli codex set effort huge >/dev/null 2>&1; expect "a wrong value: usage" "$?" "2"

# Four repos, two at a time: everyone is read and saved.
for n in b c d; do g clone -q "$tmp/origin.git" "$tmp/roots/$n" 2>/dev/null; done; answer
cli codex set parallel 2 >/dev/null; expect "several repos at once: all saved" "$(cli codex --full --json | jq -c '[.repos[].status] | [length, (unique | length)]')$(jq length "$DEPLOYS_CONFIG/codex-state.json")" "[4,1]4"
exit "$fails"
