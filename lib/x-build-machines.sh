# shellcheck shell=bash
# lib/x-build-machines.sh — `deploys build-machines`: which machine builds each Vercel project, and what is billed
# on top. Reads only.
#
#   deploys build-machines [--json]
#
# `resourceConfig` of each project (GET /v10/projects,
# https://vercel.com/docs/rest-api/projects/retrieve-a-list-of-projects): buildMachineType (basic, standard, enhanced,
# turbo, elastic), buildMachineSelection (fixed, elastic) and elasticConcurrencyEnabled (on-demand concurrent builds).
# Marked as costly: enhanced, turbo, elastic and on-demand concurrent builds; all are changed in the project's
# "Build and Deployment" settings at Vercel, which each marked line links to. The app shows the mark in the Costs sheet.
# Sourced by deploys; uses die_usage, json, vercel_projects, vercel_slug.
# x-command: build-machines | the build machine of each Vercel project and on-demand builds, the costly settings marked with their settings page (reads only) | deploys build-machines [--json]

# bm_from <projects> <team slug or "">: [{project, machine, selection, onDemand, costly:[why], url}], the marked ones
# first. A field Vercel does not send is null. Pure.
bm_from() {
  jq -c --arg s "$2" 'map((.resourceConfig // {}) as $r | ($r.buildMachineType // null) as $m
    | ($r.buildMachineSelection // null) as $sel | ($r.elasticConcurrencyEnabled // false) as $od
    | {project:.name, machine:$m, selection:$sel, onDemand:($od == true),
       costly:[ (if $sel == "elastic" or $m == "elastic" then "elastic machine"
                 elif $m == "enhanced" or $m == "turbo" then "\($m) machine" else empty end),
                (if $od == true then "on-demand concurrent builds" else empty end) ],
       url:(if $s == "" then null else "https://vercel.com/\($s)/\(.name | @uri)/settings/build-and-deployment" end)})
    | sort_by([(.costly | length == 0), .project])' <<<"$1"
}

x_build_machines_main() {
  local all out usage="Usage: deploys build-machines [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  all="$(vercel_projects)" || return 1
  out="$(bm_from "$all" "$(vercel_slug)")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if length == 0 then "No Vercel projects."
    else (.[] | "\(.project)  \(.machine // "default")\(if .costly == [] then "" else "  COSTLY: \(.costly | join(", "))" + (if .url then "  \(.url)" else "" end) end)"),
      "\([.[] | select(.costly != [])] | length) of \(length) with a costly setting." end' <<<"$out"
}
