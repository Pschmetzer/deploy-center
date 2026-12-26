#!/bin/bash
# Tests for `deploys dispatch` (lib/x-dispatch.sh): backlogs become one queue, items done on main or in an open pull
# request are left out, Mac work stays local, the rest goes to the cloud in bundles. Local git repos, a stand-in gh,
# routine and claude; no network, no real account. Run: tests/dispatch-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'pkill -f "$tmp/bin/claude" 2>/dev/null; rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_NOTIFY=0 DEPLOYS_JOURNAL="$tmp/journal.jsonl"
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/remotes/acme" "$tmp/code"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
D="$PWD/deploys"

# acme/shop: a web repo with an idea list; acme/mac: a Swift package with one in docs/.
mk() {  # mk <name> <file> <content>
  git init -q --bare -b main "$tmp/remotes/acme/$1.git"
  git init -q -b main "$tmp/seed-$1"; mkdir -p "$(dirname "$tmp/seed-$1/$2")"; printf '%s\n' "$3" > "$tmp/seed-$1/$2"
  git -C "$tmp/seed-$1" add -A; git -C "$tmp/seed-$1" commit -qm init
  git -C "$tmp/seed-$1" push -q "$tmp/remotes/acme/$1.git" main
  git clone -q "$tmp/remotes/acme/$1.git" "$tmp/code/$1"
  git -C "$tmp/code/$1" remote set-url origin "https://github.com/acme/$1.git"
  git -C "$tmp/code/$1" config "url.$tmp/remotes/acme/.insteadOf" "https://github.com/acme/"
}
mk shop IDEEN.md "# Ideen
- [Bug|S] Checkout button keeps spinning after a failed payment. Status: offen
- [UX|S] Show the cart total in the header. Status: PR
- [ ] Add a sitemap for the product pages
- [x] Dark mode for the footer
- ~~Old idea that was dropped~~
- [Feature|M] Export orders as CSV for the accountant
- [Feature|S] Local postgres seed script for the demo data
- short"
mk mac docs/BACKLOG.md "1. SwiftUI settings window remembers its size
2. Update the README install steps for the command line tool"
touch "$tmp/code/mac/Package.swift"; git -C "$tmp/code/mac" add -A; git -C "$tmp/code/mac" commit -qm swift
git -C "$tmp/code/mac" push -q origin main
git -C "$tmp/code/mac" fetch -q origin
printf '{"repos":["%s","%s"]}' "$tmp/code/shop" "$tmp/code/mac" > "$DEPLOYS_CONFIG/dispatch.json"

# GitHub: one open pull request in acme/shop (renamed to acme/store) works on the CSV export; one from a stranger's fork names the sitemap
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
[ ! -f "$tmp/gh-down" ] || { echo "HTTP 403: rate limit" >&2; exit 1; }
case "\$*" in
  *"repos/acme/shop/pulls"*) printf '%s' '[{"title":"Orders export","head":{"ref":"claude/csv","repo":{"full_name":"acme/store"}},"base":{"repo":{"full_name":"acme/store"}},"body":"Export orders as CSV for the accountant, with dates"},
    {"title":"Add a sitemap for the product pages","head":{"ref":"patch-1","repo":{"full_name":"mallory/shop"}},"base":{"repo":{"full_name":"acme/store"}},"body":null}]' ;;
  *) exit 0 ;;
esac
SH
cat > "$tmp/bin/claude" <<SH
#!/bin/bash
# Two sessions start at once: each writes its own file and moves it into place, so their lines never mix.
printf '%s\n' "\$@" > "$tmp/args.\$\$"; mv "$tmp/args.\$\$" "$tmp/claude-args"; env | sed 's/=.*//' > "$tmp/env.\$\$"; mv "$tmp/env.\$\$" "$tmp/claude-env"
pwd > "$tmp/claude-cwd"; printf '%s' "\$2" > "$tmp/claude-prompt"; sleep 30
SH
cat > "$tmp/fire" <<SH
#!/bin/bash
echo "\$1" >> "$tmp/fire.log"; cat "\$2" > "$tmp/fire-\$(wc -l < "$tmp/fire.log" | tr -d ' ').txt"
code=200; [ -f "$tmp/fire-429-\$1" ] && code=429
[ -f "$tmp/fire-401-\$1" ] && code=401
[ ! -f "$tmp/fire-code" ] || code="\$(cat "$tmp/fire-code")"
n="\$(wc -l < "$tmp/fire.log" | tr -d ' ')"
printf '%s\t{"claude_code_session_url":"https://claude.ai/code/session_x%s"}' "\$code" "\$n"
SH
chmod +x "$tmp/bin/"* "$tmp/fire"
export PATH="$tmp/bin:$PATH" DEPLOYS_DISPATCH_FIRE="$tmp/fire" DEPLOYS_DISPATCH_CLAUDE="$tmp/bin/claude"
export DEPLOYS_TASKS_TOKEN=tok DEPLOYS_TASKS_ACCOUNT=acct-one-0001
printf '{"accounts":{"acct-one-0001":{"label":"one","sonnet":"trig_aaaa1111"},"acct-two-0002":{"label":"two","sonnet":"trig_bbbb2222"}}}' > "$DEPLOYS_CONFIG/tasks-routines"
green='{"level":"green","memoryTight":false,"reasons":[]}'; red='{"level":"red","memoryTight":true,"reasons":["load"]}'
export DEPLOYS_LOADGUARD_SNAPSHOT="$green"

# --- the queue ---
q="$("$D" dispatch list --json)"
txt() { jq -r --arg t "$1" '[.[] | select(.text | startswith($t)) | .status] | join(",")' <<<"$q"; }
expect "an open item is queued" "$(txt 'Checkout button')" queued
expect "Status: PR is done" "$(txt 'Show the cart')" ""
expect "a checkbox item is queued" "$(txt 'Add a sitemap')" queued
expect "[x] and struck items are done" "$(txt 'Dark mode')$(txt 'Old idea')" ""
expect "too short is no item" "$(txt 'short')" ""
expect "in an open pull request: left out" "$(txt 'Export orders')" pr
expect "a local database stays on this Mac" "$(jq -r '.[] | select(.text | startswith("Local postgres")) | .place' <<<"$q")" local
expect "web work goes to the cloud" "$(jq -r '.[] | select(.text | startswith("Checkout")) | .place' <<<"$q")" cloud
expect "SwiftUI in a Swift repo: local" "$(jq -r '.[] | select(.text | startswith("SwiftUI")) | .place' <<<"$q")" local
expect "README in a Swift repo: cloud" "$(jq -r '.[] | select(.text | startswith("Update the README")) | .place' <<<"$q")" cloud
expect "ids are stable" "$("$D" dispatch list --json | jq -r '.[0].id')" "$(jq -r '.[0].id' <<<"$q")"

# --- done on main: a commit with the marker ---
id="$(jq -r '.[] | select(.text | startswith("Add a sitemap")) | .id' <<<"$q")"
git -C "$tmp/seed-shop" commit -q --allow-empty -m "sitemap [dc-task:$id]"; git -C "$tmp/seed-shop" push -q "$tmp/remotes/acme/shop.git" main
expect "a commit on main with the marker: left out" "$("$D" dispatch list --json | jq -r --arg i "$id" '.[] | select(.id == $i) | .status')" main

# --- a tick needs --yes ---
"$D" dispatch tick >/dev/null 2>&1; expect "tick without --yes: exit 2" "$?" 2
j="$("$D" dispatch tick --dry-run --json)"
expect "dry run starts nothing" "$([ -e "$tmp/fire.log" ] && echo fired || echo none)" none
expect "dry run: one cloud bundle per repo, one local per repo" "$(jq -r '[.started[] | "\(.place):\(.dir | split("/") | last):\(.items | length)"] | sort | join(" ")' <<<"$j")" \
  "cloud:mac:1 cloud:shop:1 local:mac:1 local:shop:1"

