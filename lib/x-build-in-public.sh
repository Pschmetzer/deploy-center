# shellcheck shell=bash
# lib/x-build-in-public.sh — `deploys build-in-public`: a draft post about the week's releases. It is only printed.
#
#   deploys build-in-public [<project>] [--days 7] [--json]
#
# Made from the pull request titles the journal says went live (`deploys shipped`): up to five, the "feat:" and "fix:"
# prefixes turned into words, the rest counted. Nothing is posted, sent or copied anywhere: read it, change it, post it yourself.
# Sourced by deploys; uses shipped_from (lib/x-shipped.sh), journal_file, die, die_usage.
# x-command: build-in-public | a draft post about what went live this week (printed only, never sent) | deploys build-in-public [<project>] [--days 7] [--json]

x_build_in_public_main() {
  local usage='Usage: deploys build-in-public [<project>] [--days 7] [--json]' p="" days=7 jf now data draft
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ "$days" -le 366 ] || die_usage "--days: 366 at most"
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  data="$(shipped_from "$now" "$days" "$p" < "$jf")"
  draft="$(jq -r --arg p "$p" '
    def clean: gsub("[\\x00-\\x1f\\x7f]"; " ") | sub("^feat(\\([^)]*\\))?!?: *"; "New: ") | sub("^fix(\\([^)]*\\))?!?: *"; "Fixed: ")
      | sub("^perf(\\([^)]*\\))?!?: *"; "Faster: ") | sub("^[a-z]+(\\([^)]*\\))?!?: *"; "");
    ([.deploys[].prs[].title | clean] | unique_by(.)) as $t
    | if ($t | length) == 0 then "" else
      "This week\(if $p == "" then "" else " on \($p)" end): \($t | length) change\(if ($t | length) == 1 then "" else "s" end) went live.\n"
      + ([$t[0:5][] | "- \(.)"] | join("\n"))
      + (if ($t | length) > 5 then "\n…and \(($t | length) - 5) more." else "" end) end' <<<"$data")"
  if [ "${json:-0}" = 1 ]; then jq -cn --arg d "$draft" --argjson days "$days" '{days:$days, draft:(if $d == "" then null else $d end)}'
  elif [ -z "$draft" ]; then echo "Nothing went live with a pull request list in the last $days days: no draft."
  else echo "DRAFT (nothing is posted or sent):"; printf '%s\n' "$draft"; fi
}
