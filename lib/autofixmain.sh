# shellcheck shell=bash
# lib/autofixmain.sh — "is main still building?": after merges, the autofix run starts one Vercel preview build of
# the newest main commit per project (never two at once) and hands a red one to autofix. Part of autofix; these
# builds cost build minutes: deploys autofix main off stops them. Information only: nothing is deployed, no merge is held up.
# Uses from deploys and lib/autofixcfg.sh: with_heads, atomic_write, af_notify; from autofix_run: all, st, now, dry.

af_main_file() { echo "$CONFIG_DIR/autofix-main.json"; }
af_main_on_file() { echo "$CONFIG_DIR/autofix-main-on.json"; }
af_main_on() { ! { [ -f "$(af_main_on_file)" ] && jq -e '.on == false' "$(af_main_on_file)" >/dev/null 2>&1; }; }
af_main_state() { [ -s "$(af_main_file)" ] && jq -c 'if type == "object" then . else {} end' "$(af_main_file)" 2>/dev/null || echo '{}'; }
af_cfg_main() {  # af_cfg_main on|off|status [--json]
  case "${1:-status}" in
    on|off)
      mkdir -p "$CONFIG_DIR"
      jq -n --argjson on "$([ "$1" = on ] && echo true || echo false)" '{on:$on}' | atomic_write "$(af_main_on_file)" || die "Could not write $(af_main_on_file)"
      if [ "$1" = on ]; then echo "autofix: after merges, each Vercel project gets one preview build of its newest main commit per run (these cost build minutes)."
      else echo "autofix: no more preview builds of main."; fi ;;
    status)
      if [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then af_main_state | jq -c --argjson on "$(af_main_on && echo true || echo false)" '{on:$on, projects:.}'
      elif ! af_main_on; then echo off
      else echo on; af_main_state | jq -r 'to_entries[] | select(.value.redSince != null) | "\(.key): main is red since \(.value.redSince[0:7])"'; fi ;;
    *) die "Usage: deploys autofix main on|off|status [--json]" ;;
  esac
}

af_heads() { DEPLOYS_NO_GITHUB="" with_heads <<<"${all:?}"; }
af_preview_build() { "$SELF" vercel deploy-json "$1" --preview --sha "$2"; }  # <project> <sha>
# <deploy id>: ready, failed, canceled or building. `vercel status` takes the id alone and answers JSON.
af_preview_status() { "$SELF" vercel status "$1" | jq -r '.state // "" | if . == "READY" then "ready" elif . == "ERROR" then "failed" elif . == "CANCELED" then "canceled" else "building" end'; }

# The names whose main is red (a JSON array): they are not green, whatever production says.
af_main_red() { af_main_state | jq -c '[to_entries[] | select(.value.redSince != null) | "vercel/" + .key]'; }

# One step per project: read the running preview, else start one for a new head. Sets AF_MAIN_CANDS to the
# rows autofix should treat as failed: the preview's deploy id and commit, only while production itself is fine.
af_main_check() {
  local state heads p head lsha lstate e id out ph
  AF_MAIN_CANDS=""
  af_main_on || return 0
  state="$(af_main_state)"
  heads="$(af_heads 2>/dev/null)" || return 0
  while IFS=$'\t' read -r p head lsha lstate; do
    [ -n "$p" ] || continue
    e="$(jq -c --arg p "$p" '.[$p] // {}' <<<"$state")"
    if [ "$(jq -r '.state // ""' <<<"$e")" = building ]; then
      id="$(jq -r .id <<<"$e")"
      ph="$(af_preview_status "$id" 2>/dev/null </dev/null)" || ph=""
      case "$ph" in
        ready)  e="$(jq -c '. + {state:"green", green:.sha, redSince:null}' <<<"$e")" ;;
        failed) e="$(jq -c '. + {state:"red", redSince:(.redSince // .sha)}' <<<"$e")"; af_notify "Autofix: main of $p is red since $(jq -r '.redSince[0:7]' <<<"$e")." ;;
        canceled) e="$(jq -c '.state = "none"' <<<"$e")" ;;
      esac
    elif [ "$head" != "-" ] && [ "$head" != "$(jq -r '.sha // ""' <<<"$e")" ]; then
      if [ "$head" = "$lsha" ]; then   # production built this commit already: no second build
        [ "$lstate" != READY ] || e="$(jq -c --arg s "$head" '. + {sha:$s, state:"green", green:$s, redSince:null}' <<<"$e")"
      elif [ -n "${dry:-}" ]; then echo "autofix (dry run): would start a preview build of $p at ${head:0:7}."
      else
        out="$(af_preview_build "$p" "$head" 2>/dev/null </dev/null)" && id="$(jq -r '.id // empty' <<<"$out" 2>/dev/null)" || id=""
        if [ -n "$id" ]; then e="$(jq -c --arg s "$head" --arg i "$id" --arg l "$lsha" '. + {sha:$s, id:$i, state:"building", green:(.green // (if $l == "-" then null else $l end))}' <<<"$e")"
        else echo "autofix: the preview build of $p could not be started." >&2; fi
      fi
    fi
    state="$(jq -c --arg p "$p" --argjson e "$e" '.[$p] = $e' <<<"$state")"
  done < <(jq -r '.[] | select(.platform == "vercel" and .repo != null and (.paused | not) and .auto != true and .phase != "building")
    | [.name, (.headSha // "-"), (.latestSha // "-"), (.latestState // .lastState // "-")] | @tsv' <<<"$heads")
  [ -n "${dry:-}" ] || atomic_write "$(af_main_file)" <<<"$state"
  # A main that is green again ends what was handed over for it.
  st="$(jq -c --argjson s "$state" '.fires |= map(if .preview == true and $s[.project].redSince == null then . + {done:true, green:true} else . end)' <<<"$st")"
  AF_MAIN_CANDS="$(jq -c --argjson s "$state" '.[] | select(.platform == "vercel" and (.latestState // .lastState) != "ERROR") | . as $r
    | ($s[.name] // {}) as $e | select($e.state == "red" and $e.redSince != null)
    | . + {latestId:$e.id, latestSha:$e.sha, latestState:"ERROR", preview:true}' <<<"$all")"
  : "${AF_MAIN_CANDS:-}"   # read by autofix_run
}

# What the fire record keeps beyond the facts (state on stdin): bisect from the second attempt, preview.
af_mark() {  # <deploy id> <attempt> <candidate row json>
  jq --arg d "$1" --argjson n "$2" --argjson pv "$(jq '.preview == true' <<<"$3")" \
    '(.fires[] | select(.deployId == $d)) |= (if $n > 1 then .bisect = true else . end | if $pv then .preview = true else . end)'
}
