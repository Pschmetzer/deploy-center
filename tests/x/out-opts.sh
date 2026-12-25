#!/bin/bash
# --jq, --fields and --output-file for every command (lib/outopts.sh), and tables on a narrow terminal.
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

fx="$(cli list --json 2>/dev/null | jq length)"
expect "list keeps its own --fields, also with --jq and as --fields=" "$(cli list --fields=name,nope --jq 'length' 2>/dev/null)" "$fx"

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

# A host that could not be read: the answer is half of it, so the old file stays. Without a file the rest is still printed.
( DEPLOYS_LIB=1; . ./deploys 2>/dev/null; set +e; enabled_providers() { echo render; }; render_ready() { :; }; SELF=false
  DEPLOYS_OUT_PARTIAL="$tmp/mark" all_json ) > "$tmp/half" 2>/dev/null
expect "a host that was not read leaves its mark" "$([ -e "$tmp/mark" ] && jq -c . "$tmp/half")" "[]"
printf '#!/bin/sh\n[ -z "$PART" ] || : > "$DEPLOYS_OUT_PARTIAL"\necho "[1]"; exit 1\n' > "$tmp/half.sh"; chmod +x "$tmp/half.sh"
oj() { ( . lib/outopts.sh; SELF="$tmp/half.sh"; out_json "" "" "$1" changed ) 2>&1; echo "rc=$?"; }
expect "--output-file: half an answer leaves the old file and says so" "$(PART=1 oj "$tmp/keep.json" | tr '\n' ' ')$(cat "$tmp/keep.json")" "$tmp/keep.json was not written: not everything could be read. rc=1 old"
expect "without a file it is printed" "$(PART=1 oj "" | tr '\n' ' ')" "[1] rc=1 "
expect "--output-file: exit 1 with a whole answer is written" "$(PART="" oj "$tmp/whole.json")$(cat "$tmp/whole.json")" "rc=1[1]"

# --- what is text stays text ---
expect "a command without a JSON answer says so" "$(cli completion zsh --jq . 2>&1 | grep -c 'has no JSON answer')" 1
cli note web "--plain" >/dev/null 2>&1
expect "a note may be called --plain" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.detail')" "--plain"
cli --json note web "--jq" >/dev/null 2>&1
expect "also with an option before the command" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.detail')" "--jq"
cli --ticket OPS-123 --json note web "--output-file" >/dev/null 2>&1
expect "and after --ticket with its value" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.detail')" "--output-file"
cli --one web note web "--fields" >/dev/null 2>&1
expect "and after --one with its value" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -r '.detail')" "--fields"
expect "and after an option that keeps its value" "$( . lib/outopts.sh; VALUE_FLAGS="--reason"; out_opts --reason why note web --jq; echo same)" same
expect "--force with a reason, then list: its own --fields stay" "$( . lib/outopts.sh; out_json() { echo "$*"; }; out_opts --force why list --fields a --jq .)" ".   --force why list --fields a"
expect "the value of another option is no option" "$( . lib/outopts.sh; VALUE_FLAGS="--grep"; out_opts logs web --grep --plain; echo same)" same

# --- --plain ---
p="$(cli providers --plain)"
expect "--plain: one line per row, no header" "$(printf '%s\n' "$p" | wc -l | tr -d ' ')" "$n"
expect "--plain: tabs, no padding" "$(printf '%s\n' "$p" | awk -F'\t' '$1 == "render" {print $2}')" "Render"
expect "--plain with --jq is refused" "$(cli providers --plain --jq . >/dev/null 2>&1; echo $?)" 2
# shellcheck source=../../lib/outopts.sh
. lib/outopts.sh

# --- a narrow terminal ---
row="$(printf 'my-long-project-name\tready\tfix: a very long commit message that never fits here')"
f="$(printf '%s\n' "$row" | table_fit 50)"
expect "narrow: the widest cell is cut, the name stays" "$(printf '%s' "$f" | cut -f1,2)" "$(printf 'my-long-project-name\tready')"
expect "narrow: and the line fits" "$(printf '%s' "$f" | jq -Rr 'split("\t") | (map(length) | add) + 4')" 50
expect "narrow: a cut cell says so" "$(printf '%s' "$f" | jq -Rr '.[-1:]')" "…"
expect "narrow: umlauts are cut as letters" "$(printf 'web\tÄÖÜäöüßÄÖÜäöüß\n' | table_fit 15 | jq -Rr 'split("\t")[1]')" "ÄÖÜäöüßÄÖ…"
expect "wide enough: nothing changes" "$(printf '%s\n' "$row" | table_fit 200)" "$row"
expect "a pipe has no width: nothing is cut" "$(COLUMNS=50 table_width)" ""
# At a real terminal (a pty of 60 columns), and the same through a pipe.
tt="$(python3 - "$tmp/pty" <<'PY'
import fcntl, os, pty, struct, sys, termios
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 60, 0, 0))
    os.environ.pop("COLUMNS", None)
    os.environ["DEPLOYS_PAGER"] = "cat"
    os.execvp("bash", ["bash", "-c", 'DEPLOYS_LIB=1 . ./deploys 2>/dev/null; printf "name\\t%0100d\\n" 1 | table; printf "name\\t%0100d\\n" 1 | table | cat'])
out = b""
while True:
    try: b = os.read(fd, 4096)
    except OSError: break
    if not b: break
    out += b
os.waitpid(pid, 0)
print(" ".join(str(len(l)) for l in out.decode().replace("\r", "").splitlines() if l.startswith("name")))
PY
)"
expect "a terminal cuts to its width, a pipe does not" "$tt" "60 106"
t="$(COLUMNS=60 DEPLOYS_TABLE_FIT=1 cli providers | awk '{ if (length($0) > m) m = length($0) } END { print (m <= 62) }')"
expect "a table of a command fits the terminal" "$t" 1

echo
[ "$fails" = 0 ] && echo "All output option tests passed." || { echo "$fails failed."; exit 1; }
