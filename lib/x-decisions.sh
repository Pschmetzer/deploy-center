# shellcheck shell=bash
# lib/x-decisions.sh — `deploys decisions`: the "decided ..., because ..." lines of your sessions, per project.
#
#   deploys decisions [<word>] [--project <p>] [--days 30] [--top 30] [--json]
#
# A line of Claude's answers that names a decision and a reason. Reads only, output masked. Sourced by deploys; uses
# tx_files, tx_mask, TX_DEFS (lib/x-recall.sh), die, die_usage, json.
# x-command: decisions | the "decided ..., because ..." lines of your sessions per project | deploys decisions [<word>] [--project <p>] [--days 30] [--top 30] [--json]

DECISIONS_RE='(decided|decision|chose|chosen|entschieden|entscheidung|bewusst|deliberately)[^\n]*(because|since |so that|reason|weil|damit| da )|(because|weil)[^\n]*(decided|chose|entschieden)'

decisions_file() {
  jq -Rnc --arg re "$DECISIONS_RE" "$TX_DEFS"'
    [inputs | fromjson? | objects] as $l
    | ([$l[] | .cwd // empty] | last | project) as $p
    | $l[] | . as $e | wrote | split("\n")[] | select(test($re; "i"))
    | {project: $p, at: ($e | epoch // 0), text: (sub("^[\\s>*#|-]+"; "") | .[0:300])}' "$1"
}

x_decisions_main() {
  local usage="Usage: deploys decisions [<word>] [--project <p>] [--days 30] [--top 30] [--json]" days=30 top=30 word="" project="" f list="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --project) [ -n "${2:-}" ] || die_usage "$usage"; project="$2"; shift ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      --top) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; top="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$word" ] || die_usage "$usage"; word="$1" ;;
    esac
    shift
  done
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    list+="$(decisions_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  out="$(printf '%s' "$list" | jq -sc --arg w "$word" --arg p "$project" --argjson top "$top" '
    {decisions: ([.[] | select(($p == "" or .project == $p) and ($w == "" or (.text | ascii_downcase | contains($w | ascii_downcase))))]
      | unique_by([.project, .text]) | sort_by(-.at) | .[:$top] | map(.at |= (if . > 0 then strftime("%Y-%m-%d") else null end)))}' | tx_mask)" || die "Could not collect"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.decisions | length) == 0 then "No decision found."
      else .decisions | group_by(.project)[] | .[0].project + ":", (sort_by(.at) | reverse[] | "  \(.at // "?")  \(.text)") end' <<<"$out"
  fi
}
