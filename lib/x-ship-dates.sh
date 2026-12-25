# shellcheck shell=bash
# lib/x-ship-dates.sh — `deploys ship-dates`: open pull requests with a day to go live on, from a label ship:YYYY-MM-DD.
#
#   deploys ship-dates [--json]     today's and overdue ones first; exit 1 when one is due
#
# `deploys prs` leaves such a pull request alone until that morning (state blocked, "goes out on …") and treats it like any
# other from then on; a pull request with two dates waits for the later one. For campaigns and announcements. Reads the open
# pull requests of `deploys prs` (GitHub), merges and deploys nothing. Sourced by deploys; uses prs_report, die_usage, json.
# x-command: ship-dates | open pull requests with a day to go live on (label ship:YYYY-MM-DD), due ones first (exit 1: one is due) | deploys ship-dates [--json]

# ship_dates_from <today>: stdin is the JSON of prs_report. Pure.
ship_dates_from() {
  jq -c --arg t "$1" '[(.prs // [])[] | select(.shipOn != null) | {repo, pr, title, url, shipOn, due:(.shipOn <= $t), days:((((.shipOn + "T00:00:00Z") | fromdateiso8601) - (($t + "T00:00:00Z") | fromdateiso8601)) / 86400 | round)}]
    | sort_by(.shipOn, .repo, .pr)'
}

x_ship_dates_main() {
  local out rep
  [ "$#" = 0 ] || die_usage "Usage: deploys ship-dates [--json]"
  rep="$(prs_report)" && [ -n "$rep" ] || die "The open pull requests could not be read (see deploys prs)."
  if jq -e '(.errors // []) | length > 0' <<<"$rep" >/dev/null; then
    [ "$(jq '(.prs // []) | length' <<<"$rep")" != 0 ] || die "The open pull requests could not be read: $(jq -r '.errors[0].error' <<<"$rep")"
    echo "Warning: $(jq -r '.errors[0].error' <<<"$rep")" >&2
  fi
  out="$(ship_dates_from "$(date +%F)" <<<"$rep")" || die "The open pull requests could not be read (see deploys prs)."
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"
  else jq -r 'if length == 0 then "No open pull request has a day to go live on (label ship:YYYY-MM-DD)." else .[]
      | "\(.shipOn)  \(if .days == 0 then "today" elif .days < 0 then "\(-.days) day\(if .days == -1 then "" else "s" end) overdue" else "in \(.days) day\(if .days == 1 then "" else "s" end)" end)  \(.repo)#\(.pr)  \(.title)" end' <<<"$out"; fi
  ! jq -e 'any(.[]; .due)' <<<"$out" >/dev/null
}
