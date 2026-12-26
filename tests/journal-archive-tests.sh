#!/bin/bash
# The reading commands count the lines the app moved to journal-archive-YYYY-MM.jsonl; `journal verify` and writing
# stay on the live file. No network, no real projects.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 TZ=UTC DEPLOYS_NOTIFY=0
export DEPLOYS_JOURNAL="$tmp/data/journal.jsonl"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/data"

line() { printf '{"at":"%s","platform":"Vercel","name":"%s","result":"live","detail":""}' "$1" "$2"; }
names() { ./deploys journal export 2>/dev/null | tail -n +2 | cut -d, -f3 | tr -d '"' | paste -sd, -; }

line 2026-03-01T10:00:00Z now-web > "$DEPLOYS_JOURNAL"; echo >> "$DEPLOYS_JOURNAL"
expect "without an archive: the journal alone" "$(names)" "now-web"
expect "without an archive: no copy is made" "$([ -e "$tmp/data/.journal-all.jsonl" ] && echo yes || echo no)" no

# The older month is cut off without its last newline: it must not glue to the next file.
line 2026-01-05T10:00:00Z old-web > "$tmp/data/journal-archive-2026-01.jsonl"
line 2026-02-05T10:00:00Z mid-web > "$tmp/data/journal-archive-2026-02.jsonl"; echo >> "$tmp/data/journal-archive-2026-02.jsonl"
expect "export: archives first, then the journal" "$(names)" "old-web,mid-web,now-web"
expect "wrapped: counts the archived deploys" "$(./deploys wrapped --year 2026 --json 2>/dev/null | grep -c 'old-web')" \
  "$(./deploys wrapped --year 2026 --json 2>/dev/null | grep -c 'now-web')"
expect "report: a month that is only in an archive" "$(./deploys journal report --month 2026-01 2>/dev/null | grep -c 'old-web')" 1
expect "the copy is private" "$(ls -l "$tmp/data/.journal-all.jsonl" | cut -c1-10)" "-rw-------"
expect "audit and compliance read the archives too" "$( (export DEPLOYS_LIB=1; . ./deploys; audit_all journal) | grep -c -- '-web')" 3
expect "journal verify reads the live file only" "$(./deploys journal verify --json 2>/dev/null | jq -r .lines)" 1

rm "$tmp"/data/journal-archive-*.jsonl
expect "archives gone: the journal alone again" "$(names)" "now-web"
expect "archives gone: the copy goes too" "$([ -e "$tmp/data/.journal-all.jsonl" ] && echo yes || echo no)" no

# journal prune: the older lines move to the archive byte for byte, the chain holds over the cut.
pj="$tmp/prune/journal.jsonl"; mkdir -p "$tmp/prune"; : > "$pj"
chain() { local prev=""; [ ! -s "$pj" ] || prev="$(tail -n 1 "$pj" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)"
  jq -nc --arg at "$1" --arg n "$2" --arg h "$prev" '{at:$at, platform:"Vercel", name:$n, result:"live", prevHash:(if $h == "" then null else $h end)}' >> "$pj"; }
chain 2025-05-01T10:00:00Z a; chain 2025-12-31T23:00:00Z b; chain 2026-01-01T00:00:00Z c; chain 2026-03-01T10:00:00Z d
cp "$pj" "$tmp/prune/before"
pr() { DEPLOYS_JOURNAL="$pj" ./deploys journal prune "$@" 2>&1; }
expect "prune --dry-run moves nothing" "$(pr --before 2026-01-01 --dry-run | grep -c 'Would move 2 of 4'):$(cmp -s "$pj" "$tmp/prune/before" && echo same)" "1:same"
pr --before 2026-01-01 >/dev/null; arch="$(echo "$tmp"/prune/journal-archive-*.jsonl)"
expect "prune: the older lines are in the archive, the rest stays" "$(jq -r .name "$arch" | paste -sd, -):$(jq -r .name "$pj" | paste -sd, -)" "a,b:c,d"
expect "prune: byte for byte, so the chain goes on" "$(cat "$arch" "$pj" | cmp -s - "$tmp/prune/before" && echo same)" same
expect "prune: the journal still verifies" "$(DEPLOYS_JOURNAL="$pj" ./deploys journal verify --json | jq -c '[.linked, .broken]')" '[1,[]]'
pr --before 2030-01-01 >/dev/null
expect "prune: the newest line always stays" "$(jq -r .name "$pj" | paste -sd, -)" d
expect "prune without a date is a usage error" "$(pr >/dev/null; echo $?)" 2

