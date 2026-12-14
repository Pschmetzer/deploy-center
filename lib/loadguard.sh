# shellcheck shell=bash
# lib/loadguard.sh — the load guard: Deploy Center steps back while the Mac is overloaded, and comes back when it has room.
#
#   deploys speed set loadguard on|off      off by default (speed.json "loadGuard"; also `deploys jobs loadguard on|off`)
#   deploys speed status [--json]           .loadGuard: {on, throttled, since, level, reasons, workers}
#
# Each speed round and each normal pass of `deploys prs` asks `deploys perf` first (perf_snapshot). Throttled when it
# says RED (load far above the cores, memory pressure critical, swap nearly full and growing) or memory is getting tight
# (pressure at warn, swapping out, swap low): the step comes before RAM and swap run out. While throttled:
#   - the speed mode runs a quarter of its workers (at least one) and no longer waits for the load alone: what is left
#     for this Mac is light (GitHub merges and updates); memory and swap still stop a round, as before
#   - heavy work leaves this Mac: a conflict goes to the Claude routine of `deploys prs set cloudResolve` when that is set
#     up, else it waits (no attempt counted); local checks of repos without CI (lib/prscheck.sh) wait
# Back to full power once perf says GREEN and memory is not tight, at the earliest 5 minutes after the step back (so it
# does not flap). One notification each way. Nothing here deploys or stops a process.
# State: loadguard-state.json in the config folder. Sourced by deploys; uses CONFIG_DIR, speed_conf (lib/x-speed.sh),
# perf_snapshot (lib/perf.sh), atomic_write, af_notify.

lg_state_file() { echo "$CONFIG_DIR/loadguard-state.json"; }
lg_state() { { [ -s "$(lg_state_file)" ] && jq -c 'if type == "object" then . else {} end' "$(lg_state_file)" 2>/dev/null; } || echo '{}'; }
lg_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_NOW:-}" ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
lg_on() { declare -F speed_conf >/dev/null && speed_conf | jq -e '.loadGuard == true' >/dev/null 2>&1; }

# Seam: the tests hand in the perf status (DEPLOYS_LOADGUARD_SNAPSHOT); else deploys perf reads the Mac now.
lg_snapshot() {
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_LOADGUARD_SNAPSHOT+x}" ]; then printf '%s' "$DEPLOYS_LOADGUARD_SNAPSHOT"; return 0; fi
  declare -F perf_snapshot >/dev/null || return 1
  perf_snapshot 2>/dev/null
}

# lg_check: reads the Mac, updates the state, prints "throttled" or "full". Off (or perf not readable): "full", and a
# guard that was throttled lets go.
lg_check() {
  local snap now st was res
  now="$(lg_now)"; st="$(lg_state)"; was="$(jq -r '.throttled // false' <<<"$st")"
  if ! lg_on; then
    [ "$was" != true ] || jq -cn --argjson now "$now" '{throttled: false, since: null, at: $now, level: null, reasons: []}' | atomic_write "$(lg_state_file)" 2>/dev/null || true
    echo full; return 0
  fi
  snap="$(lg_snapshot)" || snap=""
  if [ -z "$snap" ] || ! jq -e '.level' >/dev/null 2>&1 <<<"$snap"; then
    [ "$was" != true ] || jq -cn --argjson now "$now" '{throttled: false, since: null, at: $now, level: null, reasons: []}' | atomic_write "$(lg_state_file)" 2>/dev/null || true
    echo full; return 0
  fi
  res="$(jq -c --argjson st "$st" --argjson now "$now" '
    (.level == "red" or .memoryTight == true) as $tight
    | (.level != "red" and (.memoryTight != true)) as $room   # a busy (yellow) Mac with memory to spare is room enough
    | (if $tight then true
       elif ($st.throttled == true) and ($room | not) then true
       elif ($st.throttled == true) and ($now - ($st.since // 0)) < 300 then true
       else false end) as $t
    | {throttled: $t, since: (if $t then (if $st.throttled == true then $st.since else $now end) else null end), at: $now, level,
       reasons: ((.reasons // []) + (if .memoryTight == true and .level != "red" then ["memory is getting tight"] else [] end) | unique),
       load: (.load.perCore // null), cores: (.load.cores // null)}' <<<"$snap")" || { echo full; return 0; }
  printf '%s' "$res" | atomic_write "$(lg_state_file)" 2>/dev/null || true
  if [ "$(jq -r .throttled <<<"$res")" = true ]; then
    [ "$was" = true ] || af_notify "$(if declare -F disk_de >/dev/null && disk_de; then echo "Deploy Center tritt kürzer: der Mac ist überlastet. Weniger Worker, Konflikte und Prüfungen in die Cloud oder Pause."; else echo "Deploy Center steps back: the Mac is overloaded ($(jq -r '.reasons | join("; ")' <<<"$res")). Fewer speed workers, conflicts and checks go to the cloud or wait."; fi)" >/dev/null 2>&1 || true
    echo throttled
  else
    [ "$was" != true ] || af_notify "$(if declare -F disk_de >/dev/null && disk_de; then echo "Wieder volle Leistung: der Mac hat wieder Luft."; else echo "Deploy Center is back at full power: the Mac has room again."; fi)" >/dev/null 2>&1 || true
    echo full
  fi
}

# lg_workers <full>: the workers while throttled, a quarter (at least one).
lg_workers() { local w=$(( $1 / 4 )); [ "$w" -ge 1 ] || w=1; echo "$w"; }

# For speed status: {on, throttled, since, level, reasons}.
lg_status_json() {
  jq -c --argjson on "$(lg_on && echo true || echo false)" '{on: $on, throttled: ($on and .throttled == true), since: (if $on then .since else null end),
    level: (.level // null), reasons: (.reasons // []), at: (.at // null)}' <<<"$(lg_state)"
}