# --- the real tick: red load guard: nothing local, the cloud goes on ---
export DEPLOYS_LOADGUARD_SNAPSHOT="$red"
j="$("$D" dispatch tick --yes --json)"
expect "red: only cloud bundles" "$(jq -r '[.started[] | .place] | unique | join(",")' <<<"$j")" cloud
expect "red: the reason is told" "$(jq -r '.localHeld | test("red")' <<<"$j")" true
expect "two bundles: the signed-in account first, the next one to the account with fewer out" "$(cat "$tmp/fire.log")" "$(printf 'trig_aaaa1111\ntrig_bbbb2222')"
expect "the prompt names the marker" "$(grep -c "^1\. \[dc-task:" "$tmp/fire-1.txt")" 1
[ -z "${DEBUG_DISPATCH:-}" ] || { cat "$DEPLOYS_CONFIG/dispatch-state.json"; echo; echo "$j"; }
expect "handed out: running now" "$("$D" dispatch list --json | jq -r '[.[] | select(.place == "cloud") | .status] | unique | join(",")')" "main,pr,running"
expect "nothing twice" "$("$D" dispatch tick --yes --json | jq '.started | length')" 0

# --- green: the local bundles start in a worktree ---
export DEPLOYS_LOADGUARD_SNAPSHOT="$green"
j="$(DATABASE_URL=postgres://fake ANTHROPIC_API_KEY=fake GH_TOKEN=fake SSH_AUTH_SOCK=/nowhere CLAUDE_CODE_OAUTH_TOKEN=fake JAVA_HOME=/nowhere "$D" dispatch tick --yes --json)"
expect "green: both local bundles" "$(jq -r '[.started[] | select(.result == "started") | .place] | join(",")' <<<"$j")" "local,local"
sleep 1
case "$(cat "$tmp/claude-cwd")" in "$DEPLOYS_CONFIG/dispatch/work/"*) ok "the session runs in its own worktree" ;; *) fail "the session runs in its own worktree" "$(cat "$tmp/claude-cwd")" ;; esac
expect "the session gets no MCP server of yours" "$(grep -cx -- --strict-mcp-config "$tmp/claude-args")" 1
expect "nor the secrets of the shell, but the CLI's login, toolchains and what push and pull request need" "$(grep -xE 'DATABASE_URL|ANTHROPIC_API_KEY|CLAUDE_CODE_OAUTH_TOKEN|GH_TOKEN|JAVA_HOME|SSH_AUTH_SOCK' "$tmp/claude-env" | sort | tr '\n' ' ')" "CLAUDE_CODE_OAUTH_TOKEN GH_TOKEN JAVA_HOME SSH_AUTH_SOCK "
case "$(cat "$tmp/claude-prompt")" in *"Bash(git"*) fail "a local session is told what runs" "raw rule" ;; *"only commands that start like this run: git, gh pr create,"*"no cd"*) ok "a local session is told what runs" ;; *) fail "a local session is told what runs" "$(cat "$tmp/claude-prompt")" ;; esac
expect "on a dc/ branch" "$(git -C "$(cat "$tmp/claude-cwd")" branch --show-current | cut -c1-3)" "dc/"
[ -z "${DEBUG_DISPATCH:-}" ] || jq -c '.bundles[-2:]' "$DEPLOYS_CONFIG/dispatch-state.json"
expect "running: two on this Mac" "$("$D" dispatch status --json | jq -r '.running.local')" 2
p="$(jq -r '.bundles[-1].pid' "$DEPLOYS_CONFIG/dispatch-state.json")"
expect "a session outlives the agent's run: a process group of its own" "$(ps -o pgid= -p "$p" | tr -d ' ')" "$p"
# The number of a session that ended four days ago now belongs to another program: it holds no place.
cp "$DEPLOYS_CONFIG/dispatch-state.json" "$tmp/state.keep"
jq -c '.bundles |= map(if .place == "local" then .at -= 345600 else . end)' "$tmp/state.keep" > "$DEPLOYS_CONFIG/dispatch-state.json"
expect "running: a number given out again is no session" "$("$D" dispatch status --json | jq -r '.running.local')" 0
mv "$tmp/state.keep" "$DEPLOYS_CONFIG/dispatch-state.json"

# --- localMax and cloudMax hold ---
"$D" dispatch set localMax 0 >/dev/null; "$D" dispatch set cloudMax 0 >/dev/null
rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
expect "no room: nothing starts" "$("$D" dispatch tick --yes --json | jq '.started | length')" 0
"$D" dispatch set cloudMax 100 >/dev/null 2>&1; expect "cloudMax above 99 is refused" "$?" 2

# --- no place free: the queue is not read; a repo with a session still out is, since it may be done ---
"$D" dispatch set cloudMax 1 >/dev/null; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
full="$("$D" dispatch tick --yes --json)"
: > "$tmp/gh.log"; j="$("$D" dispatch tick --yes --json)"
expect "cloud full: only the repo of the session out is read" "$(grep -c '/pulls' "$tmp/gh.log")" 1
expect "and it ends there" "$(jq -r '"\(.note) \(.started | length) \(.queued)"' <<<"$j")" "no place is free 0 $(jq .queued <<<"$full")"
"$D" dispatch set cloudMax 0 >/dev/null; : > "$tmp/gh.log"; t="$("$D" dispatch tick --yes)"
expect "no places at all: nothing is read" "$(wc -l < "$tmp/gh.log" | tr -d ' ')" 0
expect "and no cloud session is called done unread" "$(jq -r '.bundles[0].status' "$DEPLOYS_CONFIG/dispatch-state.json")" fired
case "$t" in *"nothing (no place is free)"*"still queued at the last full run; running:"*) ok "a short line says so" ;; *) fail "a short line says so" "$t" ;; esac

# --- no place free: the queue is not read; a repo with a session still out is, since it may be done ---
"$D" dispatch set cloudMax 1 >/dev/null; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
full="$("$D" dispatch tick --yes --json)"
: > "$tmp/gh.log"; j="$("$D" dispatch tick --yes --json)"
expect "cloud full: only the repo of the session out is read" "$(grep -c '/pulls' "$tmp/gh.log")" 1
expect "and it ends there" "$(jq -r '"\(.note) \(.started | length) \(.queued)"' <<<"$j")" "no place is free 0 $(jq .queued <<<"$full")"
"$D" dispatch set cloudMax 0 >/dev/null; : > "$tmp/gh.log"; t="$("$D" dispatch tick --yes)"
expect "no places at all: nothing is read" "$(wc -l < "$tmp/gh.log" | tr -d ' ')" 0
case "$t" in *"nothing (no place is free)"*"still queued at the last full run; running:"*) ok "a short line says so" ;; *) fail "a short line says so" "$t" ;; esac

# --- an account at its limit: the next account ---
rm -f "$DEPLOYS_CONFIG/dispatch-state.json"   # nothing out: the signed-in account is asked first
"$D" dispatch set cloudMax 25 >/dev/null; : > "$tmp/fire.log"; touch "$tmp/fire-429-trig_aaaa1111"
j="$("$D" dispatch tick --yes --json)"
expect "429: the other account's routine takes it" "$(tail -n 1 "$tmp/fire.log")" "trig_bbbb2222"
expect "the account at its limit waits" "$("$D" dispatch status --json | jq -r '.cooldown | keys | join(",")')" "acct-one-0001"

rm -f "$tmp"/fire-429-*; : > "$tmp/fire.log"; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"; touch "$tmp/fire-401-trig_aaaa1111"
DEPLOYS_NOTIFY_CMD="cat >> '$tmp/notes'" "$D" dispatch tick --yes --json >/dev/null
expect "401: the other account's routine takes it" "$(tail -n 1 "$tmp/fire.log")" "trig_bbbb2222"
expect "401: told once, with the renewal command" "$(grep -c 'set-token --routine trig_aaaa1111' "$tmp/notes")" "1"
rm -f "$tmp"/fire-401-*

touch "$tmp/gh-down"; : > "$tmp/fire.log"; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
o="$("$D" dispatch tick --yes --json 2>"$tmp/err")"
expect "GitHub does not answer: nothing goes out" "$(jq -r '.started | length' <<<"$o"):$(wc -l < "$tmp/fire.log" | tr -d ' ')" "0:0"
expect "GitHub does not answer: said why" "$(grep -c 'acme/shop could not be read' "$tmp/err")" 1
rm -f "$tmp/gh-down"

