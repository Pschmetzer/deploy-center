# shellcheck shell=bash
# lib/x-idea-dice.sh — `deploys idea-dice`: pick one small open idea from your idea files, with a "done when".
#
#   deploys idea-dice <file>... [--seed N] [--any] [--json]
#
# Open ideas are the list lines ("- ...") that are not ticked ("- [x]"). Small ones (effort S: "(Aufwand S)", "(effort S)")
# are rolled first; --any rolls among all open ideas. The roll is the day of the year unless --seed is given, so a day gives
# the same idea twice. Reads the files only; it starts nothing and edits nothing.
# Sourced by deploys; uses die, die_usage.
# x-command: idea-dice | one small open idea from your idea files for a quiet day, with a "done when" | deploys idea-dice <file>... [--seed N] [--any] [--json]

x_idea_dice_main() {
  local usage='Usage: deploys idea-dice <file>... [--seed N] [--any] [--json]' seed="" any=0 files=() f
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --any) any=1 ;;
      --seed) case "${2:-}" in ''|*[!0-9]*) die_usage "--seed takes a number" ;; esac; seed="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) files+=("$1") ;;
    esac
    shift
  done
  [ "${#files[@]}" -gt 0 ] || die_usage "$usage"
  for f in "${files[@]}"; do [ -f "$f" ] || die "$f is not a file"; done
  [ -n "$seed" ] || seed="$(date +%j | sed 's/^0*//')"
  cat -- "${files[@]}" | jq -nrR --argjson seed "${seed:-0}" --argjson any "$any" --argjson json "${json:-0}" '
    [inputs | select(test("^\\s*[-*] ") and (test("^\\s*[-*] \\[[xX]\\]") | not)) | gsub("[\\x00-\\x1f\\x7f]"; " ") | sub("^\\s*[-*] (\\[ \\] )?"; "")] as $open
    | ($open | map(select(test("(Aufwand|effort|Effort) S\\)|\\(S\\)")))) as $small
    | (if $any == 1 or ($small | length) == 0 then $open else $small end) as $pool
    | if ($pool | length) == 0 then (if $json == 1 then ({idea:null, open:0} | tojson) else "No open idea in these files." end)
      else $pool[$seed % ($pool | length)] as $i
        | ($i | sub("^(\\[[^]]*\\] *)+"; "") | split(":")[0] | .[0:80]) as $t
        | ("Done when: \($t) works, has a test, and is merged.") as $d
        | if $json == 1 then ({idea:$i, title:$t, doneWhen:$d, open:($open | length), pool:($pool | length)} | tojson) else "Idea: \($i)", $d end
      end'
}
