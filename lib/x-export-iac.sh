# shellcheck shell=bash
# lib/x-export-iac.sh — `deploys export-iac [<project>...] [--json]`: the auto-deploy state of your projects as the lines
# that keep it off in the repository itself (IDEEN-NEU #176). Auto-deploy that Deploy Center switched off in the host's
# dashboard can come back with a re-import or a Blueprint sync; the same setting in a file in the repo cannot.
#
# For each project whose auto-deploy is OFF now it prints the lines to commit:
#   Vercel   "git": {"deploymentEnabled": false} in the project's vercel.json (GET deploys are then started by you)
#   Render   autoDeployTrigger: off on the service in render.yaml
# Other hosts are named with "no file setting known". Projects with auto-deploy ON are listed but get no lines (this
# never turns it off; that is `deploys guard`). Nothing is written: copy the lines yourself, review, commit. Reads only
# (one list of the projects). Sourced by deploys; uses all_json, die_usage, json.
# --keep-previews (Vercel only) is the second mode: instead of disconnecting Git, the project stays connected and
# vercel.json switches off only the production branch, so other branches and pull requests still get previews.
# x-command: export-iac | the lines for vercel.json / render.yaml that keep auto-deploy off in the repo, for the projects where it is off now (prints only) | deploys export-iac [<project>...] [--keep-previews] [--json]

# stdin: the project list JSON; $1..: names. Vercel projects only, whatever their state now.
iac_preview_rows() {
  jq -c --argjson n "$(printf '%s\n' "$@" | jq -Rnc '[inputs | select(length > 0)]')" '
    [ .[] | select(.platform == "vercel")
      | select(($n | length) == 0 or (.name as $x | $n | index($x) or index("vercel:\($x)")))
      | (.ref // "") as $r | (if $r == "" then "main" else $r end) as $b
      | {platform, name, auto: .auto, file: "vercel.json", branch: $b, branchGuessed: ($r == ""),
         lines: ["{", "  \"git\": { \"deploymentEnabled\": { \($b | tojson): false } }", "}"]} ]'
}

iac_preview_text() {  # stdin: iac_preview_rows
  jq -r '.[] |
    "# vercel/\(.name): a push to \(.branch) builds nothing, other branches and pull requests still get previews.",
    (if .branchGuessed then "# The production branch is not known here; \"main\" is assumed: check it in the project settings." else empty end),
    "# Put this in vercel.json and commit it to \(.branch):", (.lines[]),
    (if .auto == false then "# Git is disconnected now. After that commit: deploys autodeploy allow vercel \(.name) forever"
     else "# Keep the guard from disconnecting Git: deploys autodeploy allow vercel \(.name) forever" end), ""'
  echo "# Deploy Center cannot see the file: it still shows these projects as deploying on every push."
  echo "# Nothing was written or changed."
}

iac_rows() {  # stdin: the project list JSON; $1..: names. {platform, name, auto, file, lines}
  jq -c --argjson n "$(printf '%s\n' "$@" | jq -Rnc '[inputs | select(length > 0)]')" '
    [ .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | {platform, name, auto: .auto}
      | . + (if .auto != false then {file: (if .platform == "vercel" then "vercel.json" elif .platform == "render" then "render.yaml" else null end), lines: []}
             elif .platform == "vercel" then {file: "vercel.json", lines: ["{", "  \"git\": { \"deploymentEnabled\": false }", "}"]}
             elif .platform == "render" then {file: "render.yaml", lines: ["autoDeployTrigger: off"]}
             else {file: null, lines: []} end) ]'
}

x_export_iac_main() {
  local names=() all rows previews="" usage="Usage: deploys export-iac [<project>...] [--keep-previews] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      --keep-previews) previews=1 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  if [ -n "$previews" ]; then
    rows="$(iac_preview_rows "${names[@]+"${names[@]}"}" <<<"$all")"
    if [ "${#names[@]}" -gt 0 ] && [ "$(jq length <<<"$rows")" = 0 ]; then die "No such Vercel project: ${names[*]} (--keep-previews is for Vercel only)"; fi
    if [ "${json:-0}" = 1 ]; then jq -c '{projects: .}' <<<"$rows"; return 0; fi
    [ "$(jq length <<<"$rows")" -gt 0 ] || { echo "No Vercel projects."; return 0; }
    iac_preview_text <<<"$rows"; return 0
  fi
  rows="$(iac_rows "${names[@]+"${names[@]}"}" <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ "$(jq length <<<"$rows")" = 0 ]; then die "No such project: ${names[*]}. The projects: deploys list"; fi
  if [ "${json:-0}" = 1 ]; then jq -c '{projects: .}' <<<"$rows"; return 0; fi
  [ "$(jq length <<<"$rows")" -gt 0 ] || { echo "No projects."; return 0; }
  jq -r '.[] |
    if .auto == true then "# \(.platform)/\(.name): auto-deploy is ON now, no lines (turn it off first: deploys guard, or the host)"
    elif .auto == null then "# \(.platform)/\(.name): auto-deploy state unknown, no lines"
    elif .file == null then "# \(.platform)/\(.name): auto-deploy is off; no file setting known for this host"
    else "# \(.platform)/\(.name): auto-deploy is off. Put this in \(.file) of the repository and commit it:", (.lines[]), "" end' <<<"$rows"
  echo "# Nothing was written or changed."
}
