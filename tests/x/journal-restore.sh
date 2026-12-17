#!/bin/bash
# deploys journal restore (lib/insights.sh): a copy back in place; only --yes writes, after a copy of the journal now.
. "$(dirname "$0")/lib.sh"
sha() { { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1; }
line() { printf '{"at":"2026-12-0%sT10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":null,"detail":"","prevHash":%s}' "$1" "$2"; }
cli journal restore >/dev/null 2>&1; expect "no file: exit 2" "$?" "2"
has "no copy yet" "$(cli journal restore latest 2>&1)" "No copy in"
l1="$(line 1 null)"; l2="$(line 2 "\"$(printf '%s\n' "$l1" | sha)\"")"
printf '%s\n%s\n' "$l1" "$l2" > "$DEPLOYS_JOURNAL"
cli journal backup >/dev/null 2>&1
dir="$DEPLOYS_CONFIG/backups"; f="$(cd "$dir" && echo journal-*.jsonl)"
# the journal goes on (and a line is lost by mistake)
printf '%s\n' "$(line 3 null)" > "$DEPLOYS_JOURNAL"
before="$(cat "$DEPLOYS_JOURNAL")"
out="$(cli journal restore latest 2>&1)"; rc=$?
has "the copy" "$out" "the copy: 2 line(s), chain holds"
has "what would be gone" "$out" "1 of them are not in the copy"
has "nothing changed" "$out" "Nothing was changed"
expect "exit 0" "$rc" "0"
expect "the journal is the same" "$(cat "$DEPLOYS_JOURNAL")" "$before"
has "by its name" "$(cli journal restore "$f" 2>&1)" "the copy: 2 line(s)"
has "by its path" "$(cli journal restore "$dir/$f" 2>&1)" "the copy: 2 line(s)"
out="$(cli journal restore latest --yes 2>&1)"; rc=$?
has "restored" "$out" "Restored the journal"
expect "exit 0 with --yes" "$rc" "0"
expect "the same bytes" "$(cmp -s "$DEPLOYS_JOURNAL" "$dir/$f" && echo same)" "same"
expect "the journal before was kept" "$(cat "$dir"/journal-* | grep -c '2026-12-03')" "1"
expect "the chain holds" "$(cli journal verify --json | jq '.broken | length')" "0"
# not a journal
echo 'not json' > "$tmp/bad.jsonl"
has "not a journal" "$(cli journal restore "$tmp/bad.jsonl" --yes 2>&1)" "is not a journal"
expect "unchanged" "$(cmp -s "$DEPLOYS_JOURNAL" "$dir/$f" && echo same)" "same"
# a broken chain: refused, unless --allow-broken
printf '%s\n%s\n' "$(line 1 null | sed 's/shop/shoq/')" "$l2" > "$tmp/broken.jsonl"
out="$(cli journal restore "$tmp/broken.jsonl" --yes 2>&1)"; rc=$?
has "a broken chain is refused" "$out" "does not hold"
expect "exit 1" "$rc" "1"
has "--allow-broken" "$(cli journal restore "$tmp/broken.jsonl" --yes --allow-broken 2>&1)" "Restored the journal"
has "the broken copy is in" "$(cat "$DEPLOYS_JOURNAL")" "shoq"
cli journal restore a b >/dev/null 2>&1; expect "two files: exit 2" "$?" "2"
# R37: the journal of now is broken (the main reason to restore): its copy is made as …-broken and the restore goes on
out="$(cli journal restore "$dir/$f" --yes 2>&1)"; rc=$?
has "R37: a broken journal of now is restored all the same" "$out" "Restored the journal"
expect "R37: exit 0" "$rc" "0"
expect "R37: the broken journal of before was kept" "$(set -- "$dir"/*-broken.jsonl; [ -e "$1" ] && echo "$#")" "1"
expect "R37: the good copy is back" "$(cmp -s "$DEPLOYS_JOURNAL" "$dir/$f" && echo same)" "same"
exit "$fails"
