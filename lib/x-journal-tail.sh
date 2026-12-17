# shellcheck shell=bash
# lib/x-journal-tail.sh — `deploys journal-tail`: read the journal live, like `tail -f`, one line per entry, in colour,
# with filters (IDEEN-NEU #191). For a second screen or a team monitor. Reads only; starts nothing.
#
#   deploys journal-tail [--project <p>] [--result <r>] [--lines 20] [--no-follow]
#
# Shows the last --lines entries, then follows the file (it also follows a journal that is shortened or replaced).
# --no-follow prints and ends (for scripts and tests). Colour only on a terminal and without NO_COLOR.
# Sourced by deploys; uses journal_file, die_usage.
# x-command: journal-tail | read the journal live like tail -f: one coloured line per entry, filter by project or result | deploys journal-tail [--project <p>] [--result <r>] [--lines 20] [--no-follow]

# jtail_fmt <project> <result> <colour 0|1>: stdin is journal lines; prints "HH:MM:SS result platform/name detail".
jtail_fmt() {
  jq -rR --unbuffered --arg p "$1" --arg r "$2" --argjson c "$3" '
    def clean: tostring | gsub("[\u0000-\u001f\u007f]"; " ") | .[0:200];
    def col($res): if $c == 0 then "" elif $res == "failed" then "\u001b[31m" elif $res == "live" then "\u001b[32m" elif $res == "rollback" then "\u001b[33m" else "\u001b[2m" end;
    (fromjson? // empty) | select(type == "object")
    | select($p == "" or ((.name // "") | tostring) == $p) | select($r == "" or ((.result // "") | tostring) == $r)
    | ((.result // "?") | clean) as $res
    | "\(col($res))\((.at // "") | clean | .[11:19])  \($res)  \((.platform // "?") | clean)/\((.name // "?") | clean)  \((.detail // "") | clean)\(if $c == 1 then "\u001b[0m" else "" end)"'
}

x_journal_tail_main() {
  local proj="" res="" n=20 follow=1 colour=0 jf
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --project) [ -n "${2:-}" ] || die_usage "--project takes a name"; proj="$2"; shift ;;
      --result) [ -n "${2:-}" ] || die_usage "--result takes a result (live, failed, rollback ...)"; res="$2"; shift ;;
      --lines) [[ "${2:-}" =~ ^[0-9]{1,4}$ ]] || die_usage "--lines takes a number"; n="$2"; shift ;;
      --no-follow) follow=0 ;;
      *) die_usage "Unknown option $1. Usage: deploys journal-tail [--project <p>] [--result <r>] [--lines 20] [--no-follow]" ;;
    esac
    shift
  done
  [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && colour=1
  jf="$(journal_file)"
  if [ "$follow" = 0 ]; then
    [ -s "$jf" ] || { echo "No journal yet."; return 0; }
    tail -n 2000 "$jf" | jtail_fmt "$proj" "$res" "$colour" | tail -n "$n"
    return 0
  fi
  # The newest --lines of the filtered tail first, then everything that is appended (-F: follows a replaced file).
  [ -s "$jf" ] && { tail -n 2000 "$jf" | jtail_fmt "$proj" "$res" "$colour" | tail -n "$n"; }
  tail -n 0 -F "$jf" 2>/dev/null | jtail_fmt "$proj" "$res" "$colour"
}
