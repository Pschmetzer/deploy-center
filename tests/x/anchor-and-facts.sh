#!/bin/bash
# journal-anchor (lib/x-journal-anchor.sh) and the site's facts.json.
# Fakes only, no network. Run: bash tests/x/anchor-and-facts.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
sha() { { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1; }

# --- journal-anchor ---
write_journal() {  # write_journal <first name>: three linked lines
  local i l h=""; : > "$DEPLOYS_JOURNAL"
  for i in "$1" two three; do
    l="{\"at\":\"2026-12-01T10:00:00Z\",\"platform\":\"Fake\",\"name\":\"$i\",\"result\":\"live\"${h:+,\"prevHash\":\"$h\"}}"
    printf '%s\n' "$l" >> "$DEPLOYS_JOURNAL"; h="$(printf '%s\n' "$l" | sha)"
  done
}
write_journal one
a="$(cli journal-anchor --json | jq -r .sha256)"
expect "the hash is the one of the newest line" "$a,$(cli journal-anchor --json | jq .lines)" "$(tail -n 1 "$DEPLOYS_JOURNAL" | sha),3"
has "said with the way back" "$(cli journal-anchor)" "deploys journal-anchor check $a"
out="$(cli journal-anchor check "$a")"; expect "a kept hash holds" "$?" "0"; has "and says so" "$out" "nothing before it was changed"
printf '{"at":"2026-12-02T10:00:00Z","platform":"Fake","name":"four","result":"live","prevHash":"%s"}\n' "$a" >> "$DEPLOYS_JOURNAL"
cli journal-anchor check "$a" >/dev/null; expect "and still holds after a new line" "$?" "0"
write_journal other
cli journal verify >/dev/null 2>&1; expect "a journal written anew passes verify" "$?" "0"
out="$(cli journal-anchor check "$a")"; expect "but not the kept hash" "$?" "1"; has "and it is said" "$out" "written anew"
write_journal one; mv "$DEPLOYS_JOURNAL" "$tmp/journal-archive-2026.jsonl"; write_journal later
expect "a line in an archive counts" "$(cli journal-anchor check "$a" --json)" '{"found":true,"chainOk":true,"archived":true}'
rm "$tmp/journal-archive-2026.jsonl"
write_journal one; b="$(cli journal-anchor --json | jq -r .sha256)"; sed 's/"two"/"zwo"/' "$DEPLOYS_JOURNAL" > "$tmp/j"; cat "$tmp/j" > "$DEPLOYS_JOURNAL"
expect "a changed line before it: the chain is broken" "$(cli journal-anchor check "$b" --json; echo "$?")" '{"found":true,"chainOk":false,"archived":false}
1'
cli journal-anchor check abc >/dev/null 2>&1; expect "something that is no hash: usage" "$?" "2"

# --- facts.json (scripts/build-docs.py) ---
f="$(python3 -c '
import importlib.util, json
s = importlib.util.spec_from_file_location("b", "scripts/build-docs.py"); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(json.dumps(m.facts("1.2.3")))')"
expect "facts: every provider file but the hook is a host" "$(jq -r '[.hosts[].id] | join(" ")' <<<"$f")" "$(cd providers && for p in *.sh; do [ "$p" = hook.sh ] || printf '%s\n' "${p%.sh}"; done | paste -sd ' ' -)"
expect "facts: count and version" "$(jq -c '[.version, .hostCount == (.hosts | length), (.hosts | all(.name != "" and (.can | has("off"))))]' <<<"$f")" '["1.2.3",true,true]'

echo
[ "$fails" = 0 ] && echo "All tests of journal-anchor and facts.json passed." || { echo "$fails failed."; exit 1; }