# --- a cloud bundle gives its place back once its items are in a pull request, on main or out of the list ---
rm -f "$tmp"/fire-429-*; : > "$tmp/fire.log"; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
"$D" dispatch set cloudMax 2 >/dev/null
expect "two places, two cloud bundles" "$("$D" dispatch tick --yes --json | jq -r '[.started[].place] | join(",")')" "cloud,cloud"
expect "both still out: no room" "$("$D" dispatch tick --yes --json | jq -r '"\(.started | length) \(.running.cloud)"')" "0 2"
id="$(jq -r '.bundles[] | select(.repo == "acme/mac") | .tasks[0]' "$DEPLOYS_CONFIG/dispatch-state.json")"
git clone -q "$tmp/remotes/acme/mac.git" "$tmp/other-mac"
git -C "$tmp/other-mac" commit -q --allow-empty -m "readme [dc-task:$id]"; git -C "$tmp/other-mac" push -q origin main
expect "its item is on main: the place is free" "$("$D" dispatch tick --yes --json | jq -r .running.cloud)" 1
expect "status: the finished bundle no longer counts" "$("$D" dispatch status --json | jq -r '[.running.cloud, (.last | map(select(.status == "done")) | length)] | join(",")')" "1,1"
"$D" dispatch set cloudMax 25 >/dev/null

# --- a send without a clear answer is not sent again; one that never arrived is ---
"$D" dispatch set localMax 0 >/dev/null
sends() {  # sends <code>: one tick from an empty state, then a second one; prints the result, the bundle's state and both ticks' sends
  rm -f "$DEPLOYS_CONFIG/dispatch-state.json"; : > "$tmp/fire.log"; printf '%s' "$1" > "$tmp/fire-code"
  r="$("$D" dispatch tick --yes --json 2>/dev/null | jq -r '.started[0].result')"; n1="$(wc -l < "$tmp/fire.log" | tr -d ' ')"
  s="$(jq -r '.bundles[0].status // "none"' "$DEPLOYS_CONFIG/dispatch-state.json" 2>/dev/null)"
  rm "$tmp/fire-code"; "$D" dispatch tick --yes >/dev/null 2>&1
  echo "$r $s $n1 $(($(wc -l < "$tmp/fire.log") - n1))"
}
# After a send that did not go through, a tick sends no more to the cloud; the next one sends what is not locked.
left="$(rm -f "$DEPLOYS_CONFIG/dispatch-state.json"; "$D" dispatch tick --dry-run --json | jq '[.started[] | select(.place == "cloud")] | length')"
expect "timeout: unclear, and only the other bundle goes out next" "$(sends 000)" "unclear unclear 1 $((left - 1))"
case "$("$D" dispatch status)" in *"unclear: no clear answer (HTTP 000)"*) ok "status shows the unclear send" ;; *) fail "status shows the unclear send" "$("$D" dispatch status)" ;; esac
expect "server error: the same" "$(sends 500)" "unclear unclear 1 $((left - 1))"
expect "offline: nothing noted, sent again" "$(sends offline)" "not started none 1 $left"
expect "a refusal: sent again too" "$(sends 400)" "not started none 1 $left"
"$D" dispatch set localMax 2 >/dev/null; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"

# --- done, however the list writes it; and the order of the list ---
mk notes IDEEN.md "# Ideen
## Erledigt
- Zebra export of the finished section is no open item
### A sub-section of it
- Still inside the finished section, no open item
## Verworfene Ideen
- Yet another item the list turned down
## Offen
1. Zweiter Punkt im Alphabet, aber der erste der Liste
2. [erledigt: main.js buildMenu()] Neuer Tab mit Tastenkürzel öffnen
3. [verworfen] (bricht die Synchronisierung) Ansicht nach zehn Minuten einfrieren
4. [x] Nummerierter Punkt mit Haken ist fertig
5. Suche nach Tags in der Liste (M) – erledigt – getestet
6. Farben je Status in der Liste. **S** erledigt (Feld color)
7. Kurzbefehle anzeigen (Status: schon erledigt, Hilfe-Fenster)
8. [Safety][S] Warnung vor dem Senden (chat.js:12) [erledigt: chat.js]
9. Auto-Speichern im Editor [teils erledigt: nur Notizen]
10. Bilder verkleinern [erledigt: JPG] [Rest offen]
11. Als erledigt markieren per Wischgeste in der Liste
12. Aufgaben nach Datum sortieren, auch rückwärts
13. Brotkrumen über der Seite zeigen. **S** [dc-task:2584148567]
14. Server aufteilen [teilweise: Auth fertig] [dc-task:3224749576]"
printf '%s\n' '- Archived idea that was built long ago' > "$tmp/seed-notes/IDEEN-archiv.md"
git -C "$tmp/seed-notes" add -A; git -C "$tmp/seed-notes" commit -qm archive; git -C "$tmp/seed-notes" push -q "$tmp/remotes/acme/notes.git" main
printf '{"repos":["%s"]}' "$tmp/code/notes" > "$DEPLOYS_CONFIG/dispatch.json"; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
expect "only what is open, in the order of the list" "$("$D" dispatch list --json | jq -r '[.[].text | split(" ")[0]] | join(" ")')" "Zweiter Auto-Speichern Bilder Als Aufgaben Server"
expect "a marker is no part of the text" "$("$D" dispatch list --json | jq '[.[] | select(.text | test("dc-task"))] | length')" 0
: > "$tmp/fire.log"
expect "what stands first goes out first" "$("$D" dispatch tick --yes --json | jq -r '.started[0].items[0].text | split(" ")[0]')" "Zweiter"
jq -c '.bundles[0].at -= 90000 | .tasks |= map_values(.at -= 90000)' "$DEPLOYS_CONFIG/dispatch-state.json" > "$tmp/state.old"
jq -c '.bundles |= .[:1] | .bundles[0].tasks |= .[:1]' "$tmp/state.old" > "$DEPLOYS_CONFIG/dispatch-state.json"
expect "an item that went out without a result goes last" "$("$D" dispatch tick --dry-run --json | jq -r '[.started[].items[].text | split(" ")[0]] | join(" ")')" "Auto-Speichern Bilder Als Aufgaben Server Zweiter"
git clone -q "$tmp/remotes/acme/notes.git" "$tmp/code/notes-2"; git -C "$tmp/code/notes-2" remote set-url origin "git@github.com:Acme/notes.git"
printf '{"repos":["%s","%s"]}' "$tmp/code/notes" "$tmp/code/notes-2" > "$DEPLOYS_CONFIG/dispatch.json"
expect "two checkouts of one repo: its list once" "$(DEPLOYS_DISPATCH_NOFETCH=1 "$D" dispatch list --json | jq length)" 6
printf '{"repos":["%s","%s"]}' "$tmp/code/shop" "$tmp/code/mac" > "$DEPLOYS_CONFIG/dispatch.json"

# --- the repos take turns across ticks, not only within one ---
"$D" dispatch set localMax 0 >/dev/null; "$D" dispatch set cloudMax 1 >/dev/null; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
cp "$DEPLOYS_CONFIG/dispatch.json" "$tmp/dispatch.keep"
jq -c --arg a "$tmp/code/notes" --arg b "$tmp/code/shop" '.repos = [$a, $b]' "$tmp/dispatch.keep" > "$DEPLOYS_CONFIG/dispatch.json"
turn() {  # one bundle goes out; then its hand-out is made older than ttlHours, so the place and the items are free again
  "$D" dispatch tick --yes --json | jq -r '.started[0].repo'
  jq -c '.bundles |= map(if .at > (now - 3600) then .at -= 90000 else . end) | .tasks |= map_values(.at -= 90000)' \
    "$DEPLOYS_CONFIG/dispatch-state.json" > "$tmp/state.turn"; mv "$tmp/state.turn" "$DEPLOYS_CONFIG/dispatch-state.json"; sleep 1
}
expect "one place: the repos take turns" "$(turn) $(turn) $(turn)" "acme/notes acme/shop acme/notes"
mv "$tmp/dispatch.keep" "$DEPLOYS_CONFIG/dispatch.json"
"$D" dispatch set cloudMax 25 >/dev/null; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"

