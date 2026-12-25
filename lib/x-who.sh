# shellcheck shell=bash
# lib/x-who.sh — `deploys who <project> [--limit 5]`: who started the last deploys of a project, when, from where and which
# commit. From the journal of this machine ("by" is the GitHub login, "source" the program: an agent, Raycast ...) and, when
# the host names one, the person of its newest deploy. Reads only.
# Sourced by deploys; uses journal_all_file, INSIGHTS_JQ (lib/insights.sh), resolve, SELF, die, die_usage, json.
# x-command: who | who started the last deploys of a project, from where and which commit | deploys who <project> [--limit 5] [--json]

# who_from <project> <limit>: stdin is the journal.
who_from() {
  jq -cRs --argjson now "$(date +%s)" --arg p "$1" --argjson n "$2" "$INSIGHTS_JQ"'
    [lines($now; 36500)[] | select((started or .result == "rollback" or .result == "preview" or .result == "forced") and ((.name // "") | tostring) == $p)]
    | sort_by(-.t) | .[0:$n] | map({at, platform:(.platform // "" | clean), result:(.result // "" | clean),
        by:(if (.by | type) == "string" and .by != "" then (.by | clean) else null end), source:(if (.source | type) == "string" then (.source | clean) else null end),
        sha:(if (.sha | type) == "string" then .sha else ((.detail // "") | tostring | [scan("\\bat ([0-9a-f]{7,40})\\b")] | .[0][0] // null) end)})'
}
x_who_main() {
  local p="" n=5 jf rows host=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --limit) case "${2:-}" in ''|*[!0-9]*|0*|?????*) die_usage "--limit takes a number, 1 or more" ;; esac; n="$2"; shift ;;
      -*) die_usage "Unknown option $1. Usage: deploys who <project> [--limit 5] [--json]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys who <project> [--limit 5] [--json]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys who <project> [--limit 5] [--json]"
  resolve "$p"
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  rows="$(who_from "$PNAME" "$n" < "$jf")" || die "Could not read the journal"
  host="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null 2>/dev/null | jq -r --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0].lastBy // empty | tostring | gsub("[\\x00-\\x1f\\x7f]"; " ")')" || host=""
  if [ "${json:-0}" = 1 ]; then jq -c --arg n "$PNAME" --arg p "$PLAT" --arg h "$host" '{name:$n, platform:$p, hostSays:(if $h == "" then null else $h end), starts:.}' <<<"$rows"; return 0; fi
  [ -z "$host" ] || echo "$PLAT says the newest deploy is by $host."
  if [ "$rows" = "[]" ]; then echo "The journal of this machine has no start of $PNAME."; return 0; fi
  jq -r '.[] | "  \(.at[0:16] | sub("T"; " "))  \((.result + "        ")[0:8])  \(.by // "not recorded")\(if .source then " (\(.source))" else "" end)\(if .sha then "  \(.sha[0:7])" else "" end)"' <<<"$rows"
}