# journal head, kept elsewhere, and verify --expect: a rewrite with a fresh chain shows.
h="$(./deploys journal head 2>/dev/null)"
expect "head: a SHA-256" "$(printf '%s' "$h" | grep -cE '^[0-9a-f]{64}$')" 1
expect "verify --expect: the line is there" "$(./deploys journal verify --expect "$h" --json | jq -c .expected.found)" true
mv "$DEPLOYS_JOURNAL" "$tmp/data/journal-archive-2026-03.jsonl"; line 2026-04-01T10:00:00Z new-web > "$DEPLOYS_JOURNAL"; echo >> "$DEPLOYS_JOURNAL"
expect "verify --expect: found in an archive" "$(./deploys journal verify --expect "$h" >/dev/null 2>&1; echo $?)" 0
# A missing hash is the slow case: every line is hashed. Thousands at a time, not one process per line.
mkdir -p "$tmp/count"; real="$(command -v sha256sum || command -v shasum)"; hn="$(basename "$real")"
printf '#!/bin/bash\necho x >> "%s"\nexec "%s" "$@"\n' "$tmp/count/calls" "$real" > "$tmp/count/$hn"; chmod +x "$tmp/count/$hn"
cp "$DEPLOYS_JOURNAL" "$tmp/count/keep"
for i in $(seq 1 300); do line 2026-04-02T10:00:00Z "many-$i"; echo; done >> "$DEPLOYS_JOURNAL"
rc="$(PATH="$tmp/count:$PATH" ./deploys journal verify --expect "$(printf '0%.0s' $(seq 1 64))" >/dev/null 2>&1; echo $?)"
few="$([ "$(wc -l < "$tmp/count/calls")" -lt 20 ] && echo few || wc -l < "$tmp/count/calls")"
expect "verify --expect: a missing hash does not start one hasher per line" "$rc:$few" "1:few"
mv "$tmp/count/keep" "$DEPLOYS_JOURNAL"
rm "$tmp"/data/journal-archive-*.jsonl
expect "verify --expect: a rewritten journal fails" "$(./deploys journal verify --expect "$h" >/dev/null 2>&1; echo $?)" 1
rm "$DEPLOYS_JOURNAL"
expect "verify --expect: a deleted journal fails" "$(./deploys journal verify --expect "$h" >/dev/null 2>&1; echo $?)" 1
expect "verify --expect: not a hash is a usage error" "$(./deploys journal verify --expect abc >/dev/null 2>&1; echo $?)" 2
expect "head: no journal" "$(./deploys journal head --json | jq -c .head)" null
# [dc-task:3028164887] several writers at once (the script; the app holds "<journal>.lock" as a folder).
rm -f "$DEPLOYS_JOURNAL" "$DEPLOYS_JOURNAL.head"
add() { ( DEPLOYS_LIB=1 . ./deploys; journal_add vercel "$1" started "n" ); }
for i in 1 2 3 4 5 6; do ( add "w$i-a"; add "w$i-b" ) >/dev/null 2>&1 & done
wait
expect "at once: every line is there" "$(jq -r .name "$DEPLOYS_JOURNAL" 2>/dev/null | sort -u | wc -l | tr -d ' ')" 12
expect "at once: the chain holds" "$(./deploys journal verify >/dev/null 2>&1; echo $?)" 0
expect "at once: no lock is left" "$([ -e "$DEPLOYS_JOURNAL.lock" ] && echo yes || echo no)" no
# A fresh folder lock is the app's: waited for, never taken; the line is written anyway and the run says so.
mkdir "$DEPLOYS_JOURNAL.lock"
said="$(add while-app-holds 2>&1)"
expect "app's lock: not stolen" "$([ -d "$DEPLOYS_JOURNAL.lock" ] && echo kept || echo gone)" kept
expect "app's lock: the line is written anyway" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r .name)" while-app-holds
case "$said" in *"history is locked"*) ok "app's lock: said" ;; *) fail "app's lock: said" "$said" ;; esac
rmdir "$DEPLOYS_JOURNAL.lock"

[ "$fails" = 0 ] && echo "All passed." || { echo "$fails failed."; exit 1; }
