# shellcheck shell=bash
# lib/x-failing.sh — `deploys failing [--json]`: only the projects that fail right now, from the journal, without any
# network call: a project fails when its newest start or failure is a failure. With the time since and the reason.
#
# Exit 1 when one fails, so a cron job, a shell prompt or a CI step can ask in a few milliseconds. `deploys status` asks the
# platforms (slow, needs keys); `deploys handover` is a report. Read-only. Sourced by deploys; uses journal_file,
# INSIGHTS_JQ (lib/insights.sh), die and die_usage.
# x-command: failing | the projects that fail right now (newest start or failure is a failure), offline; exit 1 when one does | deploys failing [--json]

# failing_from <now>: stdin is the journal. {failing, projects:[{project, platform, name, failedAt, sinceHours, detail}]}
failing_from() {
  jq -cRs --argjson now "$1" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now)
      | select(started or .result == "failed") ]
    | group_by(key)
    | map(sort_by(.t) | last | select(.result == "failed")
        | {project: key, platform: (.platform // "" | clean), name: (.name // "" | clean), failedAt: .at, t: .t,
           sinceHours: ((($now - .t) / 360 | floor) / 10), detail: ((.detail // "") | clean)})
    | sort_by(-.t) | map(del(.t)) as $rows
    | {failing: ($rows | length), projects: $rows}'
}

failing_print() {
  jq -r '
    def dur: if . < 48 then "\(.) h" else "\((. / 24 * 10 | floor) / 10) days" end;
    if .failing == 0 then "Nothing fails (the newest start or failure of every project in the journal worked)."
    else "\(.failing) project(s) fail now:", (.projects[] | "  \(.project)  for \(.sinceHours | dur)\(if .detail != "" then "  (\(.detail))" else "" end)") end'
}

x_failing_main() {
  local jf now out
  [ "$#" -eq 0 ] || die_usage "Unknown option $1. Usage: deploys failing [--json]"
  jf="$(journal_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(failing_from "$now" < "$jf")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else failing_print <<<"$out"; fi
  [ "$(jq -r .failing <<<"$out")" = 0 ]
}
