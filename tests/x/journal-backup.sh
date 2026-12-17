#!/bin/bash
# deploys journal backup (lib/insights.sh): a checked copy of the journal; a broken chain is said and named.
. "$(dirname "$0")/lib.sh"
sha() { { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1; }
line() { printf '{"at":"2026-12-0%sT10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":null,"detail":"","prevHash":%s}' "$1" "$2"; }
has "no journal" "$(cli journal backup)" "No journal yet"
l1="$(line 1 null)"; l2="$(line 2 "\"$(printf '%s\n' "$l1" | sha)\"")"
printf '%s\n%s\n' "$l1" "$l2" > "$DEPLOYS_JOURNAL"
expect "the chain is whole" "$(cli journal verify --json | jq '.broken | length')" "0"
out="$(cli journal backup 2>&1)"; rc=$?
has "a copy" "$out" "Backed up the journal (2 lines)"
expect "exit 0" "$rc" "0"
dir="$DEPLOYS_CONFIG/backups"; f="$(cd "$dir" && echo journal-*.jsonl)"
expect "the same bytes" "$(cmp -s "$DEPLOYS_JOURNAL" "$dir/$f" && echo same)" "same"
expect "the copy is 0600" "$(stat -c %a "$dir/$f" 2>/dev/null || stat -f %Lp "$dir/$f")" "600"
has "unchanged: no new copy" "$(cli journal backup)" "no new copy"
# a changed line breaks the chain: backed up, named, exit 1
printf '%s\n%s\n' "$(line 1 null | sed 's/shop/shoq/')" "$l2" > "$DEPLOYS_JOURNAL"
out="$(cli journal backup 2>&1)"; rc=$?
has "a broken chain is said" "$out" "the chain of the journal is broken"
expect "exit 1" "$rc" "1"
expect "the name says so" "$(cd "$dir" && ls -1 | awk '/-broken\.jsonl/{n++} END{print n+0}')" "1"
for i in 3 4 5; do printf '%s\n' "$(line $i null)" >> "$DEPLOYS_JOURNAL"; cli journal backup --keep 2 >/dev/null 2>&1; done
expect "--keep 2" "$(cd "$dir" && ls -1 journal-* | wc -l | tr -d ' ')" "2"
cli journal backup --dir "$tmp/else" >/dev/null 2>&1
expect "--dir" "$(cd "$tmp/else" && ls -1 journal-* | wc -l | tr -d ' ')" "1"
cli journal backup --keep x >/dev/null 2>&1; expect "--keep x: exit 2" "$?" "2"
# --keep only ever removes its own copies: other files in the folder stay, spaces in their names or not
: > "$dir/journal-my notes.jsonl"; : > "$dir/notes.txt"
printf '%s\n' "$(line 6 null)" >> "$DEPLOYS_JOURNAL"; cli journal backup --keep 1 >/dev/null 2>&1
expect "--keep 1 leaves foreign files" "$([ -f "$dir/journal-my notes.jsonl" ] && [ -f "$dir/notes.txt" ] && echo kept)" "kept"
expect "--keep 1: one copy of its own" "$(cd "$dir" && ls -1 journal-20*-*-*-*.jsonl | wc -l | tr -d ' ')" "1"
exit "$fails"