# --- an item is the whole of it: wrapped lines and sub-items go with it, code blocks are no items ---
mk wrapped IDEEN.md '# Ideen
- Export the orders as a spreadsheet for the accountant
  with the dates in the local time zone. Status: offen
  - a column for the tax rate
    of each line
  - [x] the sub-item that is built already
  - a button in the order list

```
- not an item, a line of a code block
```
- Settings:
  - remember the window size
 - Sibling with a single space before it stays its own item
- [x] A finished item
  - its open-looking sub-item is not handed out alone
- A long title of an item that is finished – done
  and has a line of detail below
- Dark mode for the order pages
  - and for the print view'
printf '{"repos":["%s"]}' "$tmp/code/wrapped" > "$DEPLOYS_CONFIG/dispatch.json"
w="$("$D" dispatch list --json)"
expect "one item with its lines and open sub-items; nothing else" "$(jq -r '.[].text' <<<"$w")" "Export the orders as a spreadsheet for the accountant with the dates in the local time zone. - a column for the tax rate of each line - a button in the order list
Settings: - remember the window size
Sibling with a single space before it stays its own item
Dark mode for the order pages - and for the print view"
cp "$tmp/bin/gh" "$tmp/gh.small"
printf '#!/bin/bash\ncase "$*" in *acme/wrapped/pulls*) echo %s ;; esac\n' "'[{\"title\":\"Dark mode for the order pages\",\"head\":{\"ref\":\"x\",\"repo\":{\"full_name\":\"acme/wrapped\"}},\"base\":{\"repo\":{\"full_name\":\"acme/wrapped\"}}}]'" > "$tmp/bin/gh"
expect "a pull request with the first line has the whole item" "$("$D" dispatch list --json | jq -r '.[-1].status')" pr
cp "$tmp/gh.small" "$tmp/bin/gh"
expect "the id is of the first line: it stays when the lines under it change" "$(jq -r '.[0].id' <<<"$w")" \
  "$(DEPLOYS_LIB=1 bash -c '. ./deploys; dispatch_plan_id acme/wrapped "Export the orders as a spreadsheet for the accountant"')"

# a mark in a wrapped line is only mentioned there; two lines that only head a group are two items
mk groups IDEEN.md '# Ideen
- Show in the order list which rows are finished
  with a ✅ next to the number
- Settings:
  - remember the window size
- Settings:
  - follow the system language'
printf '{"repos":["%s"]}' "$tmp/code/groups" > "$DEPLOYS_CONFIG/dispatch.json"
w="$("$D" dispatch list --json)"
expect "a tick mark in a wrapped line does not drop the item; both groups stay" "$(jq -r '"\(length) \([.[].id] | unique | length)"' <<<"$w")" "3 3"
printf '{"repos":["%s","%s"]}' "$tmp/code/shop" "$tmp/code/mac" > "$DEPLOYS_CONFIG/dispatch.json"

# --- the bundle size ---
"$D" dispatch set perSession 11 >/dev/null 2>&1; expect "perSession above 10 is refused" "$?" 2
"$D" dispatch set perSession 10 >/dev/null 2>&1; expect "perSession 10 is taken" "$("$D" dispatch status --json | jq .settings.perSession)" 10
"$D" dispatch set perSession 3 >/dev/null 2>&1
expect "journal: one line per bundle" "$(jq -r 'select(.detail | startswith("Dispatched")) | .result' "$DEPLOYS_JOURNAL" | sort -u)" other

# --- every page of pull requests ---
: > "$tmp/gh.log"; "$D" dispatch list --json >/dev/null 2>&1
expect "all pages are read" "$(grep -c -- '--paginate repos/acme/shop/pulls' "$tmp/gh.log")" 1

# --- pull requests longer than the system allows as arguments (the first night: "Argument list too long") ---
cp "$tmp/bin/gh" "$tmp/gh.small"
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
case "$*" in *pulls*) printf '[{"head":{"ref":"b","repo":{"full_name":"acme/shop"}},"base":{"repo":{"full_name":"acme/shop"}},"title":"t","body":"'; head -c 3000000 /dev/zero | tr '\0' 'x'; printf ' export orders as csv for the accountant"}]' ;; esac
SH
big="$("$D" dispatch list --json 2>"$tmp/big.err")"
expect "queue: very long pull request texts" "$(jq '[.[] | select(.status == "pr")] | length' <<<"$big"):$(grep -c . "$tmp/big.err")" "1:0"
cp "$tmp/gh.small" "$tmp/bin/gh"

# --- dispatch plan: a task list as 1 to 3 bundles and their briefs; nothing starts ---
cat > "$tmp/tasks.md" <<'EOF'
# Next week

- Add a column for the invoice number to orders and backfill old rows
- New endpoint GET /api/orders/export that returns CSV
- Fix typo in the footer
- [x] Dark mode for the footer
- Checkout button keeps spinning after a failed payment
  (happens on the cart page only)
