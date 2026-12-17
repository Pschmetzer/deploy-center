#!/bin/bash
# No test may touch the real history or config, and every suite sources tests/isolate.sh.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

missing=""
for f in tests/*.sh tests/providers/*.sh tests/x/*.sh integrations/tests/*.sh; do
  [ "$f" = tests/isolate.sh ] && continue
  grep -qE '^\. .*/(isolate|lib)\.sh"' "$f" || missing="$missing $f"
done
expect "every suite sources the isolation" "$missing" ""

me="$(eval "printf '%s' ~$(id -un)")"
where() { env -u DEPLOYS_JOURNAL HOME="$me" DEPLOYS_CONFIG="$1" DEPLOYS_LIB=1 bash -c '. ./deploys; journal_file; echo "$CONFIG_DIR"' 2>&1; }
expect "a test run keeps the history in its config folder" "$(where "$tmp/config" | head -1)" "$tmp/config/journal.jsonl"
expect "the real config folder is not used" "$(where "$me/.config/deploys" | grep -cF "$me/.config/deploys")" "0"
out="$(DEPLOYS_JOURNAL="$me/Library/Application Support/app.deploycenter.mac/journal.jsonl" cli version 2>&1)"; rc=$?
# HOME is the test's own here, so REAL_HOME still has to catch the real file.
expect "pointing a test at the real history stops it" "$rc:$(echo "$out" | grep -c 'must not write the real history')" "1:1"
exit "$fails"
