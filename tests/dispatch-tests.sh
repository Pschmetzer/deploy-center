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

# GitHub: one open pull request in acme/shop works on the CSV export
cat > "$tmp/bin/gh" <<SH
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in
  *"repos/acme/shop/pulls"*) printf 'Orders export\nclaude/csv\nExport orders as CSV for the accountant, with dates\n' ;;
  *) exit 0 ;;
esac
SH
cat > "$tmp/bin/claude" <<SH
#!/bin/bash
pwd > "$tmp/claude-cwd"; printf '%s' "\$2" > "$tmp/claude-prompt"; sleep 30
SH
cat > "$tmp/fire" <<SH
#!/bin/bash
echo "\$1" >> "$tmp/fire.log"; cat "\$2" > "$tmp/fire-\$(wc -l < "$tmp/fire.log" | tr -d ' ').txt"
code=200; [ -f "$tmp/fire-429-\$1" ] && code=429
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
expect "two bundles fired at the routine of the signed-in account" "$(sort -u "$tmp/fire.log")" "trig_aaaa1111"
expect "the prompt names the marker" "$(grep -c "^1\. \[dc-task:" "$tmp/fire-1.txt")" 1
[ -z "${DEBUG_DISPATCH:-}" ] || { cat "$DEPLOYS_CONFIG/dispatch-state.json"; echo; echo "$j"; }
expect "handed out: running now" "$("$D" dispatch list --json | jq -r '[.[] | select(.place == "cloud") | .status] | unique | join(",")')" "main,pr,running"
expect "nothing twice" "$("$D" dispatch tick --yes --json | jq '.started | length')" 0

# --- green: the local bundles start in a worktree ---
export DEPLOYS_LOADGUARD_SNAPSHOT="$green"
j="$("$D" dispatch tick --yes --json)"
expect "green: both local bundles" "$(jq -r '[.started[] | select(.result == "started") | .place] | join(",")' <<<"$j")" "local,local"
sleep 1
case "$(cat "$tmp/claude-cwd")" in "$DEPLOYS_CONFIG/dispatch/work/"*) ok "the session runs in its own worktree" ;; *) fail "the session runs in its own worktree" "$(cat "$tmp/claude-cwd")" ;; esac
expect "on a dc/ branch" "$(git -C "$(cat "$tmp/claude-cwd")" branch --show-current | cut -c1-3)" "dc/"
[ -z "${DEBUG_DISPATCH:-}" ] || jq -c '.bundles[-2:]' "$DEPLOYS_CONFIG/dispatch-state.json"
expect "running: two on this Mac" "$("$D" dispatch status --json | jq -r '.running.local')" 2

# --- localMax and cloudMax hold ---
"$D" dispatch set localMax 0 >/dev/null; "$D" dispatch set cloudMax 0 >/dev/null
rm -f "$DEPLOYS_CONFIG/dispatch-state.json"
expect "no room: nothing starts" "$("$D" dispatch tick --yes --json | jq '.started | length')" 0
"$D" dispatch set cloudMax 31 >/dev/null 2>&1; expect "cloudMax above 30 is refused" "$?" 2

# --- an account at its limit: the next account ---
"$D" dispatch set cloudMax 25 >/dev/null; : > "$tmp/fire.log"; touch "$tmp/fire-429-trig_aaaa1111"
j="$("$D" dispatch tick --yes --json)"
expect "429: the other account's routine takes it" "$(tail -n 1 "$tmp/fire.log")" "trig_bbbb2222"
expect "the account at its limit waits" "$("$D" dispatch status --json | jq -r '.cooldown | keys | join(",")')" "acct-one-0001"

# --- the bundle size ---
"$D" dispatch set perSession 4 >/dev/null 2>&1; expect "perSession above 3 is refused" "$?" 2
expect "journal: one line per bundle" "$(jq -r 'select(.detail | startswith("Dispatched")) | .result' "$DEPLOYS_JOURNAL" | sort -u)" other

# --- pull requests longer than the system allows as arguments (the first night: "Argument list too long") ---
cp "$tmp/bin/gh" "$tmp/gh.small"
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
case "$*" in *pulls*) head -c 3000000 /dev/zero | tr '\0' 'x' | fold -w 100; printf '\nexport orders as csv for the accountant\n' ;; esac
SH
big="$("$D" dispatch list --json 2>"$tmp/big.err")"
expect "queue: very long pull request texts" "$(jq '[.[] | select(.status == "pr")] | length' <<<"$big"):$(grep -c . "$tmp/big.err")" "1:0"
cp "$tmp/gh.small" "$tmp/bin/gh"

[ "$fails" = 0 ] && echo "dispatch: all passed" || { echo "dispatch: $fails failed"; exit 1; }
