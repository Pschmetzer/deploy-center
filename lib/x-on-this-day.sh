# shellcheck shell=bash
# lib/x-on-this-day.sh — `deploys on-this-day`: what went live on today's date in earlier years.
#
#   deploys on-this-day [MM-DD] [--json]
#
# From the deploy journal (the day in this computer's time zone). Reads only.
# Sourced by deploys; uses journal_file, die, die_usage, json.
# x-command: on-this-day | what went live on today's date in earlier years, from the journal | deploys on-this-day [MM-DD] [--json]

x_on_this_day_main() {
  local usage='Usage: deploys on-this-day [MM-DD] [--json]' day="" j out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$day" ] && [[ "$1" =~ ^(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] || die_usage "$usage"; day="$1" ;;
    esac
    shift
  done
  [ -n "$day" ] || day="$(date +%m-%d)"
  j="$(journal_all_file)"; [ -s "$j" ] || j=/dev/null
  out="$(jq -Rnc --arg d "$day" --arg year "$(date +%Y)" 'def local_day: tostring | sub("\\.[0-9]+Z$"; "Z") | try (fromdateiso8601 | strflocaltime("%Y-%m-%d")) catch "";
    {day: $d, deploys: [inputs | fromjson? | objects | (.at // "" | local_day) as $on
    | select($on[5:10] == $d and $on[0:4] < $year and (.platform | IN("cli", "claude", "disk") | not)
        and .followUp != true and (.result == "live" or (.result == "other" and (.detail // "" | tostring | test("^Started")))))
    | {at, date: $on, platform, project: .name, sha: (.sha // null), titles: ([.prs[]?.title] | .[0:10])}]}' "$j")" || die "The history could not be read."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if .deploys == [] then "Nothing went live on \(.day) in an earlier year." else .deploys[]
    | "\(.date)  \(.project) (\(.platform))", (.titles[] | "    \(gsub("[\\x00-\\x1f\\x7f]"; " "))") end' <<<"$out"
}
