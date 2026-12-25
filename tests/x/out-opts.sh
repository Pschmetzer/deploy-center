#!/bin/bash
# --jq, --fields, --output-file and --plain for every command (lib/outopts.sh), and tables on a narrow terminal.
# No network. Run: bash tests/x/out-opts.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
printf '%s\n' '{"at":"2026-01-02T03:04:05Z","platform":"Vercel","name":"web","result":"failed","seconds":null,"detail":"--plain","prevHash":null}' > "$DEPLOYS_JOURNAL"
n="$(cli providers --json | jq length)"

# --- --jq ---
expect "--jq: text without quotes" "$(cli providers --jq '.[] | select(.id == "render") | .label')" "Render"
expect "--jq=<filter>, and an explicit --json changes nothing" "$(cli providers --json --jq=length)" "$n"
out="$(cli providers --jq '.[' 2>&1)"; rc=$?
expect "--jq: a wrong filter is a usage error" "$rc" 2
has "--jq: and says so without a temp path" "$out" "Error: --jq:"
case "$out" in *"$TMPDIR"*|*deploys.*out*) fail "--jq: no temp path in the message" "$out" ;; *) ok "--jq: no temp path in the message" ;; esac
expect "--jq without a value is a usage error" "$(cli providers --jq >/dev/null 2>&1; echo $?)" 2
expect "--jq alone asks which command" "$(cli --jq . 2>&1 | grep -c 'Which command')" 1

# --- --fields ---
expect "--fields: only these, in this order" "$(cli providers --fields label,id | jq -c '.[0] | keys_unsorted')" '["label","id"]'
expect "--fields, then --jq" "$(cli providers --fields id --jq '.[0] | keys | join(",")')" "id"
out="$(cli providers --fields id,nope 2>&1)"; rc=$?
expect "--fields: an unknown field is a usage error" "$rc" 2
has "--fields: and the message names the ones there are" "$out" "no field nope; there are: "
expect "--fields: an odd list is refused" "$(cli providers --fields 'id,,label' >/dev/null 2>&1; echo $?)" 2

# --- --output-file ---
echo old > "$tmp/out.json"; chmod 644 "$tmp/out.json"
expect "--output-file: nothing on the screen" "$(cli providers --fields id --output-file "$tmp/out.json")" ""
expect "--output-file: the answer is in the file" "$(jq length "$tmp/out.json")" "$n"
expect "--output-file: readable for you only" "$(stat -c %a "$tmp/out.json" 2>/dev/null || stat -f %Lp "$tmp/out.json")" 600
expect "--output-file: no half file left next to it" "$(find "$tmp" -maxdepth 1 -name '.deploys-out.*' | wc -l | tr -d ' ')" 0
echo old > "$tmp/keep.json"
cli changed --output-file "$tmp/keep.json" --min-age nonsense >/dev/null 2>&1; rc=$?
expect "--output-file: a command that fails leaves the old file" "$([ "$rc" != 0 ] && cat "$tmp/keep.json")" old
expect "--output-file: a folder that is not there" "$(cli providers --output-file "$tmp/no/x.json" >/dev/null 2>&1; echo $?)" 2
# The exit code of the command stays: failing answers 1 while a project fails.
cli failing --json > "$tmp/f1"; r1=$?; cli failing --output-file "$tmp/f2"; r2=$?
expect "the exit code of the command stays" "$r2" "$r1"
expect "and the file has the same answer" "$(jq -cS . "$tmp/f2")" "$(jq -cS . "$tmp/f1")"

# --- what is text stays text ---
expect "a command without a JSON answer says so" "$(cli completion zsh --jq . 2>&1 | grep -c 'has no JSON answer')" 1
cli note web "--plain" >/dev/null 2>&1
expect "a note may be called --plain" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.detail')" "--plain"
expect "the value of another option is no option" "$( . lib/outopts.sh; VALUE_FLAGS="--grep"; out_opts logs web --grep --plain; echo same)" same

# --- --plain ---
p="$(cli providers --plain)"
expect "--plain: one line per row, no header" "$(printf '%s\n' "$p" | wc -l | tr -d ' ')" "$n"
expect "--plain: tabs, no padding" "$(printf '%s\n' "$p" | awk -F'\t' '$1 == "render" {print $2}')" "Render"
expect "--plain with --jq is refused" "$(cli providers --plain --jq . >/dev/null 2>&1; echo $?)" 2
# shellcheck source=../../lib/outopts.sh
. lib/outopts.sh
expect "--plain: colours go" "$(printf 'NAME\tSTATE\nweb\t\033[31mfailed\033[0m\n' | table_plain)" "$(printf 'web\tfailed')"
expect "--plain: a table without a header keeps its first row" "$(printf 'web\tready\napi\tfailed\n' | table_plain | wc -l | tr -d ' ')" 2

# --- a narrow terminal ---
row="$(printf 'my-long-project-name\tready\tfix: a very long commit message that never fits here')"
f="$(printf '%s\n' "$row" | table_fit 50)"
expect "narrow: the widest cell is cut, the name stays" "$(printf '%s' "$f" | cut -f1,2)" "$(printf 'my-long-project-name\tready')"
expect "narrow: and the line fits" "$(printf '%s' "$f" | jq -Rr 'split("\t") | (map(length) | add) + 4')" 50
expect "narrow: a cut cell says so" "$(printf '%s' "$f" | jq -Rr '.[-1:]')" "…"
expect "narrow: umlauts are cut as letters" "$(printf 'web\tÄÖÜäöüßÄÖÜäöüß\n' | table_fit 15 | jq -Rr 'split("\t")[1]')" "ÄÖÜäöüßÄÖ…"
expect "wide enough: nothing changes" "$(printf '%s\n' "$row" | table_fit 200)" "$row"
expect "a pipe has no width: nothing is cut" "$(COLUMNS=50 table_width)" ""
t="$(COLUMNS=60 DEPLOYS_TABLE_FIT=1 cli providers | awk '{ if (length($0) > m) m = length($0) } END { print (m <= 62) }')"
expect "a table of a command fits the terminal" "$t" 1

echo
[ "$fails" = 0 ] && echo "All output option tests passed." || { echo "$fails failed."; exit 1; }
