# shellcheck shell=bash
# lib/x-backlog-check.sh — `deploys backlog-check`: compare an idea list with the commands this checkout already has.
#
#   deploys backlog-check <file> [--root <dir>] [--json]
#
# For each open idea ("- ..." lines that are not ticked) it looks for a command of <root>/lib/x-<name>.sh whose name words
# all appear in the idea text: those are listed as "possibly done" (a guess: you decide). The rest is sorted by priority
# ([P1] before [P2] ...) and then effort (S, M, L). Reads only: the idea file is never edited, nothing is ticked.
# Sourced by deploys; uses die, die_usage.
# x-command: backlog-check | an idea list against the commands that exist: what looks done, the rest by priority and effort | deploys backlog-check <file> [--root <dir>] [--json]

x_backlog_check_main() {
  local usage='Usage: deploys backlog-check <file> [--root <dir>] [--json]' f="" root="." names="[]" l n
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --root) [ -d "${2:-}" ] || die_usage "--root takes a folder"; root="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$f" ] || die_usage "$usage"; f="$1" ;;
    esac
    shift
  done
  [ -n "$f" ] || die_usage "$usage"
  [ -f "$f" ] || die "$f is not a file"
  for l in "$root"/lib/x-*.sh; do
    [ -e "$l" ] || continue
    n="${l##*/x-}"; n="${n%.sh}"
    names="$(jq -c --arg n "$n" '. + [$n]' <<<"$names")"
  done
  jq -nrR --argjson names "$names" --argjson json "${json:-0}" '
    [inputs | select(test("^\\s*[-*] ") and (test("^\\s*[-*] \\[[xX]\\]") | not)) | gsub("[\\x00-\\x1f\\x7f]"; " ") | sub("^\\s*[-*] (\\[ \\] )?"; "")] as $open
    | def words: ascii_downcase | [scan("[a-z0-9]+")];
    def prio: (capture("\\[P(?<p>[0-9])\\]").p // "9" | tonumber);
    def eff: ((capture("(?:Aufwand|effort|Effort) (?<e>[SML])\\)").e // "?") | {"S":1,"M":2,"L":3}[.] // 4);
    [$open[] | . as $i | ($i | words) as $w
      | {idea: $i, p: prio, e: eff,
         match: ([$names[] | select(. as $n | ($n | split("-")) as $parts | (($parts | length) > 1 and all($parts[]; . as $x | $w | index($x) != null)) or (($parts | length) == 1 and (length >= 6) and ($w | index($n) != null))) ] | .[0])}] as $r
    | ($r | map(select(.match != null)) | map({idea, command: .match})) as $done
    | ($r | map(select(.match == null)) | sort_by([.p, .e]) | map({idea, priority: .p, effort: .e})) as $todo
    | if $json == 1 then ({possiblyDone: $done, open: $todo} | tojson)
      else "Possibly done (\($done | length)): a guess, check before you tick it",
        ($done[] | "  deploys \(.command): \(.idea | .[0:100])"),
        "Open by priority and effort (\($todo | length)):",
        ($todo[] | "  P\(.priority) \(["S","M","L","?"][.effort - 1]) \(.idea | .[0:100])") end' < "$f"
}
