# shellcheck shell=bash
# lib/autofixmain.sh — "is main still building?": after merges, the autofix run starts one Vercel preview build of
# the newest main commit per project (never two at once) and hands a red one to autofix. Part of autofix; these
# builds cost build minutes: deploys autofix main off stops them. Information only: nothing is deployed, no merge is held up.
# Uses from deploys and lib/autofixcfg.sh: with_heads, atomic_write, af_notify; from autofix_run: all, st, now, dry.

af_main_file() { echo "$CONFIG_DIR/autofix-main.json"; }
af_main_on_file() { echo "$CONFIG_DIR/autofix-main-on.json"; }
af_main_on() { ! { [ -f "$(af_main_on_file)" ] && jq -e '.on == false' "$(af_main_on_file)" >/dev/null 2>&1; }; }
af_main_state() { [ -s "$(af_main_file)" ] && jq -c 'if type == "object" then . else {} end' "$(af_main_file)" 2>/dev/null || echo '{}'; }
af_main_history_file() { echo "$CONFIG_DIR/autofix-main-history.json"; }
af_main_history() { [ -s "$(af_main_history_file)" ] && jq -c 'if type == "object" then . else {} end' "$(af_main_history_file)" 2>/dev/null || echo '{}'; }
# Red seconds from $a to $b added to {day: seconds}, by local day (in steps of at most one hour).
AF_MAIN_SPAN='def span($a; $b): {x:$a, r:.} | until(.x >= $b; .x as $x | ([$b, $x - ($x % 3600) + 3600] | min) as $y | .r[$x | strflocaltime("%F")] += $y - $x | .x = $y) | .r;'
# The new entry of a project with "since" (when its main turned green or red) and "tick" (last seen).
af_main_mark() {  # <old entry> <new entry> <now>
  jq -c --argjson o "$1" --argjson t "$3" 'def color: if .redSince != null then "red" elif .green != null then "green" else null end;
    . + {tick:$t, since:(if color == null then null elif color == ($o | color) then ($o.since // $t) else $t end)}' <<<"$2"
}
# The time main was red since it was last seen goes into the history (35 days are kept).
af_main_count() {  # <project> <old entry> <now>
  [ "$(jq -r '.redSince != null and .tick != null' <<<"$2")" = true ] || return 0
  af_main_history | jq -c --arg p "$1" --argjson a "$(jq .tick <<<"$2")" --argjson b "$3" "$AF_MAIN_SPAN"'
    if $b > $a then .[$p] = ((.[$p] // {}) | span($a; $b) | to_entries | sort_by(.key) | .[-35:] | from_entries) else . end' | atomic_write "$(af_main_history_file)"
}
# The state with redHours ({day: hours}) per project; a red main counts up to now.
af_main_report() {
  af_main_state | jq -c --argjson h "$(af_main_history)" --argjson t "$(date +%s)" "$AF_MAIN_SPAN"'
    with_entries(.key as $p | .value |= (. + {redHours: ($h[$p] // {})})
      | .value |= (if .redSince != null and .tick != null and $t > .tick then .tick as $a | .redHours |= span($a; $t) else . end)
      | .value.redHours |= with_entries(.value |= ((. / 360 | round) / 10)))'
}
af_cfg_main() {  # af_cfg_main on|off|status [--json]
  case "${1:-status}" in
    on|off)
      mkdir -p "$CONFIG_DIR"
      jq -n --argjson on "$([ "$1" = on ] && echo true || echo false)" '{on:$on}' | atomic_write "$(af_main_on_file)" || die "Could not write $(af_main_on_file)"
      if [ "$1" = on ]; then echo "autofix: after merges, each Vercel project gets one preview build of its newest main commit per run (these cost build minutes)."
      else echo "autofix: no more preview builds of main."; fi ;;
    status)
      if [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then af_main_report | jq -c --argjson on "$(af_main_on && echo true || echo false)" '{on:$on, projects:.}'
      elif ! af_main_on; then echo off
      else
        echo on
        af_main_report | jq -r 'def at: if . == null then "" else " (" + strflocaltime("%F %H:%M") + ")" end;
          to_entries[] | .key as $p | .value as $v
          | (if $v.redSince != null then "\($p): main is red since \($v.redSince[0:7])\($v.since | at)" + (if $v.green != null then ", last green \($v.green[0:7])" else "" end)
             elif $v.green != null and $v.since != null then "\($p): main is green since \($v.since | strflocaltime("%F %H:%M"))" else empty end),
            ($v.redHours | to_entries | sort_by(.key) | .[-7:][] | "  red on \(.key): \(.value) h")'
        echo "Render has no preview builds: Render projects are not watched."
      fi ;;
    *) die "Usage: deploys autofix main on|off|status [--json]" ;;
  esac
}

af_heads() { DEPLOYS_NO_GITHUB="" with_heads "${all:?}"; }
af_preview_build() { "$SELF" vercel deploy-json "$1" --preview --sha "$2"; }  # <project> <sha>
# <deploy id>: ready, failed, canceled, blocked (Vercel refused it; no code error, never built) or building. `vercel status` takes the id alone and answers JSON.
af_preview_status() { "$SELF" vercel status "$1" | jq -r '.state // "" | if . == "READY" then "ready" elif . == "ERROR" then "failed" elif . == "CANCELED" then "canceled" elif . == "BLOCKED" then "blocked" else "building" end'; }
af_blocked_text() { echo "Autofix: Vercel blocked the preview build of $1 (often the commit author is not a member of the team), so it cannot say whether main works. Not a code error: autofix leaves it alone."; }  # <project>

# <project> <sha>: a build of exactly this commit failed already, preview or production: it would fail again.
af_sha_failed() {
  "$SELF" history "$1" 40 --json 2>/dev/null </dev/null \
    | jq -e --arg s "$2" 'any(.[]; .state == "ERROR" and ((.commit // "") | length) >= 7 and (.commit as $c | $s | startswith($c)))' >/dev/null 2>&1
}

# A merged fix is built as a preview before it goes to production: deploy, wait (building) or red. Says "deploy" when
# previews are off, the host is not Vercel, or one cannot be started: nothing is held up for good.
af_fix_gate() {  # af_fix_gate <platform> <project> <merge sha>
  local p="$2" sha="$3" state e id out ph
  if af_sha_failed "$p" "$sha"; then echo red; return 0; fi
  { [ "$1" = vercel ] && af_main_on; } || { echo deploy; return 0; }
  state="$(af_main_state)"; e="$(jq -c --arg p "$p" '.[$p] // {}' <<<"$state")"
  local old="$e" t; t="$(date +%s)"
  if [ "$(jq -r '.sha // ""' <<<"$e")" = "$sha" ]; then
    ph="$(jq -r '.state // ""' <<<"$e")"
    if [ "$ph" = building ]; then
      case "$(af_preview_status "$(jq -r .id <<<"$e")" 2>/dev/null </dev/null || true)" in
        ready) ph=green ;; failed) ph=red ;; canceled) echo deploy; return 0 ;; blocked) af_blocked_text "$p" >&2; echo deploy; return 0 ;; *) echo wait; return 0 ;;
      esac
    fi
    case "$ph" in
      red) e="$(jq -c '. + {state:"red", redSince:(.redSince // .sha), fix:false, fixRed:true}' <<<"$e")" ;;
      green) e="$(jq -c '. + {state:"green", green:.sha, redSince:null, fix:false, fixRed:false}' <<<"$e")" ;;
      *) echo deploy; return 0 ;;
    esac
  elif [ "$(jq -r 'select(.state == "building" and .fix == true) | "busy"' <<<"$e")" = busy ]; then echo wait; return 0
  else
    out="$(af_preview_build "$p" "$sha" 2>/dev/null </dev/null)" && id="$(jq -r '.id // empty' <<<"$out" 2>/dev/null)" || id=""
    [ -n "$id" ] || { echo deploy; return 0; }
    e="$(jq -c --arg s "$sha" --arg i "$id" '. + {sha:$s, id:$i, state:"building", fix:true, fixRed:false}' <<<"$e")"
    ph=""
  fi
  af_main_count "$p" "$old" "$t"; e="$(af_main_mark "$old" "$e" "$t")"
  jq -c --arg p "$p" --argjson e "$e" '.[$p] = $e' <<<"$state" | atomic_write "$(af_main_file)"
  case "$ph" in green) echo deploy ;; red) echo red ;; *) echo wait ;; esac
}

