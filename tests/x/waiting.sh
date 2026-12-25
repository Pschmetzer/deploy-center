#!/bin/bash
# deploys waiting (lib/x-waiting.sh): the report from the JSON of `changed`, and the exit code it keeps.
. "$(dirname "$0")/lib.sh"
die() { echo "Error: $*" >&2; exit 1; }
. lib/x-waiting.sh
eval "$(sed -n -e '/^real_path() {/,/^}/p' -e '/^atomic_write() {/,/^}/p' deploys)"
rows='[{"name":"shop","platform":"fake","repo":"acme/shop","pendingCommits":2,"risk":{"level":"green","reasons":[]},"pendingList":[{"n":7,"title":"fix: @someone see https://example.test <!channel> [x](y)"}]},
 {"name":"api","platform":"fake","repo":"acme/api","pendingCommits":null,"risk":{"level":"red","reasons":[{"level":"red","text":"a migration"}]},"pendingList":null}]'
out="$(waiting_report <<<"$rows")"
has "the count of projects" "$out" "2 projects."
expect "red comes first" "$(grep '^## ' <<<"$out" | head -n 1)" "## api (fake)"
has "the risk and its reason" "$out" "commits not counted, risk: red (a migration)"
has "the pull request names its repository" "$out" "#7)"
expect "no mention survives" "$(grep -c '@someone' <<<"$out")" "0"
expect "no link survives" "$(grep -c 'https://' <<<"$out")" "0"
expect "no tag survives" "$(grep -c '<!channel' <<<"$out")" "0"
has "brackets are escaped" "$out" '\[x\]'
has "nothing waiting" "$(waiting_report <<<'[]')" "Nothing is waiting."

fake="$tmp/fake"; printf '#!/bin/bash\necho "[]"\nexit 1\n' > "$fake"; chmod +x "$fake"
out="$(SELF="$fake" x_waiting_main)"; expect "exit code of changed is kept" "$?" "1"
has "and the report says it is incomplete" "$out" "could not be read"
printf '#!/bin/bash\necho "[]"\n' > "$fake"
SELF="$fake" x_waiting_main --out "$tmp/r.md" >/dev/null; expect "--out: exit 0" "$?" "0"
has "--out: the file" "$(cat "$tmp/r.md")" "# Waiting to go live"
printf '#!/bin/bash\necho '"'"'%s'"'"'\n' "$(jq -c . <<<"$rows")" > "$fake"
expect "--json: riskiest first, rows as changed gives them" "$(json=1 SELF="$fake" x_waiting_main | jq -c '[.[].name]')" '["api","shop"]'
cli waiting --bad >/dev/null 2>&1; expect "unknown option: exit 2" "$?" "2"
exit "$fails"
