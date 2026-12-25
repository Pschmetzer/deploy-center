# shellcheck shell=bash
# lib/x-who.sh — `deploys who <project>`: who started the last deploy.
#
#   deploys who <project> [--json]
#
# Two answers, as far as they are known: the newest start in this Mac's history (journal: who, when, from where) and the
# user the host names for the live deploy (Vercel; other hosts name none in the list). Reads only. Exit 1 when neither
# knows anything. Sourced by deploys; uses resolve, meta_str, journal_all_file, SELF, die_usage, json.
# x-command: who | who started the last deploy of a project: from the history here and from the host | deploys who <project> [--json]

x_who_main() {
  local usage='Usage: deploys who <project> [--json]' p="" label jf here row host out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  safe_name "$p"
  resolve "$p"; label="$(meta_str "$PLAT" label)"
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  # Starts only: previews, refusals, failures and starts that did not happen ("Tried to …") are no deploy.
  here="$(jq -cRs --arg n "$PNAME" --arg l "$label" --arg pl "$PLAT" '
    [ split("\n")[] | fromjson? | select(type == "object") | select(.name == $n and (.platform == $l or .platform == $pl))
      | select(.result | IN("live", "other", "forced", "rollback")) | select((.detail // "") | startswith("Tried ") | not) ]
    | last // null
    | if . == null then null else {at, by:(.by // null), result, detail:((.detail // "") | gsub("[[:cntrl:]]"; " ")),
        from:(if (.detail // "") | test("terminal"; "i") then "the terminal" else (.source // null) end)} end' "$jf" 2>/dev/null)" || here=null
  [ -n "$here" ] || here=null
  row="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json 2>/dev/null | jq -c --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // {}')" || row=""
  [ -n "$row" ] || { row='{}'; echo "$label could not be asked; only the history here is shown." >&2; }
  host="$(jq -c 'if (.lastBy // "") == "" then null else {by:.lastBy, via:(.lastSource // null), at:(if .lastAt then (.lastAt | todate) else null end)} end' <<<"$row")"
  out="$(jq -nc --arg p "$PNAME" --arg pl "$PLAT" --argjson h "$here" --argjson o "$host" '{project:$p, platform:$pl, history:$h, host:$o}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r --arg l "$label" '
      (if .history == null then "In the history here: no start of \(.project)."
       else .history | "In the history here: \(.by // "someone (not noted)")\(if .from then " from \(.from)" else "" end), \(.at)\n  \(.detail)" end),
      (if .host == null then "At \($l): no user is named for the live deploy."
       else .host | "At \($l), the live deploy: \(.by)\(if .via then " via \(.via)" else "" end)\(if .at then ", \(.at)" else "" end)" end)' <<<"$out"
  fi
  jq -e '.history != null or .host != null' <<<"$out" >/dev/null || return 1
  return 0
}
