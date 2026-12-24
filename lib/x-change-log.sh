# shellcheck shell=bash
# lib/x-change-log.sh — `deploys change-log`: the changes to production of one project (or all), newest first, from the
# journal: deploys that went live or failed, rollbacks and every rule passed with --force, with who and why; the change
# class when the line has one (the iPhone app writes it). The iPhone app merges the same lines with environment, domain
# and auto-deploy changes it reads from the hosts (ios/App/ChangeLog.swift). Read only.
#
#   deploys change-log [<project>] [--days 30] [--json]
#
# DEPLOYS_CHANGE_LOG_NOW (epoch seconds, with DEPLOYS_TESTING=1) fixes the clock for tests.
# Sourced by deploys; uses journal_file, die_usage, json.
# x-command: change-log | the changes to production of a project (or all) from the journal: deploys, failures, rollbacks and --force, newest first (read only) | deploys change-log [<project>] [--days 30] [--json]

x_change_log_main() {
  local project="" days=30 now jf r
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; days="$2"; shift ;;
      -*) die_usage "Usage: deploys change-log [<project>] [--days 30] [--json]" ;;
      *) [ -z "$project" ] || die_usage "Usage: deploys change-log [<project>] [--days 30] [--json]"; project="$1" ;;
    esac
    shift
  done
  [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] && [ "$days" -le 3650 ] || die_usage "--days is a number from 1 to 3650"
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_CHANGE_LOG_NOW:-}" ]; then now="$DEPLOYS_CHANGE_LOG_NOW"; else now="$(date +%s)"; fi
  jf="$(journal_all_file)"
  r="$( { [ -s "$jf" ] && cat "$jf" || true; } | jq -R 'try fromjson catch null' | jq -s -c --arg p "$project" \
        --argjson since "$((now - days * 86400))" --argjson days "$days" '
      def t: (.at // "") | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null;
      [ .[] | select(type == "object" and (.name | type) == "string")
        | select((.platform | IN("cli", "claude", "disk") | not) and (.result == "live" or .result == "failed" or .result == "rollback" or .result == "forced"))
        | select($p == "" or .name == $p) | t as $t | select($t != null and $t >= $since)
        | {at, t:$t, project:.name, platform:(.platform // null), kind:({live:"deploy", failed:"deploy", rollback:"rollback", forced:"forced"}[.result]),
           failed:(.result == "failed"), detail:((.detail // "") | tostring | .[0:200]), by:(.by // null), changeClass:(.changeClass // null)} ]
      | sort_by(-.t) | map(del(.t))
      | {project:(if $p == "" then null else $p end), days:$days, changes:.[0:500], omitted:([length - 500, 0] | max),
         counts:{deploys:([.[] | select(.kind == "deploy")] | length), failed:([.[] | select(.failed)] | length),
                 rollbacks:([.[] | select(.kind == "rollback")] | length), forced:([.[] | select(.kind == "forced")] | length)}}')" \
    || die "the journal could not be read"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"; return 0; fi
  jq -r 'def safe: tostring | gsub("[\\x00-\\x1f\\x7f]+"; " ");
    "Changes to production\(if .project then " of " + (.project | safe) else "" end), last \(.days) days: \(.counts.deploys) deploy(s) (\(.counts.failed) failed), \(.counts.rollbacks) rollback(s), \(.counts.forced) --force",
    (if .changes == [] then "  none" else (.changes[] | "  \(.at)  \(.project | safe)  "
      + ({deploy:(if .failed then "deploy failed" else "went live" end), rollback:"rolled back", forced:"rule overridden (--force)"}[.kind])
      + (if .changeClass then " [\(.changeClass | safe)]" else "" end)
      + (if .detail != "" then ": \(.detail | safe)" else "" end) + (if .by then " (\(.by | safe))" else "" end)) end),
    (if .omitted > 0 then "  \(.omitted) older change(s) are not listed (at most 500); the counts include them. A shorter --days or a project lists all." else empty end),
    "Reads only."' <<<"$r"
}