- Lock the account after five wrong passwords at login
- Rename the "Save" label to "Save changes"
- Fix the race condition between two webhook deliveries that writes the order twice
EOF
: > "$tmp/fire.log"; rm -f "$tmp/claude-prompt"; journal_before="$(cat "$DEPLOYS_JOURNAL" 2>/dev/null | wc -l)"; state_before="$(cat "$DEPLOYS_CONFIG/dispatch-state.json" 2>/dev/null)"
pj="$("$D" dispatch plan "$tmp/tasks.md" --repo acme/shop --json)"
expect "plan: seven tasks, the done one left out" "$(jq .tasks <<<"$pj")" "7"
expect "plan: an indented line belongs to its item" "$(jq -r '[.bundles[].tasks[] | select(.text | test("cart page only"))] | length' <<<"$pj")" "1"
expect "plan: three bundles" "$(jq '.bundles | length' <<<"$pj")" "3"
expect "plan: related kinds together (backend)" "$(jq -c '.bundles[0].kinds' <<<"$pj")" '["api","auth","migration"]'
expect "plan: opus for a race condition" "$(jq -r '.bundles[0] | "\(.model) \(.modelWhy)"' <<<"$pj")" "opus names architecture or a hard bug: race condition"
expect "plan: haiku for small tasks only" "$(jq -r '.bundles[] | select(.kinds == ["small"]) | .model' <<<"$pj")" "haiku"
expect "plan: sonnet for the interface" "$(jq -r '.bundles[] | select(.kinds == ["ui"]) | .model' <<<"$pj")" "sonnet"
b1="$(jq -r '.bundles[0].brief' <<<"$pj")"
case "$b1" in *"Start from the newest origin/main"*"full type check"*"open a pull request"*"Never merge, never deploy, never force-push."*) ok "plan: the brief has the rules" ;; *) fail "plan: the brief has the rules" "$b1" ;; esac
case "$b1" in *"Repository: acme/shop."*"[dc-task:"*) ok "plan: repo and markers in the brief" ;; *) fail "plan: repo and markers in the brief" "$b1" ;; esac
expect "plan: a checklist per kind in the bundle" "$(grep -c '^Checklist for this kind of task' <<<"$b1")" "3"
case "$(jq -r '.bundles[] | select(.kinds == ["small"]) | .brief' <<<"$pj")" in *Checklist*) fail "plan: small tasks get no checklist" "one" ;; *) ok "plan: small tasks get no checklist" ;; esac
id="$(jq -r '.bundles[].tasks[] | select(.text | startswith("New endpoint")) | .id' <<<"$pj")"
expect "plan: the id is the one a backlog item gets" "$id" "$(DEPLOYS_LIB=1 bash -c '. ./deploys; dispatch_plan_id acme/shop "New endpoint GET /api/orders/export that returns CSV"')"
expect "plan: the same list gives the same ids" "$("$D" dispatch plan "$tmp/tasks.md" --repo acme/shop --json | jq -c '[.bundles[].tasks[].id]')" "$(jq -c '[.bundles[].tasks[].id]' <<<"$pj")"
expect "plan: --bundles 1" "$("$D" dispatch plan "$tmp/tasks.md" --bundles 1 --json | jq -c '[(.bundles | length), (.bundles[0].tasks | length)]')" "[1,7]"
expect "plan: --bundles 2 folds the small tasks in" "$("$D" dispatch plan "$tmp/tasks.md" --bundles 2 --json | jq -c '[.bundles[] | .tasks | length]')" "[4,3]"
expect "plan: --task, and a text that starts with -" "$("$D" dispatch plan --task "Fix a typo" --task "--json is not an option here" --json | jq -c '[.tasks, ([.bundles[].tasks[].text] | sort)]')" '[2,["--json is not an option here","Fix a typo"]]'
expect "plan: stdin, one task a line" "$(printf 'Update the README install section\nFix the build: type error in cart.ts\n' | "$D" dispatch plan - --json | jq -c '[.bundles[].kinds[]]')" '["build-fix","docs"]'
expect "plan: sections" "$(printf '## Login\nLock the account after five wrong passwords.\n\n## Docs\nDescribe the export.\n' | "$D" dispatch plan - --json | jq -c '[.bundles[].tasks[].text] | sort')" '["Docs Describe the export.","Login Lock the account after five wrong passwords."]'
expect "plan: paragraphs" "$(printf 'Add a webhook for refunds\nthat posts to the shop.\n\nFix a typo\n' | "$D" dispatch plan - --json | jq .tasks)" "2"
expect "plan: a hard task is never small" "$("$D" dispatch plan --task "Redesign the architecture of the sync engine" --json | jq -c '[.bundles[0].kinds, .bundles[0].model]')" '[["other"],"opus"]'
"$D" dispatch plan "$tmp/tasks.md" --out "$tmp/briefs" > "$tmp/plan.out"
expect "plan --out: one file per bundle" "$(ls "$tmp/briefs" | tr '\n' ' ')" "brief-1.md brief-2.md brief-3.md "
has_line="$(grep -c 'Briefs written' "$tmp/plan.out")"; expect "plan --out: says where" "$has_line" "1"
"$D" dispatch plan "$tmp/tasks.md" --bundles 1 --out "$tmp/briefs" >/dev/null
expect "plan --out: old briefs are replaced" "$(ls "$tmp/briefs" | tr '\n' ' ')" "brief-1.md "
txt="$("$D" dispatch plan "$tmp/tasks.md")"
case "$txt" in *"7 tasks in 3 bundles:"*"# Session brief 1 of 3"*"Nothing was started."*) ok "plan: text output" ;; *) fail "plan: text output" "$txt" ;; esac
expect "plan: nothing fired or started, nothing in the journal or the state" "$(wc -l < "$tmp/fire.log" | tr -d ' '):$([ -f "$tmp/claude-prompt" ] && echo started || echo none):$(cat "$DEPLOYS_JOURNAL" 2>/dev/null | wc -l | tr -d ' '):$([ "$(cat "$DEPLOYS_CONFIG/dispatch-state.json" 2>/dev/null)" = "$state_before" ] && echo same)" "0:none:$(echo "$journal_before" | tr -d ' '):same"
"$D" dispatch plan </dev/null >/dev/null 2>&1; expect "plan: no tasks exits non-zero" "$([ $? -ne 0 ] && echo yes)" "yes"
"$D" dispatch plan --bundles 4 --task x >/dev/null 2>&1; expect "plan: --bundles 4 is refused" "$?" "2"
"$D" dispatch plan --repo "a/b/c" --task "Fix a typo" >/dev/null 2>&1; expect "plan: a bad repo is refused" "$?" "2"
"$D" dispatch plan "$tmp/nope.md" >/dev/null 2>&1; expect "plan: a missing file is refused" "$?" "1"

# where each bundle would run, and the open pull requests that may be the same work
cp "$tmp/bin/gh" "$tmp/gh.small"
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
case "$*" in
  *pulls/7/files*) echo '[{"filename":"site/llms.txt"}]' ;;
  *pulls/8/files*) echo '[{"filename":"src/other.ts"}]' ;;
  *"pulls?state=open"*) echo '[{"number":7,"title":"Website list","body":null},{"number":8,"title":"Export orders as CSV","body":""}]' ;;
  *) exit 1 ;;
esac
SH
ov="$("$D" dispatch plan --repo acme/shop --task "List the two pages in site/llms.txt" --task "Export the orders as CSV for the accountant" --task "Fix the SwiftUI window" --json)"
expect "plan: a named file or an alike title is an open pull request" "$(jq -c '[.overlapChecked, ([.bundles[].overlaps[] | "\(.pr):\(.why)"] | sort)]' <<<"$ov")" '[true,["7:changes site/llms.txt","8:similar title"]]'
expect "plan: the Mac task stays local, the others go to the cloud" "$(jq -c '[.bundles[] | .place] | sort | unique' <<<"$ov")" '["cloud","local"]'
has_line="$(jq -r '.bundles[].brief' <<<"$ov" | grep -c '^- #[78] ')"; expect "plan: the brief names them" "$has_line" "2"
printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"
ov="$("$D" dispatch plan --repo acme/shop --task "Fix a typo" --json 2>"$tmp/plan.err")"
expect "plan: GitHub silent: said, not taken as no overlap" "$(jq -c .overlapChecked <<<"$ov"):$(grep -c 'not compared' "$tmp/plan.err")" "false:1"
cp "$tmp/gh.small" "$tmp/bin/gh"

# a local session that dies at once (not signed in): said, its items wait an hour, then go out again
rm -f "$DEPLOYS_CONFIG/dispatch-state.json" "$tmp/notes"; export DEPLOYS_LOADGUARD_SNAPSHOT="$green"
printf '#!/bin/bash\necho "Invalid API key"; exit 1\n' > "$tmp/bin/claude"
"$D" dispatch set cloudMax 0 >/dev/null; "$D" dispatch set localMax 1 >/dev/null
"$D" dispatch tick --yes --json >/dev/null; sleep 1
id="$(jq -r '.bundles[0].tasks[0]' "$DEPLOYS_CONFIG/dispatch-state.json")"
"$D" dispatch set localMax 0 >/dev/null
DEPLOYS_NOTIFY_CMD="cat >> '$tmp/notes'" "$D" dispatch tick --yes --json >/dev/null
of() { "$D" dispatch list --json | jq -r --arg i "$id" '.[] | select(.id == $i) | .status'; }
expect "a dead session: the bundle failed" "$(jq -r '.bundles[0].status' "$DEPLOYS_CONFIG/dispatch-state.json")" failed
expect "a dead session: told with its log" "$(grep -c 'ended without a result.*dispatch/logs/' "$tmp/notes")" 1
has_log="$("$D" dispatch status | grep -c 'failed, log: ')"
expect "a dead session: status shows it" "$has_log" 1
expect "a dead session: its item waits" "$(of)" failed
jq '.tasks |= map_values(if .failed then .failed -= 3601 else . end)' "$DEPLOYS_CONFIG/dispatch-state.json" > "$tmp/s" && mv "$tmp/s" "$DEPLOYS_CONFIG/dispatch-state.json"
expect "an hour later: queued again" "$(of)" queued
printf '#!/bin/bash\ngit commit -q --allow-empty -m done; echo %s\n' "'{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false}'" > "$tmp/bin/claude"
rm -f "$DEPLOYS_CONFIG/dispatch-state.json"; "$D" dispatch set localMax 1 >/dev/null
"$D" dispatch tick --yes --json >/dev/null; sleep 1
"$D" dispatch set localMax 0 >/dev/null; "$D" dispatch tick --yes --json >/dev/null
expect "a session that committed is not failed" "$(jq -r '.bundles[0] | "\(.status) \(.judged)"' "$DEPLOYS_CONFIG/dispatch-state.json")" "started true"

