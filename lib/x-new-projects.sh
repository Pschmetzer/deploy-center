# shellcheck shell=bash
# lib/x-new-projects.sh — `deploys new-projects`: projects that appeared on a platform since the last look, with whether
# a push deploys them (IDEEN-4 #116). A new Vercel project builds on every push from its first day; `deploys guard` turns
# that off on a schedule, this says it happened.
#
#   deploys new-projects [--json]      the new ones since the last run (the first run only remembers what is there)
#   deploys new-projects --peek        the same, without remembering them
#
# Remembered in seen-projects.json (platform:id). Exit 1 when there is a new one with auto-deploy on, for cron or a
# notification. Reads the platforms (deploys list --json); changes nothing there. Sourced by deploys; uses SELF,
# CONFIG_DIR, atomic_write, die, die_usage, json.
# x-command: new-projects | projects that appeared on a platform since the last look, and whether a push deploys them (exit 1: one does) | deploys new-projects [--peek] [--json]

# new_projects_from <seen json list or null> <list json>: {first, new:[{platform, name, id, auto}], seen:[keys]}
new_projects_from() {
  jq -nc --argjson seen "$1" --argjson l "$2" '
    def key: "\(.platform // "?"):\(.id // .name // "?")";
    ($l | map({platform: (.platform // "?"), name: (.name // "?"), id: (.id // null), auto: (.auto // null)} + {key: key})) as $all
    | {first: ($seen == null),
       new: (if $seen == null then [] else [ $all[] | select(.key as $k | $seen | index($k) | not) | del(.key) ] end),
       seen: ((($seen // []) + ($all | map(.key))) | unique)}'
}

x_new_projects_main() {
  local peek=0 f seen l out
  while [ "$#" -gt 0 ]; do
    case "$1" in --peek) peek=1 ;; *) die_usage "Usage: deploys new-projects [--peek] [--json]" ;; esac
    shift
  done
  f="$CONFIG_DIR/seen-projects.json"
  # Only a missing file is the first look: a damaged one would swallow the new projects and be overwritten.
  seen=null
  if [ -e "$f" ]; then
    seen="$(jq -c 'if type == "array" then . else error end' "$f" 2>/dev/null)" || seen=""
    [ -n "$seen" ] || die "$f could not be read; it was left as it is (fix or remove it)."
  fi
  l="$("$SELF" list --json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"${l:-x}" >/dev/null 2>&1 || die "The platforms could not be read (deploys list); nothing was remembered."
  out="$(new_projects_from "$seen" "$l")" || die "Could not compare the lists"
  [ "$peek" = 1 ] || jq -c '.seen' <<<"$out" | atomic_write "$f" || die "Could not write $f"
  if [ "${json:-0}" = 1 ]; then jq -c 'del(.seen)' <<<"$out"
  else jq -r --argjson peek "$peek" '
    if .first then "First look: \(.seen | length) projects remembered\(if $peek == 1 then " (not with --peek)" else "" end). The next run names the new ones."
    elif (.new | length) == 0 then "No new project since the last look."
    else "New since the last look:",
      (.new[] | "  \(.platform)/\(.name)  " + (if .auto == true then "auto-deploy ON: every push builds (deploys \(.platform) autodeploy-off \(.name))" elif .auto == false then "auto-deploy off" else "" end))
    end' <<<"$out"; fi
  [ "$(jq '[.new[] | select(.auto == true)] | length' <<<"$out")" = 0 ]
}
