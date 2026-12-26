# shellcheck shell=bash
# lib/notes.sh — `deploys streak` and `deploys note`.
#
#   deploys streak [--days 90] [--project <name>] [--json]   deploys in a row without a failure, per project (read only)
#   deploys note <project> "text" [--json]                   one line in the journal ("note"); it shows in `deploys timeline`
#
# streak reads the journal like `deploys digest`: a "deploy" is a line with the result live or a journaled
# start, a failure is "failed"; the current streak is the number of deploys since the last failure.
# note writes one line to the local journal (nothing on a platform is touched, so observer mode may use it).
# A text that looks like a secret (the mask of `deploys autofix`) is refused, not written masked, so a
# journal line never says something other than what was typed. Sourced by deploys; uses journal_file,
# journal_add, af_mask, die and the INSIGHTS_JQ of lib/insights.sh.

# streak_from <now> <days> <project>: stdin is the journal.
streak_from() {
  insights_window "$1" "$2" | jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" "$INSIGHTS_JQ"'
    lines($now; $days) as $l
    | [ $l[] | select(started or .result == "failed") | select($project == "" or ((.name // "") | tostring) == $project) ]
    | group_by([(.platform // ""), (.name // "")])
    | map(sort_by(.t) as $s
        | (reduce $s[] as $e ({cur: 0, best: 0, deploys: 0, failures: 0, lastFail: null};
            if $e.result == "failed" then .cur = 0 | .failures += 1 | .lastFail = $e.t
            else .cur += 1 | .deploys += 1 | .best = ([.best, .cur] | max) end)) as $r
        | {name:($s[0].name // "" | clean), platform:($s[0].platform // "" | clean), deploys:$r.deploys, failures:$r.failures,
           current:$r.cur, longest:$r.best,
           # The last round number the current streak passed (10, 25, 50, 100 …), for a word of praise.
           milestone:([[10, 25, 50, 100, 250, 500, 1000][] | select(. <= $r.cur)] | last),
           lastFailure:(if $r.lastFail == null then null else ($r.lastFail | todate) end)})
    | sort_by(-.current, .name) as $p
    | {days:$days, project:(if $project == "" then null else $project end), projects:$p[0:50],
       bestCurrent:($p[0] // null)}'
}

streak_print() {  # stdin is streak JSON
  jq -r '
    "Deploys in a row without a failure, last \(.days) day\(if .days == 1 then "" else "s" end)\(if .project then " for " + .project else "" end)",
    (if (.projects | length) == 0 then "  No deploys in the journal for this time."
     else .projects[] | "  \(.name) (\(.platform)): \(.current) now, longest \(.longest) (\(.deploys) deploy\(if .deploys == 1 then "" else "s" end), \(.failures) failed\(if .lastFailure then ", last failure " + .lastFailure[0:10] else "" end))" + (if .milestone and .current == .milestone then "  \(.milestone) in a row!" else "" end) end)'
}

streak_main() {
  local days=90 project="" jf now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0|???????*) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys streak [--days 90] [--project <name>] [--json]" ;;
    esac
    shift
  done
  [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  jf="$(journal_all_file)"; now="$(date +%s)"
  if [ -s "$jf" ]; then out="$(streak_from "$now" "$days" "$project" < "$jf")"; else out="$(streak_from "$now" "$days" "$project" < /dev/null)"; fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else streak_print <<<"$out"; fi
}

# note_text <text...>: the text as one clean line (control characters to spaces, 200 characters at most), or fail.
note_text() {
  local t masked
  t="$(printf '%s' "$*" | tr '[:cntrl:]' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
  [ -n "$t" ] || { echo "Error: the note is empty" >&2; return 1; }
  [ "${#t}" -le 200 ] || { echo "Error: a note is 200 characters at most (this one has ${#t})" >&2; return 1; }
  masked="$(printf '%s\n' "$t" | af_mask)" || return 1
  [ "$masked" = "$t" ] || { echo "Error: the note looks like it holds a secret (a key, token or password); it was not written" >&2; return 1; }
  printf '%s' "$t"
}

note_main() {
  local name="${1:-}" text
  [ "$#" -ge 2 ] || die "Usage: deploys note <project> \"text\""
  shift
  # The check of the other commands, so a Render service with a space in its name can get a note. "ghpages" lets one
  # owner/repo or project/service pass without a prefix, as before: the name only goes into the local journal.
  safe_name "$name" ghpages
  text="$(note_text "$*")" || exit 1
  journal_add cli "$name" note "$text"
  if [ "${json:-0}" = 1 ]; then jq -nc --arg n "$name" --arg t "$text" '{ok:true, name:$n, note:$t}'; else echo "Noted for $name: $text"; fi
}

# notes_format <slack|markdown|html> <project>: stdin is `deploys details`; the commits grouped by kind (the
# conventional prefix of the message: feat, fix, security, docs; the rest is "Changes"; bots apart).
notes_format() {
  jq -r --arg f "$1" --arg p "$2" '
    def kind: if .bot then "Dependency updates" else (.msg | ascii_downcase) as $m |
      if ($m | test("^feat(\\(|!|:)")) then "Features" elif ($m | test("^fix(\\(|!|:)")) then "Fixes"
      elif ($m | test("^security(\\(|!|:)")) then "Security" elif ($m | test("^docs?(\\(|!|:)")) then "Docs" else "Changes" end end;
    def esc: if $f == "html" then gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;")
      elif $f == "slack" then gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;") else . end;
    def line: ((.msg | sub("^(?i)(feat|fix|security|docs?)(\\([^)]*\\))?!?: *"; "")) + (if .pr then " (#\(.pr))" else "" end)) | esc;
    [.commits[] | . + {kind: kind}] as $c
    | ["Features", "Fixes", "Security", "Changes", "Docs", "Dependency updates"] as $order
    | [ $order[] as $k | {k:$k, c:[$c[] | select(.kind == $k)]} | select(.c | length > 0) ] as $g
    | if $f == "html" then "<h2>\($p | esc)</h2>", ($g[] | "<h3>\(.k)</h3>", "<ul>", (.c[] | "  <li>\(line)</li>"), "</ul>")
      elif $f == "slack" then "*\($p | esc)*", ($g[] | "", "*\(.k)*", (.c[] | "• \(line)"))
      else "## \($p)", ($g[] | "", "### \(.k)", (.c[] | "- \(line)")) end'
}