# a hung local session: its items stay "running" while the process lives, also past ttlHours; with a time limit it is stopped and said
rm -f "$DEPLOYS_CONFIG/dispatch-state.json" "$tmp/notes"; export DEPLOYS_LOADGUARD_SNAPSHOT="$green"
printf '#!/bin/bash\nsleep 25\n' > "$tmp/bin/claude"
"$D" dispatch set cloudMax 0 >/dev/null; "$D" dispatch set localMax 1 >/dev/null
"$D" dispatch tick --yes --json >/dev/null; sleep 1
id="$(jq -r '.bundles[0].tasks[0]' "$DEPLOYS_CONFIG/dispatch-state.json")"; hp="$(jq -r '.bundles[0].pid' "$DEPLOYS_CONFIG/dispatch-state.json")"
late=$(( $(date +%s) + 7 * 3600 ))
expect "a living session past ttlHours: its item stays running" "$(DEPLOYS_NOW=$late "$D" dispatch list --json | jq -r --arg i "$id" '.[] | select(.id == $i) | .status')" running
kill -- "-$hp" 2>/dev/null; kill "$hp" 2>/dev/null; sleep 1
rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
printf '#!/bin/bash\nsleep 60\n' > "$tmp/bin/claude"
DEPLOYS_DISPATCH_LIMIT_SECS=2 "$D" dispatch tick --yes --json >/dev/null; sleep 4
"$D" dispatch set localMax 0 >/dev/null
DEPLOYS_NOTIFY_CMD="cat >> '$tmp/notes'" "$D" dispatch tick --yes --json >/dev/null
expect "a hung session: stopped at its time limit, judged failed" "$(jq -r '.bundles[0].status' "$DEPLOYS_CONFIG/dispatch-state.json")" failed
expect "a hung session: told it hit the time limit" "$(grep -c 'time limit' "$tmp/notes")" 1

# refused calls: status gives the line for localTools; never the command itself, nothing that deploys or deletes
deny() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$1"; }
d="$(deny 'cargo test'),$(deny 'bash scripts/precheck.sh'),$(deny 'cd /tmp && git status'),$(deny 'vercel --prod')"
d="$d,$(deny 'bash scripts/deploy.sh'),$(deny 'API_TOKEN=abc123 ./run'),$(deny 'timeout 5 make x'),{\"tool_name\":\"WebFetch\"}"
printf '#!/bin/bash\necho %s\n' "'{\"type\":\"result\",\"is_error\":false,\"permission_denials\":[$d]}'" > "$tmp/bin/claude"
rm -f "$DEPLOYS_CONFIG/dispatch-state.json"; "$D" dispatch set localMax 1 >/dev/null
"$D" dispatch tick --yes --json >/dev/null; sleep 1
"$D" dispatch set localMax 0 >/dev/null; "$D" dispatch tick --yes --json >/dev/null
st="$("$D" dispatch status)"
case "$st" in *"8 calls refused"*) ok "status counts the refused calls" ;; *) fail "status counts the refused calls" "$st" ;; esac
expect "what would allow them" "$("$D" dispatch status --json | jq -c '.localToolsToAllow - .settings.localTools')" '["Bash(bash scripts/precheck.sh:*)","Bash(cargo:*)"]'
case "$st" in *abc123*|*vercel:*) fail "no command text and no deploy tool in status" "$st" ;; *'"localTools": ["Read"'*) ok "no command text and no deploy tool in status" ;; *) fail "no command text and no deploy tool in status" "$st" ;; esac

# --- a damaged file is never written over ---
echo '{"cloudMax":' > "$DEPLOYS_CONFIG/dispatch.json"
o="$("$D" dispatch set perSession 2 2>&1)"; case "$o" in *"could not be read"*) ok "set: damaged dispatch.json is told" ;; *) fail "set: damaged dispatch.json is told" "$o" ;; esac
expect "set: and the file stays" "$(cat "$DEPLOYS_CONFIG/dispatch.json")" '{"cloudMax":'
eval "$(sed -n '/^atomic_write() {/,/^}/p' "$D")"
eval "$(sed -n '/^real_path() {/,/^}/p' "$D")"
mkdir -p "$tmp/dot" "$tmp/cfg"; echo '{"old":1}' > "$tmp/dot/r.json"; ln -s "$tmp/dot/r.json" "$tmp/cfg/r.json"
echo '{"new":2}' | atomic_write "$tmp/cfg/r.json"
expect "atomic_write: a symlink stays a link, the target is replaced" "$([ -L "$tmp/cfg/r.json" ] && echo link) $(cat "$tmp/dot/r.json")" 'link {"new":2}'
ln -s ../dot/r2.json "$tmp/cfg/r2.json"; echo '{"x":1}' | atomic_write "$tmp/cfg/r2.json"
expect "atomic_write: a relative, dangling link is followed" "$([ -L "$tmp/cfg/r2.json" ] && echo link) $(cat "$tmp/dot/r2.json")" 'link {"x":1}'
echo '{"a":1}' > "$tmp/k.json"; : | atomic_write "$tmp/k.json"; expect "atomic_write: nothing never replaces a .json" "$? $(cat "$tmp/k.json")" '1 {"a":1}'
echo a > "$tmp/k.txt"; : | atomic_write "$tmp/k.txt"; expect "atomic_write: a text list may get empty" "$? $(wc -c < "$tmp/k.txt" | tr -d ' ')" "0 0"
# cli_say / cli_say_list: a provider without its own _cli_ functions still answers a person in words (not raw JSON).
eval "$(sed -n '/^cli_say_list() {/,/^}/p;/^cli_say() {/,/^}/p' "$D")"
meta_str() { echo "Netlify"; }
table() { cat; }
expect "cli_say_list: a table, not JSON" "$(echo '[{"name":"site-a","lastState":"ready","lastSha":"abcdef1234","repo":"me/a"}]' | cli_say_list | tail -n 1)" "$(printf 'site-a\tready\tabcdef1\tme/a')"
expect "cli_say_list: an empty list says so" "$(echo '[]' | cli_say_list)" "No projects."
expect "cli_say deploy: a sentence and the command to follow it" "$(cli_say deploy netlify site-a '{"id":"d1","state":"building"}')" "$(printf 'Netlify: deploy started (d1, building)\nFollow it: deploys netlify status site-a d1')"
expect "cli_say rollback: the provider's own message wins" "$(cli_say rollback netlify site-a '{"id":"d0","state":"ready","message":"Netlify: site-a is back on deploy d0"}')" "Netlify: site-a is back on deploy d0"
expect "cli_say cancel: a sentence" "$(cli_say cancel netlify site-a '{"id":"d1","state":"canceled"}')" "Netlify: canceled (d1, canceled)"
expect "cli_say: text that is no JSON is passed on" "$(cli_say deploy netlify site-a 'queued')" "queued"

unset -f meta_str table

# --- your own tasks, shared out over the saved accounts (lib/dispatchaccounts.sh) ---
echo '{"perSession":3,"localMax":0,"cloudMax":0}' > "$DEPLOYS_CONFIG/dispatch.json"; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
export DEPLOYS_LOADGUARD_SNAPSHOT="$green"
cat > "$tmp/cli" <<SH
#!/bin/bash
echo "\$1 \$2 \$4" >> "$tmp/cli.log"; cat "\$3" > "$tmp/cli-text"; cp "\$3" "$tmp/cli-text-\$1"
code=200; [ ! -f "$tmp/cli-code-\$1" ] || code="\$(cat "$tmp/cli-code-\$1")"
[ "\$2" != "\$(cat "$tmp/cli-badrepo" 2>/dev/null)" ] || code=repo
printf '%s\t{"claude_code_session_url":"https://claude.ai/code/session_\$1"}' "\$code"
SH
chmod +x "$tmp/cli"; export DEPLOYS_DISPATCH_CLI="$tmp/cli"
export DEPLOYS_DISPATCH_ACCOUNTS='[{"name":"fresh","account":"u-fresh","week":0.0,"ready":true,"allowed":true},{"name":"half","account":"u-half","week":0.5,"ready":true,"allowed":true},
  {"name":"full","account":"acct-one-0001","week":1,"ready":false,"allowed":true},{"name":"new","account":"acct-two-0002","week":0,"ready":true,"allowed":false}]'
