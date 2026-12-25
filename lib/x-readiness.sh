# shellcheck shell=bash
# lib/x-readiness.sh — `deploys readiness`: how well each project is protected, 0 to 100, and the next step worth taking.
#
#   deploys readiness [<project>...] [--min-score <n>] [--json]
#
# Five safeguards, 20 points each, read from this Mac (no network, nothing is changed):
#   check     a health path: `deploys verify` then asks it after a deploy, and rolls back when it does not answer
#   way-back  a successful deploy in the journal before the newest one, so there is something to roll back to
#   window    times without deploys that hold for it (window.json or the shared config's window and freeze)
#   budget    a monthly limit (budget.json, or a line of its own: project-budget)
#   approval  the shared config asks for an approval before production
# A project is every name the journal saw in the last year, less the ignored ones. Not every project needs all five: the score
# says what is there, not what is right. --min-score: exit 1 when a project is below it. Sourced by deploys; uses
# journal_all_file, INSIGHTS_JQ and ignored_list (lib/insights.sh), team_effective, CONFIG_DIR, die, die_usage, json.
# x-command: readiness | how well each project is protected (health path, way back, window, budget, approval), 0 to 100, with the next step (offline) | deploys readiness [<project>...] [--min-score <n>] [--json]

# readiness_from <now> <team config> <health paths> <local window rules> <budget?> <project budgets> <ignored> <names>: stdin is the journal.
readiness_from() {
  jq -cRs --argjson now "$1" --argjson eff "$2" --argjson hp "$3" --argjson win "$4" --argjson bud "$5" --argjson pb "$6" --argjson ign "$7" --argjson want "$8" "$INSIGHTS_JQ"'
    def filled: . != null and . != "" and . != [] and . != {} and . != false and . != 0;
    # A rule of window.json (the team config carries that file along) for this project, or for all.
    def holds($n): .projects == null or any(.projects | arrays[] | strings; ascii_downcase == ($n | ascii_downcase));
    [ lines($now; 366)[] | select((.platform | IN("cli", "claude", "disk") | not) and ((.name | type) == "string") and .name != "")
        | select(.result == "live" or .result == "forced" or .result == "failed" or started) ]
    | group_by([(.platform | tostring | ascii_downcase), .name])
    | map(.[0].name as $n | (.[0].platform | tostring) as $pl | ($eff.projects[$n] // {}) as $t
        | [ {id: "check", ok: (($t.health.value | filled) or ($t.checks.value | filled) or any($hp | to_entries[]; (.value | filled) and (.key == $n or .key == (($pl | ascii_downcase) + ":" + $n)))),
             next: "deploys health-paths \($n) --save"},
            {id: "way-back", ok: ((map(select(.result == "live")) | length) >= 2), next: "deploy it once more from here"},
            {id: "window", ok: (any($win[]; holds($n)) or ($t.window.value | if type == "object" and has("deny") then any(.deny[]?; holds($n)) else filled end) or ($t.freeze.value | filled)), next: "deploys freeze add fri 15:00"},
            {id: "budget", ok: ($bud or ($pb[$n].monthlyUsd // 0) > 0), next: "deploys budget set 50"},
            {id: "approval", ok: (($t.approvals.value // 0) | if type == "number" then . > 0 else false end), next: "approvals in deploy-center.json (docs/TEAM.md)"} ] as $c
        | {name: $n, platform: $pl, score: (($c | map(select(.ok)) | length) * 20), checks: ($c | map({id, ok})),
           next: ([$c[] | select(.ok | not) | {id, how: .next}][0])})
    | map(select(.name as $n | ($ign | index($n) | not) and ($want == [] or ($want | index($n)))))
    | {projects: sort_by(.score, .name)}'
}

x_readiness_main() {
  local min="" names=() want='[]' eff hp win bud=false pb jf out n
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --min-score) [[ "${2:-}" =~ ^[0-9]{1,3}$ ]] && [ "$2" -le 100 ] || die_usage "--min-score takes a number from 0 to 100"; min="$2"; shift ;;
      -*) die_usage "Usage: deploys readiness [<project>...] [--min-score <n>] [--json]" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  [ "${#names[@]}" = 0 ] || want="$(printf '%s\n' "${names[@]}" | jq -Rnc '[inputs]')"
  eff="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null)" || eff=""; jq -e 'type == "object"' <<<"${eff:-x}" >/dev/null 2>&1 || eff='{}'
  hp="$(jq -c 'if type == "object" then . else {} end' "$CONFIG_DIR/health-paths.json" 2>/dev/null)" && [ -n "$hp" ] || hp='{}'
  pb="$(jq -c '(.projects // {}) | if type == "object" then . else {} end' "$CONFIG_DIR/project-budgets.json" 2>/dev/null)" && [ -n "$pb" ] || pb='{}'
  win="$(jq -c '[(.deny // [])[] | objects]' "$CONFIG_DIR/window.json" 2>/dev/null)" && [ -n "$win" ] || win='[]'
  ! jq -e '(.monthlyUsd // 0) > 0' "$CONFIG_DIR/budget.json" >/dev/null 2>&1 || bud=true
  jf="$(journal_all_file)"
  out="$( { [ ! -s "$jf" ] || cat "$jf"; } | readiness_from "$(date +%s)" "$eff" "$hp" "$win" "$bud" "$pb" "$(ignored_list)" "$want")" || die "The journal could not be read."
  for n in ${names[@]+"${names[@]}"}; do jq -e --arg n "$n" 'any(.projects[]; .name == $n)' <<<"$out" >/dev/null || die "$n is not in the journal of the last year."; done
  if [ "${json:-0}" = 1 ]; then echo "$out"
  else jq -r 'if (.projects | length) == 0 then "No project in the journal of the last year yet." else
      (.projects[] | "\(.score)\t\(.name) (\(.platform))\t\([.checks[] | (if .ok then "+" else "-" end) + .id] | join(" "))\t\(if .next then "next: \(.next.how)" else "all five" end)") end' <<<"$out" | table; fi
  [ -z "$min" ] || ! jq -e --argjson m "$min" 'any(.projects[]; .score < $m)' <<<"$out" >/dev/null || return 1
}
