# shellcheck shell=bash
# Deploy Center — `deploys autofix stats [--days N] [--json]`: the balance of Autofix, from the file it already keeps
# (autofix.json). Per project: hand-overs, how many ended in a merged fix, how long that took, and per kind of error
# (af_classify: env, auth, quota, outage, dependency, code, unknown) which ones Claude solves reliably.
# Reads only; asks nobody (no GitHub, no host). "Merged" is what the sync last saw (prState) and the time is from the
# hand-over to the sync that first saw the merge (mergedSeenAt), so it is an upper bound, said so in the text.
# Sourced by deploys; uses af_state, af_classify (kind of the error line), die, die_usage, json.

af_cfg_stats() {  # af_cfg_stats [--days N] [--json]
  local days=0 js="${json:-0}" st now rows="" f line cls
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) js=1 ;;
      --days) case "${2:-}" in ''|*[!0-9]*) die_usage "--days takes a number: deploys autofix stats --days 30" ;; esac; days="$((10#$2))"; shift ;;
      *) die_usage "Usage: deploys autofix stats [--days N] [--json]" ;;
    esac; shift
  done
  st="$(af_state)"; now="$(date +%s)"
  # One row per real hand-over (no Codex finding, no preview, only ones that were really sent), the error kind added here.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    line="$(jq -r '.error // ""' <<<"$f")"
    cls=unknown
    if [ -n "$line" ] && declare -F af_classify >/dev/null; then cls="$(printf '%s\n' "$line" | af_classify | head -n 1)"; cls="${cls%%$'\t'*}"; fi
    [ -n "$cls" ] || cls=unknown
    rows="$rows$(jq -c --arg c "$cls" '{platform, project, at, class:$c, merged:((.prState // "") == "merged"),
      minutes:(if (.prState // "") == "merged" and .mergedSeenAt != null and .at != null and .mergedSeenAt >= .at then ((.mergedSeenAt - .at) / 60 | floor) else null end),
      deployed:(.redeployedSha != null),
      deployMinutes:(if .redeployedAt != null and .at != null and .redeployedAt >= .at then ((.redeployedAt - .at) / 60 | floor) else null end)}' <<<"$f")"$'\n'
  done < <(jq -c --argjson d "$days" --argjson now "$now" '.fires[] | select((.kind // "") != "codex" and (.preview // false) != true and (.status // "fired") == "fired")
    | select($d == 0 or (.at // 0) >= $now - $d * 86400)' <<<"$st")
  local out
  out="$(printf '%s' "$rows" | jq -cs --argjson d "$days" '
    def med: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else ((.[length / 2 - 1] + .[length / 2]) / 2 | floor) end;
    def agg: {handovers: length, merged: ([.[] | select(.merged)] | length),
              medianMinutes: ([.[] | .minutes | select(. != null)] | med),
              deployed: ([.[] | select(.deployed)] | length),
              medianDeployMinutes: ([.[] | .deployMinutes | select(. != null)] | med)};
    {days: $d, total: agg,
     projects: (group_by(.platform + "/" + .project) | map({platform: .[0].platform, project: .[0].project} + agg) | sort_by(-.handovers)),
     kinds: (group_by(.class) | map({kind: .[0].class} + agg) | sort_by(-.handovers))}')"
  if [ "$js" = 1 ]; then jq . <<<"$out"; return 0; fi
  jq -r '
    def rate: if .handovers == 0 then "-" else "\((.merged * 100 / .handovers) | floor) %" end;
    def mins: if .medianMinutes == null then "-" else "\(.medianMinutes) min" end;
    if .total.handovers == 0 then "Autofix: no hand-overs\(if .days > 0 then " in the last \(.days) days" else "" end) yet."
    else
      "Autofix\(if .days > 0 then ", last \(.days) days" else "" end): \(.total.handovers) hand-overs, \(.total.merged) ended in a merged fix (\(.total | rate)), median \(.total | mins) to the merge.",
      "(the time runs to the sync that first saw the merge, so it is an upper bound)",
      "The fix was deployed after \(.total.deployed) of them\(if .total.medianDeployMinutes == null then "" else ", median \(.total.medianDeployMinutes) min after the hand-over" end). A routine run has no price, so no cost per fix.",
      "",
      "By project:",
      (.projects[] | "  \(.platform)/\(.project): \(.handovers) hand-overs, \(.merged) merged (\(rate)), median \(mins)"),
      "",
      "By kind of error (a kind with few hand-overs says little):",
      (.kinds[] | "  \(.kind): \(.handovers) hand-overs, \(.merged) merged (\(rate))")
    end' <<<"$out"
}
