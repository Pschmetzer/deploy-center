# shellcheck shell=bash
# lib/x-journal-anchor.sh — `deploys journal-anchor`: a short proof of what the journal says today, to keep somewhere else.
#
#   deploys journal-anchor [--json]           the SHA-256 of the newest line, how many lines there are, and when
#   deploys journal-anchor check <sha256>     is the line with that hash still there, unchanged? (exit 1: no)
#
# `journal verify` finds a changed or removed line, not a file that was written anew from the start with a new chain. A hash
# you kept elsewhere (a mail, a ticket, a signed commit) does: every line before it is part of it. Lines the app moved to an
# archive are looked for there. Reads only, sends nothing.
# Sourced by deploys; uses journal_all_file or DEPLOYS_JOURNAL (journal_file_v), journal_links, journal_verify_main, die, die_usage, json.
# x-command: journal-anchor | the hash of the newest journal line to keep elsewhere, and whether a kept one still holds (exit 1: no) | deploys journal-anchor [--json] | check <sha256>

x_journal_anchor_main() {
  local u="Usage: deploys journal-anchor [--json] | check <sha256>" jf h r n f where="" chain=0
  jf="$DEPLOYS_JOURNAL"
  [ -s "$jf" ] || die "There is no journal yet ($jf)."
  case "${1:-}" in
    "")
      h="$(tail -n 1 "$jf" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)"; n="$(wc -l < "$jf" | tr -d ' ')"
      [[ "$h" =~ ^[0-9a-f]{64}$ ]] || die "No sha256sum or shasum here."
      if [ "${json:-0}" = 1 ]; then jq -nc --arg h "$h" --argjson n "$n" '{sha256:$h, lines:$n, at:(now | floor | todate)}'
      else echo "$h  ($n lines, $(date -u +%Y-%m-%dT%H:%MZ)). Keep it outside this machine; later: deploys journal-anchor check $h"; fi ;;
    check)
      h="$(printf '%s' "${2:-}" | tr 'A-F' 'a-f')"; { [ $# = 2 ] && [[ "$h" =~ ^[0-9a-f]{64}$ ]]; } || die_usage "$u"
      for f in "$jf" "$(dirname "$jf")"/journal-archive-*.jsonl; do
        [ -f "$f" ] || continue
        r="$(journal_links "$f" "$h")" || die "This check needs perl with Digest::SHA."
        [ "${r##*|}" != 1 ] || { where="$f"; break; }
      done
      ( json=0; journal_verify_main "$jf" ) >/dev/null 2>&1 || chain=1
      if [ "${json:-0}" = 1 ]; then jq -nc --arg w "$where" --argjson c "$([ "$chain" = 0 ] && echo true || echo false)" '{found:($w != ""), chainOk:$c, archived:($w | test("journal-archive-"))}'
      elif [ -z "$where" ]; then echo "The line with this hash is not in the journal any more: the journal was changed or written anew since."
      elif [ "$chain" != 0 ]; then echo "The line is there, but the chain has a broken place: deploys journal verify"
      else echo "The line is there and the chain holds: nothing before it was changed."; fi
      { [ -n "$where" ] && [ "$chain" = 0 ]; } || return 1 ;;
    *) die_usage "$u" ;;
  esac
}
