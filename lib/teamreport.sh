# shellcheck shell=bash
# `deploys config --report`: which shared files were read and when, and where this Mac differs from the team.
# Sourced by lib/team.sh. Reads only.
#
# The differences are the merge with this Mac's files against the merge without them (TEAM_NO_MAC=1): a value
# this Mac sets but the merge does not take (a looser rule) is no difference, since the team's rule counts.

# team_report_json: {sources:[...], differences:[{project, key, mac, team, files}]}; project null: not about one project.
team_report_json() {
  local eff team deny=false
  eff="$(team_effective)" || return 1
  team="$(TEAM_NO_MAC=1 DEPLOYS_NO_GITHUB=1 team_merge)" || return 1
  # window.json's "deny" closes times on top of the shared window (freeze_check reads it), so the merge never shows it.
  ! jq -e '(.deny // []) | length > 0' "$CONFIG_DIR/window.json" >/dev/null 2>&1 || deny=true
  jq -n --argjson eff "$eff" --argjson team "$team" --argjson deny "$deny" '
    def files: [(.from // "") | scan("vercel-repos\\.json|ignored\\.json|window\\.json|overrides\\.json")];
    def diff($project; $key; $e; $t):
      if $e == null or ($e | files | length) == 0 or $e.value == $t.value then empty
      # Where the team file says nothing, the remembered repo is only where this Mac finds the project.
      elif $t == null and $e.from == "vercel-repos.json" then empty
      else {project:$project, key:$key, mac:$e.value, team:$t.value, files:($e | files | unique)} end;
    {sources:$eff.sources,
     differences:(
       [ $team.projects | to_entries[] | .key as $p | .value as $t | ($eff.projects[$p] // {}) | to_entries[]
         | diff($p; .key; .value; $t[.key]) ]
       + [ $eff.groups | to_entries[] | diff(null; "group \(.key)"; .value; $team.groups[.key]) ]
       + [ ($eff.observers.value - $team.observers.value) | select(length > 0)
           | {project:null, key:"observers added", mac:., team:null, files:["overrides.json"]} ]
       + (if $deny then [{project:null, key:"window", mac:"adds its own closed times", team:null, files:["window.json"]}] else [] end))}'
}

team_report() {  # team_report <json: 1 or 0>
  local r
  r="$(team_report_json)" || die "Could not work out the team config (see above)"
  if [ "${1:-0}" = 1 ]; then printf '%s\n' "$r"; return 0; fi
  printf '%s\n' "$r" | jq -r '
    def v: if . == null then "—" elif type == "string" then . else tojson end;
    "Shared files read (deploys team refresh reads them again):",
    (if (.sources | length) == 0 then "  none (deploys team add <owner/repo>)" else empty end),
    (.sources[] | "  \(.repo)  \(if .found then .path elif .error then "not read" else "no deploy-center.json" end)"
       + (if .fetchedAt then "  read \(.fetchedAt | todate)" else "" end)
       + (if .stale then "  (old copy)" else "" end) + (if .error then "  error: \(.error)" else "" end)),
    "",
    (if (.differences | length) == 0 then "This Mac changes no shared setting."
     else "This Mac differs from the team:",
       (.differences[] | "  \(.project // "every project")  \(.key): \(.mac | v)"
          + (if .team != null then " (team: \(.team | v))" else "" end) + "  [\(.files | join(", "))]") end)'
}
