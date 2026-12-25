# shellcheck shell=bash
# lib/x-diff-check.sh — `deploys diff-check <project>`: what in the waiting code deserves a second look before a deploy?
#
#   deploys diff-check <project> [--json]
#
# Reads the added lines from the live commit to the branch head (GitHub compare): debug leftovers, hosts that appear for
# the first time in the diff, test keys or localhost addresses, and changed cron schedules. A search in the diff text,
# not a scan of the repository. Exit 1 with findings, 3 when there are none but not every file could be read. Nothing is
# deployed. Sourced by deploys; uses twin_side (lib/x-twin-check.sh), af_mask, die, die_usage, json.
# x-command: diff-check | debug leftovers, new external hosts, test keys and cron changes in the waiting code (exit 1: findings) | deploys diff-check <project> [--json]

# diff_check_from <compare JSON>
diff_check_from() {
  printf '%s\n' "$1" | jq -c '
    def clean: gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
    def testfile: test("(^|/)(tests?|__tests__|__mocks__|e2e|fixtures?)/|[._-](test|spec)\\.[a-z]+$");
    def docfile: test("(^|/)docs?/|\\.(md|mdx|txt|lock|svg|map)$|(^|/)(package-lock\\.json|pnpm-lock\\.yaml)$");
    # every line of the patch with its line number in the new file
    def lines: reduce ((.patch // "") | split("\n")[]) as $l ({n: 0, out: []};
        if $l | startswith("@@") then .n = (($l | capture("\\+(?<a>[0-9]+)") | .a | tonumber))
        elif $l | startswith("-") then .out += [{s: "-", t: $l[1:]}]
        elif $l | startswith("\\") then .
        else .out += [{s: $l[0:1], t: $l[1:], line: .n}] | .n += 1 end) | .out;
    def hosts: scan("(?:https?|wss?)://([A-Za-z0-9.-]+\\.[A-Za-z]{2,})") | .[0] | ascii_downcase;
    def known: test("(^|\\.)(example\\.(com|org|net)|example|test|invalid|localhost|w3\\.org|schema\\.org|json-schema\\.org)$");
    def when: split(" ") as $p
      | if ($p | length) != 5 or ($p[2:5] != ["*","*","*"]) then "custom schedule"
        elif $p[0] == "*" and $p[1] == "*" then "every minute"
        elif ($p[0] | test("^\\*/[0-9]+$")) and $p[1] == "*" then "every " + $p[0][2:] + " minutes"
        elif ($p[0] | test("^[0-9]+$")) and $p[1] == "*" then "every hour"
        elif ($p[0] | test("^[0-9]+$")) and ($p[1] | test("^[0-9]+$")) then "daily at " + $p[1] + ":" + (("0" + $p[0]) | .[-2:]) + " UTC"
        else "custom schedule" end;
    def cron: scan("[\"\u0027]?(?:schedule|cron)[\"\u0027]?\\s*[:=]\\s*[\"\u0027]?((?:[0-9*/,-]+ ){4}[0-9*/,A-Za-z-]+)") | .[0];
    [.files[]? | select(.status != "removed") | . + {f: (.filename | clean)}] as $files
    | [$files[] | select(.filename | docfile | not) | .f as $f | (.filename | testfile) as $test
        | lines[] | {file: $f, test: $test, s, t, line}] as $all
    | [$all[] | select(.s == "+")] as $add
    | ([$all[] | select(.s != "+") | .t | hosts] | unique) as $old
    | { debug: [$add[] | select(if .test then (.t | test("\\b(describe|it|test)\\.only\\("))
              else (.t | test("\\bconsole\\.(log|debug|trace)\\(|^\\s*debugger\\b|\\b(binding\\.pry|breakpoint\\(\\))|TODO.{0,10}HACK|\\b(describe|it|test)\\.only\\(")) end)
            | {file, line, text: (.t | clean)}],
        hosts: ([$add[] | select(.test | not) | . as $a | .t | hosts | select(known | not) | . as $h
              | select($old | index($h) | not) | {host: $h, file: $a.file, line: $a.line}] | unique_by(.host)),
        testKeys: [$add[] | select((.test | not) and (.t | test("\\b(sk|pk|rk)_test_[A-Za-z0-9]{8}|[\"\u0027=]https?://(localhost|127\\.0\\.0\\.1)[:/\"\u0027]")))
            | {file, line, text: (.t | clean | gsub("(?<p>(sk|pk|rk)_test_)[A-Za-z0-9]+"; .p + "…"))}],
        crons: [$files[] | select(.filename | docfile | not) | .f as $f | lines as $l
            | ([$l[] | select(.s == "-") | .t | cron]) as $was
            | ([$l[] | select(.s == "+") | .t | cron]) as $now
            | ($now - $was)[] | {file: $f, schedule: ., when: when, was: ($was - $now)}],
        unread: ([$files[] | select(.patch == null and ((.additions // 0) > 0))] | length),
        capped: (((.files // []) | length) >= 300) }'
}

x_diff_check_main() {
  local usage="Usage: deploys diff-check <project> [--json]" p="" s n r b ref c out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  s="$(twin_side "$p")" || exit 1; IFS=$'\t' read -r n r b ref <<<"$s"
  c="$(gh api --cache 5m "repos/$r/compare/$b...$(ref_enc "$ref")" 2>/dev/null)" || die "GitHub could not compare what is live with $ref for $n"
  out="$(diff_check_from "$c")" || die "The waiting changes could not be read."
  # a line of code can hold a key; masked line by line, a long single line would be cut
  out="$(jq --arg p "$n" '{project: $p} + .' <<<"$out" | af_mask | jq -c .)" || die "The findings could not be masked."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'def at: "  \(.file):\(.line)";
      if (.debug + .hosts + .testKeys + .crons | length) == 0 then "Nothing to look at in the waiting code of \(.project)." else empty end,
      (select(.debug != []) | "Debug leftovers:", (.debug[] | at + "  " + .text)),
      (select(.hosts != []) | "New external hosts:", (.hosts[] | "  \(.host)" + at)),
      (select(.testKeys != []) | "Test keys or localhost addresses:", (.testKeys[] | at + "  " + .text)),
      (select(.crons != []) | "Cron schedules (every run costs):", (.crons[] | "  \(.schedule)  \(.when)" + (if .was != [] then " (was \(.was | join(", ")))" else "" end) + "  \(.file)")),
      (if .unread > 0 then "\(.unread) file(s) came without diff text and were not searched." else empty end),
      (if .capped then "GitHub lists 300 files at most: the rest were not searched." else empty end)' <<<"$out"
  fi
  [ "$(jq '.debug + .hosts + .testKeys + .crons | length' <<<"$out")" = 0 ] || return 1
  [ "$(jq '.unread > 0 or .capped' <<<"$out")" = false ] || return 3
}