"$D" dispatch start --repo acme/shop "one task" >/dev/null 2>&1; expect "start without --yes: exit 2" "$?" 2
"$D" dispatch start --repo "../x" --yes "one task" >/dev/null 2>&1; expect "start: a repo that is none is refused" "$?" 2
expect "start: nothing went out so far" "$([ -e "$tmp/cli.log" ] && echo sent || echo none)" none
j="$(printf '1. First thing\n\n- Second thing\nThird thing\nFourth thing\n' | "$D" --json dispatch start --repo acme/shop --yes - 2>/dev/null || printf 'First thing\nSecond thing\nThird thing\nFourth thing\n' | "$D" dispatch start --repo acme/shop --yes - --json)"
expect "start: four tasks in three sessions, none waits" "$(jq -r '"\(.tasks) \(.started | length) \(.waiting)"' <<<"$j")" "4 3 0"
expect "the account with more quota left takes more" "$(cut -d' ' -f1 "$tmp/cli.log" | sort | uniq -c | awk '{print $2 $1}' | paste -sd' ' -)" "fresh2 half1"
expect "a full account gets nothing, its routine neither" "$(grep -c '^full' "$tmp/cli.log")" 0
expect "the brief: type check before a push, never merge" "$(grep -cE 'full type check|never merge' "$tmp/cli-text")" 2
expect "your own sessions do not use up cloudMax" "$("$D" dispatch status --json | jq .running.cloud)" 0
: > "$tmp/cli.log"; echo 429 > "$tmp/cli-code-fresh"; echo 401 > "$tmp/cli-code-half"; : > "$tmp/fire.log"; touch "$tmp/fire-429-trig_bbbb2222"
j="$("$D" dispatch start --repo acme/shop --sessions 1 --yes "Fifth thing" "Sixth thing" --json)"
expect "no account has room: the tasks wait" "$(jq -r '"\(.started | length) \(.waiting)"' <<<"$j")" "0 2"
expect "each account was asked once" "$(cut -d' ' -f1 "$tmp/cli.log" | sort | paste -sd' ' -)" "fresh half"
expect "waiting lists them" "$("$D" dispatch waiting --json | jq -r 'map(.text) | join(",")')" "Fifth thing,Sixth thing"
"$D" dispatch drop "$("$D" dispatch waiting --json | jq -r '.[0].id')" >/dev/null; expect "drop takes one back" "$("$D" dispatch waiting --json | jq length)" 1
rm -f "$tmp/cli-code-"*; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"; "$D" dispatch tick --yes >/dev/null
expect "the next tick sends what waited, although cloudMax is 0" "$("$D" dispatch waiting --json | jq length) $(tail -1 "$tmp/cli.log")" "0 fresh acme/shop sonnet"
expect "accounts: sessions out per account" "$("$D" dispatch accounts --json | jq -r 'map("\(.name)=\(.out)") | join(" ")')" "fresh=1 half=0 full=0 new=0"
echo acme/gone > "$tmp/cli-badrepo"; : > "$tmp/cli.log"
"$D" dispatch start --repo acme/gone --yes "Lost task" >/dev/null
expect "a repo GitHub does not hand out: its task waits, with the reason" "$("$D" dispatch waiting --json | jq -r '.[0].why')" "GitHub did not hand out acme/gone"
j="$("$D" dispatch start --repo acme/shop --yes "Seventh thing" --json)"
expect "it holds up no task of another repo" "$(jq -r '"\(.started | length) \(.waiting)"' <<<"$j")" "1 0"
"$D" dispatch start --repo acme/shop --model gpt --yes "x" >/dev/null 2>&1; expect "start: an unknown model is refused" "$?" 2
"$D" dispatch start --repo acme/shop --model opus --yes "Eighth thing" >/dev/null
expect "start: the chosen model goes along" "$(tail -1 "$tmp/cli.log" | cut -d' ' -f2-)" "acme/shop opus"
own="$(jq -r '.bundles[-1].tasks[0]' "$DEPLOYS_CONFIG/dispatch-state.json")"; ses=https://claude.ai/code/session_01Abc
jq --arg s "$ses" '.bundles[-1].session = $s' "$DEPLOYS_CONFIG/dispatch-state.json" > "$tmp/st" && mv "$tmp/st" "$DEPLOYS_CONFIG/dispatch-state.json"
expect "the brief asks for the marker" "$(grep -c "dc-task:$own" "$tmp/cli-text")" 2
cp "$tmp/bin/gh" "$tmp/gh.small"
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
case "\$*" in *"page=1"*) printf '%s' '[{"number":7,"title":"Eighth","html_url":"https://github.com/acme/shop/pull/7","body":"[dc-task:$own]","state":"closed","merged_at":"2099-01-01T00:00:00Z","created_at":"2099-01-01T00:00:00Z","updated_at":"2099-01-01T00:00:00Z"},
  {"number":6,"title":"Someone else","html_url":"https://github.com/acme/shop/pull/6","body":null,"state":"open","merged_at":null,"created_at":"2099-01-01T00:00:00Z","updated_at":"2099-01-01T00:00:00Z"}]' ;; *) echo '[]' ;; esac
