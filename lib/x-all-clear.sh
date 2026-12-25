# shellcheck shell=bash
# lib/x-all-clear.sh — `deploys all-clear`: did anything build by itself this week? The good news too, not only the alarm.
#
#   deploys all-clear [--notify] [--json]     exit 1: a build nobody started here, or an auto-deploy that is on
#
# Reads `deploys triggers` (the last 24 hours) and keeps each day's result in all-clear.json for 14 days, so that a daily run (a
# schedule of your own, or the first look of the day) can say how the last 7 days were and how many of them were looked at: days
# without a look are never called quiet. --notify sends the line as a notice on this Mac, at most once in 7 days while all is
# well, at once when something was found. Starts nothing. Sourced by deploys; uses CONFIG_DIR, SELF, desktop_notify, now_parts,
# atomic_write, die, die_usage, json.
# x-command: all-clear | did anything build by itself in the last 7 days? the all-clear too, as a notice once a week with --notify (exit 1: something did) | deploys all-clear [--notify] [--json]

# all_clear_from <triggers JSON> <state JSON> <today>: the new state and the answer. Pure.
all_clear_from() {
  jq -nc --argjson t "$1" --argjson s "$2" --arg day "$3" 'def ago($n): ($day + "T00:00:00Z" | fromdateiso8601) - $n * 86400 | strftime("%Y-%m-%d");
    ([$t[] | select(.kind | test("-build$"))] | length) as $b | ([$t[] | select(.kind | IN("render-blueprint", "workflow"))] | length) as $on
    | ([$t[] | select(.kind == "unchecked")] | length) as $u
    # The last 24 hours reach into yesterday, so the same builds can be seen on two days: a day keeps its highest count.
    | (($s.days // {}) | with_entries(select(.key > ago(14)))) as $d
    | ($d + {($day): {builds:([$b, ($d[$day].builds // 0)] | max), on:$on, unchecked:$u}}) as $d
    | [$d | to_entries[] | select(.key > ago(7))] as $w
    | {state:{days:$d, told:($s.told // null)}, days:($w | length), builds:([$w[].value.builds] | add // 0), on:$on, unchecked:$u,
       found:([$t[] | select(.kind != "unchecked") | {kind, where, detail}] | .[0:10])}
    | .clear = (.builds == 0 and .on == 0)
    | .text = (if .builds > 0 then "\(.builds) build(s) in the last \(.days) day(s) that nobody started here (deploys triggers)"
        elif .on > 0 then "\(.on) auto-deploy(s) are on (deploys triggers)"
        elif .days < 7 then "No auto-deploy build found on the \(.days) day(s) looked at this week"
        else "No auto-deploy build found this week" end + (if .unchecked > 0 then "; \(.unchecked) could not be checked" else "" end))
    | .tell = (.clear == false or ((.unchecked == 0) and ((.state.told // "") <= ago(7))))'
}

x_all_clear_main() {
  local note=0 f t s today out usage="Usage: deploys all-clear [--notify] [--json]"
  while [ "$#" -gt 0 ]; do case "$1" in --notify) note=1 ;; *) die_usage "$usage" ;; esac; shift; done
  f="$CONFIG_DIR/all-clear.json"; today="$(now_parts)"; today="${today##* }"
  t="$("$SELF" --json triggers 2>/dev/null)" && jq -e 'type == "array"' <<<"$t" >/dev/null 2>&1 || die "What builds by itself could not be read (deploys triggers)."
  s="$(jq -c 'if type == "object" and ((.days // {}) | type) == "object" then . else {} end' "$f" 2>/dev/null)" || s='{}'; [ -n "$s" ] || s='{}'
  out="$(all_clear_from "$t" "$s" "$today")" || die "The days could not be counted."
  if [ "$note" = 1 ] && jq -e .tell <<<"$out" >/dev/null; then
    desktop_notify "$(jq -r .text <<<"$out")"
    ! jq -e .clear <<<"$out" >/dev/null || out="$(jq -c --arg d "$today" '.state.told = $d' <<<"$out")"
  fi
  jq .state <<<"$out" | atomic_write "$f" || die "Could not write $f"
  if [ "${json:-0}" = 1 ]; then jq 'del(.state, .tell)' <<<"$out"
  else jq -r '(if .clear then "✓ " else "! " end) + .text + ".", (.found[] | "  \(.kind)  \(.where)  \(.detail)")' <<<"$out"; fi
  jq -e .clear <<<"$out" >/dev/null
}
