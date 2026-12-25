# shellcheck shell=bash
# lib/x-site-regress.sh — `deploys site-regress`: what got worse on the production sites since the last time: links that broke and
# security headers that disappeared. For after a deploy, when the old findings are known and only new ones matter.
#
#   deploys site-regress [<project>...] [--max 60] [--json]     exit 1: something is worse
#   deploys site-regress --accept [<project>...]                takes what is there now as the state to compare with
#
# Runs `deploys link-check` and `deploys headers-check`, compares each site with its entry in site-state.json and keeps the new
# state where nothing got worse; a worse site keeps its old entry, so it is reported until it is repaired or accepted. The first
# run only remembers. A site that did not answer is said and its entry stays. Asks the sites, changes nothing on them.
# Sourced by deploys; uses CONFIG_DIR, SELF, atomic_write, die, die_usage, json.
# x-command: site-regress | what got worse on the production sites since last time: links that broke, security headers that disappeared (exit 1) | deploys site-regress [<project>...] [--accept] [--max 60] [--json]

# site_regress_from <links JSON> <headers JSON> <state JSON> <accept 0|1>: {sites:[{project, new, down, broken:[url], lostHeaders:[name],
# repaired}], worse, state}. Pure.
site_regress_from() {
  jq -nc --slurpfile l <(printf '%s' "$1") --slurpfile h <(printf '%s' "$2") --slurpfile s <(printf '%s' "$3") --argjson acc "$4" '
    ([$l[0].sites[]? | {key:.project, value:{reached, broken:([.broken[].url] | unique)}}] | from_entries) as $lk
    | ([$h[0].sites[]? | {key:"\(.platform):\(.name)", value:(if .state == "down" then null else (.missing | unique) end)}] | from_entries) as $hd
    | $s[0] as $old
    | [($lk + $hd | keys[]) as $p | $old[$p] as $o
        | ($lk[$p].reached == true) as $lup | ($hd[$p] != null) as $hup
        | {broken:(if $lup then $lk[$p].broken else null end), missing:(if $hup then $hd[$p] else null end)} as $now
        | {project:$p, new:($o == null), down:($lup or $hup | not),
           broken:(if $o == null or $now.broken == null then [] else $now.broken - ($o.broken // $now.broken) end),
           lostHeaders:(if $o == null or $now.missing == null then [] else $now.missing - ($o.missing // $now.missing) end),
           repaired:(if $o == null or $now.broken == null then 0 else (($o.broken // []) - $now.broken) | length end)}
        | . + {state:(if .down then $o elif $acc == 1 or (.broken + .lostHeaders | length) == 0
            then {broken:($now.broken // $o.broken), missing:($now.missing // $o.missing)} else $o end)}]
    | {worse:([.[] | select(.broken + .lostHeaders | length > 0)] | length),
       state:($old + ([.[] | select(.state != null) | {key:.project, value:.state}] | from_entries)), sites:map(del(.state))}'
}

x_site_regress_main() {
  local max=60 acc=0 names=() f l h old out usage="Usage: deploys site-regress [<project>...] [--accept] [--max 1 to 1000] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --accept) acc=1 ;;
      --max) max="${2:-}"; [[ "$max" =~ ^[0-9]{1,4}$ ]] || die_usage "$usage"; shift ;;
      -*) die_usage "$usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  f="$CONFIG_DIR/site-state.json"; old='{}'
  if [ -s "$f" ]; then old="$(jq -ce 'if type == "object" then . else error end' "$f" 2>/dev/null)" || die "$f could not be read; it was left as it is (fix or remove it)."; fi
  l="$("$SELF" --json link-check ${names[@]+"${names[@]}"} --max "$max" --exit-zero)" && jq -e '.sites' <<<"$l" >/dev/null 2>&1 || die "The links could not be checked (deploys link-check)."
  h="$("$SELF" --json headers-check ${names[@]+"${names[@]}"} --exit-zero)" && jq -e '.sites' <<<"$h" >/dev/null 2>&1 || die "The headers could not be checked (deploys headers-check)."
  out="$(site_regress_from "$l" "$h" "$old" "$acc")" || die "The sites could not be compared."
  jq '.state' <<<"$out" | atomic_write "$f" || die "Could not write $f"
  if [ "${json:-0}" = 1 ]; then jq 'del(.state)' <<<"$out"
  else jq -r --argjson acc "$acc" 'if (.sites | length) == 0 then "No production address." else
      (.sites[] | if .down then "?  \(.project): did not answer, not compared" elif .new then "+  \(.project): remembered, compared from now on"
        elif (.broken + .lostHeaders | length) > 0 then "\(if $acc == 1 then "=" else "!" end)  \(.project)", (.broken[] | "     broken now: \(.)"), (.lostHeaders[] | "     header gone: \(.)")
        else "ok \(.project): nothing worse\(if .repaired > 0 then ", \(.repaired) link(s) repaired" else "" end)" end),
      (if .worse > 0 and $acc == 1 then "Accepted: this is the state to compare with now." elif .worse > 0 then "\(.worse) site(s) got worse. If it is meant to be so: deploys site-regress --accept" else empty end) end' <<<"$out"; fi
  [ "$acc" = 1 ] || jq -e '.worse == 0' <<<"$out" >/dev/null
}
