# shellcheck shell=bash
# lib/x-journal-all.sh — the whole history for the commands that read it. The app keeps only the last few hundred lines
# in journal.jsonl and moves the rest to journal-archive-YYYY-MM.jsonl beside it (app/Journal.swift).
# Sourced by deploys; uses journal_file.

# journal_all_file: the file a reading command opens. Without an archive that is the journal itself, else a private copy
# of the archives (by month) and the journal in one, written again on each call. Writing, `journal verify` and the backup
# stay on journal_file: the hash chain is the live file's.
journal_all_file() {
  local f d all tmp="" p; f="$(journal_file)"; d="$(dirname "$f")"; all="$d/.journal-all.jsonl"
  local parts=()
  for p in "$d"/journal-archive-*.jsonl; do [ ! -f "$p" ] || parts+=("$p"); done
  if [ "${#parts[@]}" = 0 ]; then rm -f "$all" 2>/dev/null || true; echo "$f"; return 0; fi
  [ ! -f "$f" ] || parts+=("$f")
  # awk 1: a file cut off without its last newline must not glue its line to the next file's first one.
  if tmp="$(mktemp "$all.XXXXXX" 2>/dev/null)" && awk 1 "${parts[@]}" > "$tmp" && mv -f "$tmp" "$all"; then echo "$all"; return 0; fi
  [ -z "$tmp" ] || rm -f "$tmp"
  echo "Warning: the older history could not be read in; only $f counts" >&2
  echo "$f"
}