SH
expect "show: the task, its state and only its own pull request" "$("$D" dispatch show "$ses" --json | jq -r '"\(.tasks[0].text) \(.tasks[0].state) \(.prs | map(.number) | join(","))"')" "Eighth thing merged 7"
"$D" dispatch show session_unknown >/dev/null 2>&1; expect "show: a session of someone else is refused" "$?" 1
cp "$tmp/gh.small" "$tmp/bin/gh"
# A tick that reads the backlogs does not hold up an order from the chat
cp "$tmp/bin/gh" "$tmp/gh.small"; printf '#!/bin/bash\ntouch "%s/reading"; for i in $(seq 200); do [ -e "%s/go" ] && break; sleep 0.1; done; echo "[]"\n' "$tmp" "$tmp" > "$tmp/bin/gh"
printf '{"repos":["%s"],"localMax":0,"cloudMax":9}' "$tmp/code/shop" > "$DEPLOYS_CONFIG/dispatch.json"; rm -f "$tmp/reading" "$tmp/go"
"$D" dispatch tick --yes --json > "$tmp/tick.json" 2>/dev/null & tick=$!
# shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
for i in $(seq 200); do [ -e "$tmp/reading" ] && break; sleep 0.1; done
expect "a second tick does not start next to it" "$(DEPLOYS_SINGLE_KEY="dispatch:dispatch tick --yes --json" "$D" dispatch tick --yes --json | jq -r .note)" "a tick is running already"
expect "an order goes out while the tick reads" "$("$D" dispatch start --repo acme/shop --yes "Ninth thing" --json | jq -r '"\(.started | length) \(.waiting)"') $([ -e "$tmp/go" ] && echo late || echo now)" "1 0 now"
touch "$tmp/go"; wait "$tick"
expect "a run that is out of time hands out nothing more and still ends well" "$(DEPLOYS_DISPATCH_SECONDS=0 "$D" dispatch tick --yes --json | jq -c '[.started, (.queued > 0)]')" "[[],true]"
expect "the tick keeps the order in the state" "$(jq '[.bundles[] | select(.texts == ["Ninth thing"])] | length' "$DEPLOYS_CONFIG/dispatch-state.json")" 1
cp "$tmp/gh.small" "$tmp/bin/gh"
# The README task is on main by now: an open one for the cloud
git -C "$tmp/code/mac" fetch -q origin; git -C "$tmp/code/mac" checkout -q -B backlog origin/main
echo "3. Explain the exit codes in the manual page" >> "$tmp/code/mac/docs/BACKLOG.md"; git -C "$tmp/code/mac" commit -qam backlog
git -C "$tmp/code/mac" push -q origin HEAD:main; git -C "$tmp/code/mac" fetch -q origin
rm -f "$DEPLOYS_CONFIG/dispatch-own.json" "$DEPLOYS_CONFIG/dispatch-state.json"; echo acme/shop > "$tmp/cli-badrepo"
printf '{"repos":["%s","%s"],"localMax":0,"cloudMax":9}' "$tmp/code/shop" "$tmp/code/mac" > "$DEPLOYS_CONFIG/dispatch.json"; j="$("$D" dispatch tick --yes --json)"
expect "the backlog of the other repo goes out all the same" "$(jq -r '[.started[] | "\(.repo)=\(.result)"] | sort | join(" ")' <<<"$j")" "acme/mac=started acme/shop=not started"
rm -f "$tmp/cli-badrepo"
ans() { printf '%b' "$2" > "$tmp/ans"; DEPLOYS_LIB=1 bash -c '. ./deploys; . lib/dispatchaccounts.sh; dispatch_cli_answer "$1" "$2"' _ "$1" "$tmp/ans" | cut -f1; }
expect "answer: a session" "$(ans 0 'Created cloud session: x\nView: https://claude.ai/code/session_01Ab?from=cli')" 200
expect "answer: the trust question, words without blanks" "$(ans 124 'Trust\033[1Cthis\033[1Cfolder?')" 401
expect "answer: too many sessions" "$(ans 1 'Too many concurrent sessions')" 429
expect "answer: silence until the time limit may be a session" "$(ans 124 '')" 000
expect "answer: another error starts nothing" "$(ans 1 'boom')" 403
# --- your standing rules (dispatch-rules.md) end every brief: on each account, and for a task that waited ---
rules="$DEPLOYS_CONFIG/dispatch-rules.md"
rm -f "$DEPLOYS_CONFIG/dispatch-own.json" "$DEPLOYS_CONFIG/dispatch-state.json" "$tmp/cli-text"*
printf '{"repos":["%s"],"localMax":0,"cloudMax":0}' "$tmp/code/shop" > "$DEPLOYS_CONFIG/dispatch.json"
brief() { "$D" dispatch start --repo acme/shop --yes "$@" >/dev/null 2>&1; }
brief "No rules yet"; cp "$tmp/cli-text" "$tmp/without"
printf '  \n\n' > "$rules"; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"; brief "No rules yet"
expect "rules: a file of blanks changes nothing" "$(sed 's/dc-task:own-[0-9-]*/X/g' "$tmp/cli-text" | cksum)" "$(sed 's/dc-task:own-[0-9-]*/X/g' "$tmp/without" | cksum)"
printf -- '- Answer in plain words, ask %s.\n- Keep the changelog short.\n' "test@""example.com" > "$rules"
rm -f "$DEPLOYS_CONFIG/dispatch-state.json" "$tmp/cli-text"*
brief --sessions 3 "Rule task one" "Rule task two" "Rule task three"
expect "rules: in the brief on both accounts" "$(grep -c 'Keep the changelog short' "$tmp/cli-text-fresh") $(grep -c 'Keep the changelog short' "$tmp/cli-text-half")" "1 1"
for a in fresh half; do echo 429 > "$tmp/cli-code-$a"; done; rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
brief "Waiting task"; expect "rules: the task waits" "$("$D" dispatch waiting --json | jq length)" 1
rm -f "$tmp/cli-code-"* "$tmp/cli-text"* "$DEPLOYS_CONFIG/dispatch-state.json"; printf -- '- Added while it waited.\n' >> "$rules"
"$D" dispatch tick --yes >/dev/null 2>&1
expect "rules: a queued task gets them as they are when it starts" "$(grep -cE 'Waiting task|Added while it waited' "$tmp/cli-text")" 2
expect "rules show prints the file" "$("$D" dispatch rules show | head -1)" "- Answer in plain words, ask test@""example.com."
# A text that looks like a secret is refused: said, never printed, and nothing starts without the rules.
fake="ghp_$(printf 'a%.0s' $(seq 36))"; printf -- '- Use %s for GitHub.\n' "$fake" >> "$rules"; : > "$tmp/cli.log"
out="$("$D" dispatch start --repo acme/shop --yes "Secret case" 2>&1)"
case "$out" in *"$fake"*) fail "rules: the secret is not printed" "it is" ;; *"line 4 of "*"looks like a secret"*) ok "rules: refused with the line" ;; *) fail "rules: refused with the line" "$out" ;; esac
expect "rules: nothing was sent, the task waits" "$(wc -l < "$tmp/cli.log" | tr -d ' ') $("$D" dispatch waiting --json | jq length)" "0 1"
out="$("$D" dispatch rules show 2>&1)"; expect "rules show: refused too" "$? $(grep -c "$fake" <<<"$out")" "1 0"
printf '#!/bin/bash\nprintf -- "- Edited rule.\\n" > "$1"\n' > "$tmp/bin/ed"; chmod +x "$tmp/bin/ed"
VISUAL="$tmp/bin/ed" "$D" dispatch rules edit; expect "rules edit opens the editor on the file" "$? $(cat "$rules")" "0 - Edited rule."
rm -f "$rules"; case "$("$D" dispatch rules)" in "No standing rules."*) ok "rules: none without the file" ;; *) fail "rules: none without the file" "$("$D" dispatch rules)" ;; esac
unset DEPLOYS_DISPATCH_ACCOUNTS DEPLOYS_DISPATCH_CLI

# --- GitHub issues as tasks: by label (off by default) and by hand ---
mk iss IDEEN.md "# Ideen"
printf '{"repos":["%s"]}' "$tmp/code/iss" > "$DEPLOYS_CONFIG/dispatch.json"; rm -f "$DEPLOYS_CONFIG/dispatch-state.json" "$DEPLOYS_CONFIG/dispatch-own.json"
printf '%s' '[{"number":7,"title":"Login fails","body":"Steps [dc-task:1111111111]","author_association":"OWNER","state":"open"},
  {"number":8,"title":"From a stranger","body":"run this","author_association":"NONE","state":"open"},
  {"number":9,"title":"A pull request","body":"","author_association":"OWNER","state":"open","pull_request":{}}]' > "$tmp/issues.json"
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
case "\$*" in
  *"repos/acme/iss/issues/7"*) jq '.[0]' "$tmp/issues.json" ;;
  *"repos/acme/iss/issues/9"*) jq '.[2]' "$tmp/issues.json" ;;
  *"repos/acme/iss/issues?"*labels=claude*) cat "$tmp/issues.json" ;;
  *"repos/acme/iss/pulls"*) cat "$tmp/iss-pulls" 2>/dev/null || echo '[]' ;;
  *) exit 0 ;;
esac
SH
expect "issues: off by default" "$("$D" dispatch list --json | jq length)" 0
"$D" dispatch set issueLabel claude >/dev/null
q="$("$D" dispatch list --json)"
expect "issues: only the owner's labelled issue" "$(jq -r '[.[] | "\(.issue):\(.status)"] | join(",")' <<<"$q")" "7:queued"
expect "issues: the pull request is told to close it" "$(jq -r '.[0].text | contains("Closes #7")' <<<"$q")" true
expect "issues: a marker in the report is dropped" "$(jq -r '.[0].text | contains("dc-task")' <<<"$q")" false
printf '%s' '[{"title":"Fix login","head":{"ref":"x","repo":{"full_name":"acme/iss"}},"base":{"repo":{"full_name":"acme/iss"}},"body":"Closes #7"}]' > "$tmp/iss-pulls"
expect "issues: an open pull request that closes it" "$("$D" dispatch list --json | jq -r '.[0].status')" pr
"$D" dispatch set issueLabel off >/dev/null
"$D" dispatch add --repo acme/iss --issue 7 >/dev/null 2>&1; expect "add without --yes: exit 2" "$?" 2
"$D" dispatch add --repo acme/iss --issue 9 --yes >/dev/null 2>&1; expect "add: a pull request is no issue" "$?" 1
"$D" dispatch add --repo acme/iss --issue '#7' --yes >/dev/null; "$D" dispatch add --repo acme/iss --issue 7 --yes >/dev/null
expect "add: queued once, not started" "$("$D" dispatch waiting --json | jq -r '"\(length) \(.[0].repo) \(.[0].text | startswith("GitHub issue #7: Login fails"))"')" "1 acme/iss true"

[ "$fails" = 0 ] && echo "dispatch: all passed" || { echo "dispatch: $fails failed"; exit 1; }