# The names whose main is red (a JSON array): they are not green, whatever production says.
af_main_red() { af_main_state | jq -c '[to_entries[] | select(.value.redSince != null) | "vercel/" + .key]'; }

# One step per project: read the running preview, else start one for a new head. Sets AF_MAIN_CANDS to the
# rows autofix should treat as failed: the preview's deploy id and commit, only while production itself is fine.
af_main_check() {
  local state heads p head lsha lstate e id out ph old t
  t="$(date +%s)"
  AF_MAIN_CANDS=""
  af_main_on || return 0
  state="$(af_main_state)"
  heads="$(af_heads 2>/dev/null)" || { echo "autofix main: the branch heads could not be read; no preview builds in this run" >&2; return 0; }
  while IFS=$'\t' read -r p head lsha lstate; do
    [ -n "$p" ] || continue
    e="$(jq -c --arg p "$p" '.[$p] // {}' <<<"$state")"; old="$e"
    if [ "$(jq -r '.state // ""' <<<"$e")" = building ]; then
      id="$(jq -r .id <<<"$e")"
      ph="$(af_preview_status "$id" 2>/dev/null </dev/null)" || ph=""
      case "$ph" in
        ready)  e="$(jq -c '. + {state:"green", green:.sha, redSince:null}' <<<"$e")" ;;
        failed) e="$(jq -c '. + {state:"red", redSince:(.redSince // .sha)}' <<<"$e")"; af_notify "Autofix: main of $p is red since $(jq -r '.redSince[0:7]' <<<"$e")." ;;
        canceled) e="$(jq -c '. + {state:"none", fix:false}' <<<"$e")" ;;
        blocked) e="$(jq -c '. + {state:"blocked", fix:false}' <<<"$e")"; af_notify "$(af_blocked_text "$p")" ;;
      esac
    # A preview of a merged fix is not replaced by one of a newer head before the fix is decided (af_fix_gate).
    elif [ "$head" != "-" ] && [ "$head" != "$(jq -r '.sha // ""' <<<"$e")" ] && [ "$(jq -r '.fix // false' <<<"$e")" != true ]; then
      if [ "$head" = "$lsha" ]; then   # production built this commit already: no second build
        case "$lstate" in
          READY) e="$(jq -c --arg s "$head" '. + {sha:$s, state:"green", green:$s, redSince:null}' <<<"$e")" ;;
          ERROR) e="$(jq -c --arg s "$head" '. + {sha:$s, state:"red", redSince:(.redSince // $s), fixRed:false}' <<<"$e")" ;;
        esac
      elif af_sha_failed "$p" "$head"; then   # failed once already: red without building it again
        e="$(jq -c --arg s "$head" '. + {sha:$s, state:"red", redSince:(.redSince // $s)}' <<<"$e")"
      elif [ -n "${dry:-}" ]; then echo "autofix (dry run): would start a preview build of $p at ${head:0:7}."
      else
        out="$(af_preview_build "$p" "$head" 2>/dev/null </dev/null)" && id="$(jq -r '.id // empty' <<<"$out" 2>/dev/null)" || id=""
        if [ -n "$id" ]; then e="$(jq -c --arg s "$head" --arg i "$id" --arg l "$lsha" --arg r "$lstate" '. + {sha:$s, id:$i, state:"building", fixRed:false, green:(.green // (if $l == "-" or $r != "READY" then null else $l end))}' <<<"$e")"
        else echo "autofix: the preview build of $p could not be started." >&2; fi
      fi
    fi
    [ -n "${dry:-}" ] || af_main_count "$p" "$old" "$t"
    e="$(af_main_mark "$old" "$e" "$t")"
    state="$(jq -c --arg p "$p" --argjson e "$e" '.[$p] = $e' <<<"$state")"
  done < <(jq -r '.[] | select(.platform == "vercel" and .repo != null and (.paused | not) and .auto != true and .phase != "building")
    | [.name, (.headSha // "-"), (.latestSha // "-"), (.latestState // .lastState // "-")] | @tsv' <<<"$heads")
  [ -n "${dry:-}" ] || atomic_write "$(af_main_file)" <<<"$state"
  # A main that is green again ends what was handed over for it.
  st="$(jq -c --argjson s "$state" '.fires |= map(if .preview == true and $s[.project].redSince == null then . + {done:true, green:true} else . end)' <<<"$st")"
  # A red fix preview goes on to the next autofix although production is red already: the fix was not deployed.
  AF_MAIN_CANDS="$(jq -c --argjson s "$state" '.[] | select(.platform == "vercel") | . as $r
    | ($s[.name] // {}) as $e | select($e.state == "red" and $e.redSince != null and ($e.fixRed == true or ($r.latestState // $r.lastState) != "ERROR"))
    | . + {latestId:$e.id, latestSha:$e.sha, latestState:"ERROR", preview:true}' <<<"$all")"
  : "${AF_MAIN_CANDS:-}"   # read by autofix_run
}

# What the fire record keeps beyond the facts (state on stdin): bisect from the second attempt, preview.
af_mark() {  # <deploy id> <attempt> <candidate row json>
  jq --arg d "$1" --argjson n "$2" --argjson pv "$(jq '.preview == true' <<<"$3")" \
    '(.fires[] | select(.deployId == $d)) |= (if $n > 1 then .bisect = true else . end | if $pv then .preview = true else . end)'
}
