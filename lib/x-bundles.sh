# shellcheck shell=bash
# lib/x-bundles.sh — `deploys bundles`: everything that waits, sorted into "now", "a preview first", "still collecting" and
# "rather in the morning", each with the reason. By fixed rules; `deploys deploy-changed` deploys, this only suggests.
#
#   deploys bundles [--wait 30m] [--late 16] [--json]
#
# still collecting: the newest waiting change is younger than --wait and the oldest is not older than four times that: more merges
#   may follow, and one build can carry them all. Nothing waits for ever: past that it is suggested.
# a preview first:  the risk is red (migrations, deploys risk) or the state of the last deploy is failed.
# rather in the morning: yellow or red after --late (local hour, 24 = never) or on a Friday after it: nobody watches the night.
# now: the rest. Reads `deploys changed`; starts nothing. Sourced by deploys; uses SELF, duration_s, die, die_usage, json.
# x-command: bundles | everything that waits, sorted into now, a preview first, still collecting and rather in the morning, with reasons; starts nothing | deploys bundles [--wait 30m] [--late 16] [--json]

# bundles_from <now> <wait seconds> <late hour>: stdin is the JSON of `deploys changed`. Pure (local hour).
bundles_from() {
  jq -c --argjson now "$1" --argjson wait "$2" --argjson late "$3" '
    def secs: if type == "number" then . elif type == "string" then (sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null) else null end;
    def mins: . / 60 | floor | if . >= 120 then "\(. / 60 | floor) h" else "\(.) min" end;
    ($now | localtime) as $lt | ($lt[3] >= $late) as $evening
    | [ .[] | (.headAt | secs) as $new | (.oldestPendingAt | secs) as $old | (.risk.level // null) as $risk
        | ((.risk.reasons // []) | map(if type == "object" then (.text // .kind // "") else tostring end) | map(select(. != "")) | .[0:2] | join(", ")) as $why
        | {project:"\(.platform):\(.name)", commits:(.pendingCommits // null), prs:(.pendingPRs // null), risk:$risk}
          + (if .phase == "building" then {bundle:"collecting", reason:"a build is running"}
             elif $wait > 0 and $new != null and $now - $new < $wait and ($old == null or $now - $old < 4 * $wait) then {bundle:"collecting", reason:"the newest change is \($now - $new | [., 0] | max | mins) old; more may follow", readyAt:($new + $wait | todate)}
             elif .phase == "failed" then {bundle:"preview", reason:"the last deploy failed"}
             elif $risk == "red" and $evening then {bundle:"morning", reason:"red\(if $why != "" then " (\($why))" else "" end) and it is after \($late):00"}
             elif $risk == "red" then {bundle:"preview", reason:"red\(if $why != "" then ": \($why)" else "" end)"}
             elif $risk == "yellow" and $evening and $lt[6] == 5 then {bundle:"morning", reason:"yellow on a Friday after \($late):00"}
             elif $risk == null then {bundle:"preview", reason:"the risk is not known"}
             else {bundle:"now", reason:"\($risk)\(if $old != null then ", waiting for \($now - $old | [., 0] | max | mins)" else "" end)"} end) ]
    | {at:($now | todate), waitSeconds:$wait, projects:., now:[.[] | select(.bundle == "now") | .project]}'
}

x_bundles_main() {
  local wait=1800 late=16 list rc=0 out usage="Usage: deploys bundles [--wait 30m] [--late 0 to 24] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --wait) wait="$(duration_s "${2:-}")" || die_usage "--wait takes a time like 30m or 2h (0: do not wait)"; shift ;;
      --late) late="${2:-}"; [[ "$late" =~ ^[0-9]{1,2}$ ]] && late=$((10#$late)) && [ "$late" -le 24 ] || die_usage "$usage"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  list="$("$SELF" --json changed)" || rc=$?
  jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1 || die "What waits could not be read (deploys changed)."
  out="$(bundles_from "$(date +%s)" "$wait" "$late" <<<"$list")" || die "What waits could not be sorted."
  if [ "${json:-0}" = 1 ]; then jq --argjson c "$([ "$rc" = 0 ] && echo true || echo false)" '. + {complete:$c}' <<<"$out"; return "$rc"; fi
  jq -r 'if (.projects | length) == 0 then "Nothing waits." else . as $a
    | (["now", "Now, together"], ["preview", "A preview first"], ["collecting", "Still collecting"], ["morning", "Rather in the morning"]) as [$k, $t]
    | [$a.projects[] | select(.bundle == $k)] as $p | select(($p | length) > 0)
    | "\($t):", ($p[] | "  \(.project)  \(.commits // "?") commit(s)  \(.reason)"),
      (if $k == "now" then ($p[] | "    deploys deploy \(.project)") elif $k == "preview" then ($p[] | "    deploys deploy \(.project) --preview") else empty end) end' <<<"$out"
  [ "$rc" = 0 ] || echo "Not every project could be read, see above." >&2
  return "$rc"
}
