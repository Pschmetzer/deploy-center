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

# `deploys journal archive [--keep 500] [--yes]`: all but the newest lines move to journal-archive-YYYY-MM.jsonl beside the
# journal, as the app does it (Journal.trim). Byte for byte, so the hash chain stays; the reading commands count both. Nothing
# leaves the journal before it is in the archive. Without --yes it only says what would move.
journal_archive_main() {
  local keep=500 yes="" f n move arch d t u="Usage: deploys journal archive [--keep 500] [--yes]"
  while [ $# -gt 0 ]; do
    case "$1" in
      --keep) case "${2:-}" in ''|*[!0-9]*|0*|????????*) die_usage "--keep takes a number of lines, 1 or more" ;; esac; keep="$2"; shift ;;
      --yes) yes=1 ;;
      *) die_usage "Unknown option $1. $u" ;;
    esac
    shift
  done
  f="$(journal_file)"; [ -s "$f" ] || { echo "No journal yet."; return 0; }
  [ -z "$yes" ] || file_lock "$f" 30 || { sleep 1; file_lock "$f" 30; } || die "The journal is locked by another run; nothing was moved. Try again."
  n="$(awk 'END { print NR }' "$f")"; move=$((n - keep)); d="$(dirname "$f")"; arch="$d/journal-archive-$(date +%Y-%m).jsonl"
  if [ "$move" -le 0 ]; then [ -z "$yes" ] || file_unlock "$f"; echo "The journal has $n lines: nothing to move (--keep $keep)."; return 0; fi
  if [ -z "$yes" ]; then echo "Would move the $move oldest of $n lines to $arch. Run again with --yes."; return 0; fi
  if [ -L "$arch" ]; then file_unlock "$f"; die "$arch is a symbolic link; nothing was moved."; fi
  t="$(umask 077; mktemp "$d/.journal.XXXXXX")" || { file_unlock "$f"; die "Could not write in $d; nothing was moved."; }
  # awk ends a cut-off last line. The archive is written whole into a new file, then moved: never half an archive.
  if { { [ ! -f "$arch" ] || awk 1 "$arch"; } && awk -v m="$move" 'NR <= m' "$f"; } > "$t" && mv -f "$t" "$arch" \
    && t="$(umask 077; mktemp "$d/.journal.XXXXXX")" && awk -v m="$move" 'NR > m' "$f" > "$t" && mv -f "$t" "$f"; then
    file_unlock "$f"; echo "Moved $move lines to $arch; $keep stay in the journal."
  else rm -f "$t"; file_unlock "$f"; die "Could not move the lines ($d: the disk may be full); no line was lost."; fi
}
