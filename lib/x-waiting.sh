# shellcheck shell=bash
# lib/x-waiting.sh — `deploys waiting`: everything that is merged but not live, as one Markdown report.
#
#   deploys waiting [--out <file>] [--json]
#
# One `deploys changed --json` for all projects: per project the number of commits, the risk with its reasons and the
# pull requests, riskiest first. To paste into a chat, an issue or a pull request: titles are written by others, so
# "@name", links and HTML in them are defused. Read only; nothing is deployed. Sourced by deploys; uses SELF, die, die_usage.
# x-command: waiting | everything merged but not live as one Markdown report: commits, risk and pull requests per project (read only) | deploys waiting [--out <file>] [--json]

# waiting_report: stdin is the JSON of `deploys changed --json`, stdout the report.
waiting_report() {
  jq -r '
    # Text of others: one line, no control characters, no mention, no link, no tag. U+200B after "@", "#" and "://".
    def safe: tostring | gsub("[\\x00-\\x1f\\x7f]+"; " ") | .[0:200]
      | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;") | gsub("(?<c>[\\[\\]`*_|~\\\\])"; "\\\(.c)")
      | gsub("@"; "@​") | gsub("#"; "#​") | gsub("://"; ":​//") | gsub("www\\."; "www​.");
    def rank: {red:0, yellow:1, green:2}[.risk.level // ""] // 3;
    def n($c; $w): "\($c) \($w)\(if $c == 1 then "" else "s" end)";
    def block:
      (.repo // "" | tostring) as $repo
      | "", "## \(.name | safe)\(if .platform then " (\(.platform | safe))" else "" end)",
        "",
        "\(if .pendingCommits == null then "commits not counted" else n(.pendingCommits; "commit") end)\(if .pendingPartial then " (at least)" else "" end)"
          + ", risk: \(.risk.level // "not known")"
          + (if ((.risk.reasons // []) | length) > 0 then " (" + ([.risk.reasons[].text | safe] | join("; ")) + ")" else "" end),
        (if ((.pendingList // []) | length) > 0 then
           "", (.pendingList[] | "- \(.title | safe)" + (if .n then " (\($repo | safe)#\(.n))" else "" end))
         else empty end);
    "# Waiting to go live",
    (if length == 0 then "", "Nothing is waiting."
     else "", "\(n(length; "project")).", (sort_by(rank, .name)[] | block) end)'
}

x_waiting_main() {
  local out="" rows rc=0 text
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file name"; out="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys waiting [--out <file>] [--json]" ;;
    esac
    shift
  done
  # changed exits 1 when a project could not be read (named on stderr): the report says so and keeps that code.
  rows="$("$SELF" changed --json </dev/null)" || rc=$?
  jq -e 'type == "array"' >/dev/null 2>&1 <<<"$rows" || die "deploys changed did not answer with a list"
  if [ "${json:-0}" = 1 ]; then   # the rows of `changed --json`, riskiest first, as the report orders them
    text="$(jq 'def rank: {red:0, yellow:1, green:2}[.risk.level // ""] // 3; sort_by(rank, .name)' <<<"$rows")" || die "Could not build the list"
  else text="$(waiting_report <<<"$rows")" || die "Could not build the report"; fi
  [ "$rc" = 0 ] || [ "${json:-0}" = 1 ] || text="$text

Some projects could not be read and are missing here."
  if [ -n "$out" ]; then printf '%s\n' "$text" | atomic_write "$out" || die "Could not write $out"; echo "Written to $out"
  else printf '%s\n' "$text"; fi
  return "$rc"
}
