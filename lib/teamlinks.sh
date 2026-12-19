# shellcheck shell=bash
# The links and the severities of deploy-center.json (docs/TEAM.md, Links and Severities): checked in TEAM_VALIDATE
# (lib/team.sh, which sources this file) and read by `deploys open <project> runbook|monitoring|...`.
team_link_jq() { printf '%s' '
# A link of the team file (runbook, monitoring, dashboard, incident tool, contact): https, no user or password, a host, 500 characters at most.
def link($at): if type == "string" and length <= 500 and test("^https://[A-Za-z0-9.-]+\\.[A-Za-z]{2,}(:[0-9]+)?([/?#][^\\s]*)?$") then empty
    else "\($at): must be an https:// address of at most 500 characters, without a user or password" end;
def links($at): (("runbookUrl","monitoringUrl","dashboardUrl","incidentUrl","contactUrl") as $k | select(has($k)) | .[$k] | link("\($at)\($k)"));
# "severities": what SEV1 to SEV4 mean in this team (the iPhone app shows it when an incident is rated).
def severities: select(has("severities")) | .severities | if type != "object" then "severities: must be an object" else
    unknown(["sev1","sev2","sev3","sev4"]; "severities."),
    (to_entries[] | select((.value | type == "string" and length > 0 and length <= 200) | not) | "severities.\(.key): a text of 1 to 200 characters") end;
'; }

# team_link <project> <runbook|monitoring|dashboard|incident|contact>: the project's link of deploy-center.json (its own, else the
# file's), https only: a team file is written by anyone who may push. Exit 1 with a message when there is none.
team_link() {
  local u
  u="$(team_effective | jq -r --arg p "$1" --arg k "${2}Url" '.projects[$p][$k].value // empty | strings')"
  [ -n "$u" ] || { echo "No ${2}Url for $1 in deploy-center.json (docs/TEAM.md, Links)" >&2; return 1; }
  case "$u" in https://*) printf '%s\n' "$u" ;; *) echo "Not opened: the ${2}Url of $1 is not https://" >&2; return 1 ;; esac
}
