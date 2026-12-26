# shellcheck shell=bash
# lib/x-way-back.sh — `deploys way-back`: something is wrong after a deploy: roll back or fix forward? Said by fixed rules, with why.
#
#   deploys way-back <project> [--offline] [--json]
#
# Fix forward when the newest deploy failed to build (the old version is still live, nothing to go back to), when there is no
# earlier deploy, or when a migration went live (the old code would meet the new database). Otherwise go back first and fix in
# peace. It looks at the journal and, for the files, at GitHub. A suggestion: it rolls back nothing and prints the command.
# Sourced by deploys; uses deploy_diff_list, deploy_diff_view (lib/x-deploy-diff.sh), INSIGHTS_JQ, journal_all_file, die, die_usage, json.
# x-command: way-back | after a bad deploy: roll back or fix forward, by fixed rules, with the reasons and the command (does nothing itself) | deploys way-back <project> [--offline] [--json]

# way_back_from <project> <now> <newest result line or null> <view of the last two deploys, or null> <hours the newest is live, or null>: pure.
way_back_from() {
  jq -nc --arg p "$1" --argjson last "$2" --argjson v "$3" --argjson live "$4" '
    (if $last.result == "failed" then ["fix", "the newest build failed, so the version before it is still live: there is nothing to go back from"]
     elif $v == null then ["fix", "the journal has no earlier deploy with a commit to go back to"]
     elif $v.commits == null then ["check", "the files of this deploy could not be read: look for migrations first (deploys deploy-diff \($p))"]
     elif ($v.migrations | length) > 0 then ["fix", "\($v.migrations | length) migration file(s) went live (\($v.migrations[0:3] | join(", "))): the old code would run against the new database"]
     else ["rollback", "no migration in this deploy, so the version before it still fits the database"] end) as [$do, $why]
    # facts says the same as reasons, as codes and counts: the app words them in the language of the person.
    | (if $last.result == "failed" then {code:"build-failed"} elif $v == null then {code:"no-earlier"} elif $v.commits == null then {code:"files-unread"}
       elif $do == "fix" then {code:"migrations", n:($v.migrations | length)} else {code:"no-migration"} end) as $first
    | {project:$p, suggestion:$do, facts:([$first,
        (if $do == "rollback" and ($v.commits | length) == 1 and ($v.files | length) <= 3 then {code:"small", n:($v.files | length)} else empty end),
        (if $do == "rollback" and ($live // 0) >= 24 then {code:"long-live", n:($live | round)} else empty end),
        (if $do == "rollback" and ($v.lockfiles | length) > 0 then {code:"lockfiles"} else empty end)]), reasons:([$why,
        (if $do == "rollback" and ($v.commits | length) == 1 and ($v.files | length) <= 3 then "the change is small (1 commit, \($v.files | length) file(s)): a fix can follow quickly" else empty end),
        (if $do == "rollback" and ($live // 0) >= 24 then "it has been live for \($live | round) h: people may have used what is new, look at that first" else empty end),
        (if $do == "rollback" and ($v.lockfiles | length) > 0 then "dependencies changed too, so the cause may not be in your own code" else empty end)]),
       from:($v.b.sha // null | if . then .[0:7] else null end), to:(if $do == "fix" then null else ($v.a.sha // null | if . then .[0:7] else null end) end),
       command:(if $do == "rollback" then "deploys rollback \($p) --dry-run" elif $do == "check" then "deploys deploy-diff \($p)" elif $last.result == "failed" then "deploys error-kind \($p)" else "deploys deploy \($p)" end)}'
}

x_way_back_main() {
  local p="" offline="" usage="Usage: deploys way-back <project> [--offline] [--json]" jf now last v=null list hours=null out
  while [ "$#" -gt 0 ]; do
    case "$1" in --offline) offline=1 ;; -*) die_usage "$usage" ;; *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;; esac; shift
  done
  [ -n "$p" ] || die_usage "$usage"
  p="${p#*:}"; now="$(date +%s)"; jf="$(journal_all_file)"; [ -f "$jf" ] || jf=/dev/null
  last="$(jq -cRs --arg p "$p" --argjson now "$now" "$INSIGHTS_JQ"'[lines($now; 36500)[] | select(.name == $p and (.result | IN("live", "failed", "rollback")))] | max_by(.t) | if . then {t, result} else null end' < "$jf")" || die "The journal could not be read."
  [ "$last" != null ] || die "The journal has no deploy of $p."
  list="$(deploy_diff_list "$p" "$now" < "$jf")" || list='[]'
  if [ "$(jq length <<<"$list")" -ge 2 ]; then
    v="$( ( json=1; x_deploy_diff_main "$p" 2 1 ${offline:+--offline} ) 2>/dev/null)" && [ -n "$v" ] || v=null
    hours="$(jq --argjson now "$now" '($now - .t) / 3600' <<<"$last")"
  fi
  out="$(way_back_from "$p" "$last" "$v" "$hours")" || die "No suggestion could be worked out for $p."
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"
  else jq -r '({fix:"Fix forward", rollback:"Go back first, then fix", check:"Look first"}[.suggestion] + "."), (.reasons[] | "  - \(.)"), "Next: \(.command)", "A suggestion from the journal and the files; nothing was started."' <<<"$out"; fi
}
