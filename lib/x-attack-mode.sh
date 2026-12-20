# shellcheck shell=bash
# lib/x-attack-mode.sh — `deploys attack-mode`: Vercel's Attack Challenge Mode for a project, on for a set time.
#
#   deploys attack-mode <project> on [--hours <n>] [--yes]     for n hours (default 1), then Vercel ends it
#   deploys attack-mode <project> off [--yes]
#
# POST /v1/security/attack-mode {projectId, attackModeEnabled, attackModeActiveUntil (ms)}
# (https://vercel.com/docs/rest-api/security/update-attack-challenge-mode). While on, visitors get a challenge page.
# Always with an end: never on for good from here. Asks first.
# Sourced by deploys; uses die, die_usage, require_write, confirm_live, vercel_call, journal_cli, DEPLOYS_NOW (tests).
# x-command: attack-mode | switch Vercel's Attack Challenge Mode on for some hours, or off | deploys attack-mode <project> on [--hours <n>]|off [--yes] | status [--json]

x_attack_mode_main() {
  local p="" to="" hours=1 yes="" pid now body err msg out
  local usage="Usage: deploys attack-mode <project> on [--hours <n>]|off [--yes] | status [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --hours) hours="${2:-}"; [[ "$hours" =~ ^[1-9][0-9]{0,2}$ ]] && [ "$hours" -le 168 ] || die_usage "--hours takes a whole number of hours, 1 to 168 (a week: never on for good). $usage"; shift ;;
      --yes) yes=1 ;;
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      on|off|status) if [ -z "$p" ]; then p="$1"; else to="$1"; fi ;;
      *) [ -z "$p" ] || die_usage "$usage"; case "$1" in *[!A-Za-z0-9._-]*) die_usage "Not a project name: $1" ;; esac; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] && [ -n "$to" ] || die_usage "$usage"
  [ "$to" = status ] || require_write "attack-mode $to"
  local info; info="$(vercel_call "/v9/projects/$p")" || info=""
  pid="$(jq -r '.id // empty' <<<"$info")" || pid=""
  [ -n "$pid" ] || die "Could not read the Vercel project $p"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  if [ "$to" = status ]; then
    out="$(jq -c --arg p "$p" --argjson now "$now" '.security as $s | ($s.attackModeActiveUntil // null) as $u
      | ($s.attackModeEnabled == true and ($u == null or $u > $now * 1000)) as $on
      | {project:$p, on:$on, until:(if $on and $u != null then ($u / 1000 | floor | todate) else null end)}' <<<"$info")" || die "Could not read the Vercel project $p"
    if [ "${json:-0}" = 1 ]; then echo "$out"
    else jq -r '"Attack Challenge Mode of \(.project) is \(if .on then "on" + (if .until then " until " + .until else "" end) else "off" end)."' <<<"$out"; fi
    return 0
  fi
  if [ "$to" = on ]; then
    msg="Switch Attack Challenge Mode on for $p for $hours h? Visitors get a challenge page first."
    body="$(jq -nc --arg i "$pid" --argjson u "$(( (now + hours * 3600) * 1000 ))" '{projectId:$i, attackModeEnabled:true, attackModeActiveUntil:$u}')"
  else
    msg="Switch Attack Challenge Mode off for $p?"
    body="$(jq -nc --arg i "$pid" '{projectId:$i, attackModeEnabled:false}')"
  fi
  confirm_live "$msg" "$yes" "deploys attack-mode $p $to$([ "$to" = on ] && echo " --hours $hours")" || return 1
  local f rc=0; f="$(mktemp)"; printf '%s' "$body" > "$f"
  err="$(vercel_call /v1/security/attack-mode --method POST --input "$f" 2>&1 >/dev/null)" || rc=$?
  rm -f "$f"
  [ "$rc" = 0 ] || die "Vercel: could not switch attack mode $to for $p${err:+ ($err)}"
  # "other", not "live": no deploy, so it counts in no deploy number and ends no outage.
  journal_cli vercel "$p" other "Attack Challenge Mode $to$([ "$to" = on ] && echo " for $hours h") from the terminal"
  echo "Attack Challenge Mode of $p is $to$([ "$to" = on ] && echo " for $hours h")."
}
