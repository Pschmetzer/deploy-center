#!/bin/bash
# deploys-prompt.sh — a short segment for a shell prompt or the tmux status line: "✗1 ⚙1 ⏳3" (failed, building,
# waiting; a count that is 0 is left out), nothing when everything is live. Read-only: it deploys nothing.
#
#   integrations/prompt/deploys-prompt.sh             the segment from the cache, at once; refreshes it in the background when old
#   integrations/prompt/deploys-prompt.sh --refresh   read the CLI now, write the cache, print the segment
#   integrations/prompt/deploys-prompt.sh --tmux      the same with tmux colours (#[fg=red] when something failed)
#   integrations/prompt/deploys-prompt.sh --waybar    one JSON line for a Waybar custom module: text, tooltip, class
#   integrations/prompt/deploys-prompt.sh --genmon    for the Xfce Generic Monitor: <txt> (red when failed) and <tool>
#   integrations/prompt/deploys-prompt.sh --prometheus  the counts as Prometheus metrics (node_exporter's textfile collector)
#   integrations/prompt/deploys-prompt.sh --mac       "Mac yellow, load 2.1" while this Mac is busy, from the perf agent (also with --tmux)
#
# A prompt runs this at every Enter, so it never waits for the network: it prints what the last refresh found and, when
# that is older than DEPLOYS_PROMPT_TTL seconds (default 300), starts one refresh in the background. The refresh reads
# `deploys status --json --no-github` and `deploys changed --json`, the same as the SwiftBar plugin and the Alfred filter.
#
# Env: DEPLOYS             the CLI (default: the app bundle, then deploys on PATH)
#      DEPLOYS_PROMPT_TTL  seconds before the cache counts as old (default 300)
#      DEPLOYS_PROMPT_DIR  where the cache lives (default: ${XDG_CACHE_HOME:-~/.cache}/deploy-center)
#      DEPLOYS_LANG        de: the --waybar and --genmon tooltip and --mac in German
#      DEPLOYS_GENMON_CLICK  a command for --genmon to run on a click (<txtclick>), e.g. deploys-rofi.sh --menu
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

mode=plain refresh=false mac=false
for a in "$@"; do
  case "$a" in
    --refresh) refresh=true ;;
    --tmux) mode=tmux ;;
    --waybar) mode=waybar ;;
    --genmon) mode=genmon ;;
    --prometheus) mode=prometheus ;;
    --mac) mac=true ;;
    -h|--help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "deploys-prompt: unknown option $a" >&2; exit 2 ;;
  esac
done

dir="${DEPLOYS_PROMPT_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/deploy-center}"
cache="$dir/prompt.json"
ttl="${DEPLOYS_PROMPT_TTL:-300}"
case "$ttl" in ''|*[!0-9]*) ttl=300 ;; esac

