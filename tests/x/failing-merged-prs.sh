#!/bin/bash
# A merged or closed pull request fails no more.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$DEPLOYS_CONFIG" "$tmp/bin"; export DEPLOYS_JOURNAL="$tmp/journal.jsonl"
printf '#!/bin/bash\n[ "$3" = 2 ] && echo MERGED || echo OPEN\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
e() { printf '{"at":"2026-01-0%sT00:00:00Z","platform":"github","name":"o/r#%s","result":"%s","detail":"d"}\n' "$1" "$2" "$3"; }
{ e 1 1 failed; e 2 1 resolved; e 1 2 failed; e 1 3 failed; } > "$DEPLOYS_JOURNAL"
expect "only the open one" "$(PATH="$tmp/bin:$PATH" cli failing --all --json | jq -r '[.projects[].name]|join(",")')" "o/r#3"
exit "$fails"
