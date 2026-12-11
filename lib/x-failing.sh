# shellcheck shell=bash
# lib/x-failing.sh — `deploys failing [--json]`: only the projects that fail right now, from the journal, without any
# network call: a project fails when its newest start or failure is a failure. With the time since and the reason.
#
# Exit 1 when one fails, so a cron job, a shell prompt or a CI step can ask in a few milliseconds. `deploys status` asks the
# platforms (slow, needs keys); `deploys handover` is a report. A failure acknowledged with `deploys ack` is marked;
# --unacked leaves it out (and out of the exit code). Read-only. Sourced by deploys; uses journal_file,
# INSIGHTS_JQ (lib/insights.sh), die and die_usage.
# x-command: failing | the projects that fail right now (newest start or failure is a failure), offline; exit 1 when one does | deploys failing [--unacked] [--json]

# failing_from <now> [unacked]: stdin is the journal.
# {failing, acknowledged, projects:[{project, platform, name, failedAt, sinceHours, detail, ack:{at, text}|null}]}
# An ack (`deploys ack`, result "ack") of the same name at or after the failure marks it; "unacked" leaves those out.
failing_from() {
  jq -cRs --argjson now "$1" --arg only "${2:-}" "$INSIGHTS_JQ"'
    def key: ((.platform // "") | clean) + "/" + ((.name // "") | clean);
    [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now) ] as $all
    | ($all | map(select(.result == "ack"))) as $acks
    | $all | map(select(started or .result == "failed"))
    | group_by(key)
    | map(sort_by(.t) | last | select(.result == "failed") | (.name // "" | clean) as $n | .t as $ft
        | {project: key, platform: (.platform // "" | clean), name: $n, failedAt: .at, t: .t,
           sinceHours: ((($now - .t) / 360 | floor) / 10), detail: ((.detail // "") | clean),
           ack: ([$acks[] | select((.name // "" | clean) == $n and .t >= $ft)] | sort_by(.t) | last
                 | if . == null then null else {at: .at, text: ((.detail // "") | clean)} end)})
    | map(select($only != "unacked" or .ack == null))
    | sort_by(-.t) | map(del(.t)) as $rows
    | {failing: ($rows | length), acknowledged: ($rows | map(select(.ack != null)) | length), projects: $rows}'
}

failing_print() {
  jq -r '
    def dur: if . < 48 then "\(.) h" else "\((. / 24 * 10 | floor) / 10) days" end;
    if .failing == 0 then "Nothing fails (the newest start or failure of every project in the journal worked)."
    else "\(.failing) project(s) fail now:", (.projects[] | "  \(.project)  for \(.sinceHours | dur)\(if .detail != "" then "  (\(.detail))" else "" end)\(if .ack != null then "  acknowledged: \(.ack.text)" else "" end)") end'
}

x_failing_main() {
  local jf now out only=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --unacked) only=unacked ;;
      *) die_usage "Unknown option $1. Usage: deploys failing [--unacked] [--json]" ;;
    esac
    shift
  done
  jf="$(journal_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(failing_from "$now" "$only" < "$jf")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else failing_print <<<"$out"; fi
  [ "$(jq -r .failing <<<"$out")" = 0 ]
}