# Read the CLI and write {"failed":n,"building":n,"waiting":n,"at":epoch} atomically. Nothing is written when the CLI
# gives no list: the old cache stays (and keeps its age, so the next prompt tries again).
do_refresh() {
  local bin out waiting known
  bin="${DEPLOYS:-}"
  if [ -z "$bin" ]; then
    for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
      [ -x "$c" ] && { bin="$c"; break; }
    done
    [ -n "$bin" ] || bin="$(command -v deploys 2>/dev/null)"
  fi
  [ -n "$bin" ] && command -v "$bin" >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 1
  local src=0; out="$("$bin" status --json --no-github </dev/null 2>/dev/null)" || src=$?
  # An empty list with a failed exit is "nothing could be read" (an expired token), not "all live".
  jq -e --argjson rc "$src" 'type == "array" and (length > 0 or $rc == 0)' >/dev/null 2>&1 <<<"$out" || return 1
  local wrc=0; waiting="$("$bin" changed --json </dev/null 2>/dev/null)" || wrc=$?
  # A failed exit leaves projects of unknown state out of the list: the count of the waiting ones is then not known.
  known=true; [ "$wrc" = 0 ] || known=false
  jq -e 'type == "array"' >/dev/null 2>&1 <<<"$waiting" || { waiting='[]'; known=false; }
  mkdir -p "$dir" || return 1
  jq -c --argjson waiting "$waiting" --argjson known "$known" --argjson now "$(date +%s)" '
    # The phase the CLI gives decides (CRASHED, UNHEALTHY, ABANDONED and rejected are failed too); else the raw state.
    def failed: if (.phase | type) == "string" then .phase == "failed" else (.state // .lastState // "") | test("fail|error|crash|unhealthy|degraded|abandon|reject"; "i") end;
    def ref: "\(.platform):\(.name)";
    ($waiting | map(select(type == "object") | {key: ref, value: true}) | from_entries) as $w
    | map(select(type == "object"))
    | {failed: (map(select(failed)) | length),
       building: (map(select(.building and (failed | not))) | length),
       waiting: (map(select((.building | not) and (failed | not)) | select(ref as $r | $w | has($r))) | length),
       known: $known, at: $now}' <<<"$out" > "$cache.$$" && mv -f "$cache.$$" "$cache"
}

segment() {
  if [ "$mode" = waybar ]; then waybar; return 0; fi
  if [ "$mode" = genmon ]; then genmon; return 0; fi
  if [ "$mode" = prometheus ]; then prometheus; return 0; fi
  [ -f "$cache" ] || return 0
  # "?" after counts older than three times the TTL: the reads since then failed.
  jq -r --arg mode "$mode" --argjson now "$(date +%s)" --argjson ttl "$ttl" '
    . as $c
    | [ (if .failed > 0 then "✗\(.failed)" else empty end),
      (if .building > 0 then "⚙\(.building)" else empty end),
      (if .waiting > 0 then "⏳\(.waiting)" else empty end) ] | join(" ")
    | if . == "" then empty
      else . + (if ($now - ($c.at // $now)) > ($ttl * 3) then "?" else "" end)
      | if $mode == "tmux" and $c.failed > 0 then "#[fg=red]\(.)#[default]" else . end end' "$cache" 2>/dev/null
}

# Waybar's custom module with "return-type": "json": always one line. An empty text hides the module; the class
# (failed, building, waiting, live, unknown) is for CSS (#custom-deploys.failed).
waybar() {
  local de=false
  case "${DEPLOYS_LANG:-}" in de*) de=true ;; esac
  if [ ! -f "$cache" ]; then
    if $de; then echo '{"text":"","tooltip":"Deploy Center: noch nicht gelesen","class":"unknown"}'
    else echo '{"text":"","tooltip":"Deploy Center: not read yet","class":"unknown"}'; fi
    return 0
  fi
  jq -c --argjson de "$de" --argjson now "$(date +%s)" --argjson ttl "$ttl" '
    def w(en; de): if $de then de else en end;
    [ (if .failed > 0 then "✗\(.failed)" else empty end),
      (if .building > 0 then "⚙\(.building)" else empty end),
      (if .waiting > 0 then "⏳\(.waiting)" else empty end) ] as $p
    | [ (if .failed > 0 then "\(.failed) " + w("failed"; "fehlgeschlagen") else empty end),
        (if .building > 0 then "\(.building) " + w("building"; if .building == 1 then "baut" else "bauen" end) else empty end),
        (if .waiting > 0 then "\(.waiting) " + w("waiting"; if .waiting == 1 then "wartet" else "warten" end) else empty end) ] as $t
    | {text: (($p | join(" ")) + (if ($p | length) > 0 and ($now - (.at // $now)) > ($ttl * 3) then "?" else "" end)),
       tooltip: ("Deploy Center: " + (if ($t | length) > 0 then ($t | join(", ")) elif .known == false then w("nothing failed or building"; "nichts fehlgeschlagen oder im Bau") else w("everything is live"; "alles ist live") end)
                 + (if .known == false then w(" (waiting not read)"; " (Wartendes nicht gelesen)") else "" end)
                 + (if ($now - (.at // $now)) > ($ttl * 3) then w(" (as of \(($now - .at) / 60 | floor) min ago)"; " (Stand vor \(($now - .at) / 60 | floor) Min.)") else "" end)),
       class: (if .failed > 0 then "failed" elif .building > 0 then "building" elif .waiting > 0 then "waiting" elif .known == false then "unknown" else "live" end)}' "$cache" 2>/dev/null \
    || echo '{"text":"","class":"unknown"}'
}

# The Xfce Generic Monitor reads XML-like tags: <txt> (Pango markup, so the counts can be red), <tool> for the tooltip
# and <txtclick> for a command to run on a click (the plugin takes it as written). An empty <txt> leaves the panel item
# blank while everything is live.
genmon() {
  local de=false
  case "${DEPLOYS_LANG:-}" in de*) de=true ;; esac
  if [ ! -f "$cache" ]; then
    if $de; then printf '<txt></txt><tool>Deploy Center: noch nicht gelesen</tool>\n'
    else printf '<txt></txt><tool>Deploy Center: not read yet</tool>\n'; fi
    return 0
  fi
  jq -r --argjson de "$de" --argjson now "$(date +%s)" --argjson ttl "$ttl" --arg click "${DEPLOYS_GENMON_CLICK:-}" '
    def w(en; de): if $de then de else en end;
    ([ (if .failed > 0 then "✗\(.failed)" else empty end),
       (if .building > 0 then "⚙\(.building)" else empty end),
       (if .waiting > 0 then "⏳\(.waiting)" else empty end) ] | join(" ")) as $s
    | [ (if .failed > 0 then "\(.failed) " + w("failed"; "fehlgeschlagen") else empty end),
        (if .building > 0 then "\(.building) " + w("building"; if .building == 1 then "baut" else "bauen" end) else empty end),
        (if .waiting > 0 then "\(.waiting) " + w("waiting"; if .waiting == 1 then "wartet" else "warten" end) else empty end) ] as $t
    | "<txt>" + (if .failed > 0 then "<span foreground=\"#e5534b\">\($s)</span>" else $s end) + "</txt>"
      + "<tool>Deploy Center: " + (if ($t | length) > 0 then ($t | join(", ")) elif .known == false then w("nothing failed or building"; "nichts fehlgeschlagen oder im Bau") else w("everything is live"; "alles ist live") end)
      + (if .known == false then w(" (waiting not read)"; " (Wartendes nicht gelesen)") else "" end)
      + (if ($now - (.at // $now)) > ($ttl * 3) then w(" (as of \(($now - .at) / 60 | floor) min ago)"; " (Stand vor \(($now - .at) / 60 | floor) Min.)") else "" end) + "</tool>"
      + (if $click == "" then "" else "<txtclick>\($click)</txtclick>" end)' "$cache" 2>/dev/null \
    || printf '<txt></txt>\n'
}

# Prometheus text format, for node_exporter's textfile collector (a cron job writes it into a .prom file). Before the
# first read there is nothing to report, so nothing is printed. No project names: only the counts and the time.
prometheus() {
  [ -f "$cache" ] || return 0
  jq -r '
    "# HELP deploycenter_prompt_projects Projects by state, as Deploy Center counts them (failed, building, waiting).",
    "# TYPE deploycenter_prompt_projects gauge",
    "deploycenter_prompt_projects{state=\"failed\"} \(.failed // 0)",
    "deploycenter_prompt_projects{state=\"building\"} \(.building // 0)",
    "deploycenter_prompt_projects{state=\"waiting\"} \(.waiting // 0)",
    "# HELP deploycenter_prompt_waiting_known 1 when the waiting count could be read, 0 when it could not.",
    "# TYPE deploycenter_prompt_waiting_known gauge",
    "deploycenter_prompt_waiting_known \(if .known == false then 0 else 1 end)",
    "# HELP deploycenter_prompt_read_timestamp_seconds When the counts were read, in Unix time.",
    "# TYPE deploycenter_prompt_read_timestamp_seconds gauge",
    "deploycenter_prompt_read_timestamp_seconds \(.at // 0)"' "$cache" 2>/dev/null
}

# --mac: the load of this Mac, "Mac yellow, load 2.1", from the status the perf agent writes every minute (deploys perf install).
# Nothing while it is green, and nothing from a status older than 5 minutes. With --tmux red or yellow in colour.
if $mac; then
  de=false; case "${DEPLOYS_LANG:-}" in de*) de=true ;; esac
  jq -r --argjson de "$de" --arg mode "$mode" --argjson now "$(date +%s)" '
    select(.time > $now - 300 and (.level == "yellow" or .level == "red"))
    | (.load.perCore * 10 | round / 10 | tostring) as $l
    | (if $de then "Mac \({yellow: "gelb", red: "rot"}[.level]), Last \($l | sub("[.]"; ","))" else "Mac \(.level), load \($l)" end) as $s
    | if $mode == "tmux" then "#[fg=\(.level)]\($s)#[default]" else $s end' "${DEPLOYS_CONFIG:-$HOME/.config/deploys}/perf/status.json" 2>/dev/null
  exit 0
fi

if $refresh; then
  do_refresh || { echo "deploys-prompt: could not read the projects (run deploys status in a terminal to see why)" >&2; exit 1; }
  segment
  exit 0
fi

segment
# Old or missing: one refresh in the background. A lock folder keeps two prompts from starting two refreshes;
# a lock older than 10 minutes is from a refresh that died and is taken over.
age=999999
if [ -f "$cache" ]; then
  at="$(jq -r '.at // 0' "$cache" 2>/dev/null)"; case "$at" in ''|*[!0-9]*) at=0 ;; esac
  age=$(( $(date +%s) - at ))
fi
# A failed read is remembered: the next one starts a TTL later, not at every prompt (offline, an expired token).
tried="$(cat "$dir/prompt.failed" 2>/dev/null)"; case "$tried" in ''|*[!0-9]*) tried=0 ;; esac
if [ "$age" -ge "$ttl" ] && [ $(( $(date +%s) - tried )) -ge "$ttl" ]; then
  mkdir -p "$dir" 2>/dev/null || exit 0
  lock="$dir/prompt.lock"
  if [ -d "$lock" ] && [ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]; then rmdir "$lock" 2>/dev/null; fi
  if mkdir "$lock" 2>/dev/null; then
    ( trap 'rmdir "$lock" 2>/dev/null' EXIT; if do_refresh; then rm -f "$dir/prompt.failed"; else date +%s > "$dir/prompt.failed"; fi ) </dev/null >/dev/null 2>&1 &
    disown 2>/dev/null || true
  fi
fi
exit 0
