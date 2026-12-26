# shellcheck shell=bash
# One autofix run: sync the fix PRs, then hand the next failed build over (`deploys autofix`).
# Sourced by deploys; uses the af_* helpers there and in lib/autofix*.sh.

af_cap_tell() {  # the daily cap holds a failed build back: said once in 24 h. Uses and changes autofix_run's st and now.
  [ "$(jq --argjson t "$now" '(.capToldAt // 0) > ($t - 86400)' <<<"$st")" != true ] || return 0
  st="$(jq -c --argjson t "$now" '.capToldAt = $t' <<<"$st")"
  echo "$st" | af_save
  af_notify "Autofix: the daily limit of $AUTOFIX_PER_DAY hand-overs is reached; the next failed build waits."
}

autofix_run() {  # autofix_run [dry] [<platform> <project> [again]]  (the two: --only, this one failure now)
  af_rule
  local dry="${1:-}" oplat="${2:-}" oname="${3:-}" again="${4:-}" lock all now trig st rc=0
  lock="$(af_lock)" || { [ -n "$oname" ] && return "$AF_LOCKED"; return 1; }
  log_rotate DeployCenter-autofix
  # Whatever ends the run (set -e, a signal), the lock goes with it: else every run for 30 minutes
  # says "running already".
  AF_RUN_LOCK="$lock"; trap_fn job_unlock "$AF_RUN_LOCK" 
  now="$(date +%s)"; trig="$(af_routine)"
  all="$(af_all)" || rc=1
  st="$(af_state)"

  af_sync_fires "$oplat" "$oname"
  AF_MAIN_CANDS=""; [ -n "$oname" ] || af_main_check; af_green_sweep; [ -n "$oname" ] || { af_hang_sweep; af_root_check; }
  # 2. Report what a build log cannot fix.
  [ -n "$oname" ] || echo "$all" | jq -r ".[] | select($AUTOFIX_REPORT_ONLY) | \"autofix: \(.platform) \(.name) is \(.lastState): not a build failure, left to you.\""

  # 3. Fire: at most one per run, within the caps. With --only: that one project, now, same rules.
  local cands c sha day_count proj_count text code resp prev out=0
  cands="$(echo "$all" | jq -c --arg pl "$oplat" --arg n "$oname" ".[] | select(\$n == \"\" or (.name == \$n and .platform == \$pl)) | select($AUTOFIX_FAILED and .latestId != null and .repo != null)")"; [ -z "$AF_MAIN_CANDS" ] || cands+=$'\n'"$AF_MAIN_CANDS"
  if [ -n "$oname" ] && [ -z "$cands" ]; then
    if [ "$(echo "$all" | jq --arg pl "$oplat" --arg n "$oname" '[.[] | select(.name == $n and .platform == $pl)] | length')" = 0 ]; then
      if [ "$rc" != 0 ]; then echo "autofix: $oplat could not be read; $oname is unknown for now." >&2; out=1
      else echo "autofix: no $oplat project named $oname." >&2; out="$AF_NOT_FAILED"; fi
    else echo "autofix: $oplat $oname has no failed build to fix."; out="$AF_NOT_FAILED"; fi
    job_unlock "$lock"; return "$out"
  fi
  day_count="$(echo "$st" | jq --argjson t "$now" '[.fires[] | select(.status != "ratelimited" and .status != "unsupported" and (.kind // "") == "" and .at > ($t - 86400))] | length')"
  local pat af_run eng brake; af_run="$(af_local_alive 2>/dev/null || echo '[]')"; eng="$(af_engine)"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    p="$(echo "$c" | jq -r .name)"; plat="$(echo "$c" | jq -r .platform)"; repo="$(echo "$c" | jq -r .repo)"
    did="$(echo "$c" | jq -r .latestId)"; sha="$(echo "$c" | jq -r '.latestSha // ""')"; local fdid; fdid="$(echo "$st" | af_fire_of "$plat" "$p" "$did" "$sha")"   # the same commit built again is the same failure (lib/autofixdedup.sh)
    prev="$(echo "$st" | jq -r --arg d "$fdid" '[.fires[] | select(.deployId == $d)][0].status // ""')"
    pat="$(echo "$st" | jq -r --arg d "$fdid" '[.fires[] | select(.deployId == $d)][0].at // 0')"
    # Tried again: a rate limit, and with --only a hand-over that never finished (the run died
    # after "pending") once it is 15 minutes old. A 5xx or no answer is not: the API has no
    # idempotency, so the session may have started.
    case "$prev" in
      ""|ratelimited) ;;
      pending)
        if [ -n "$oname" ] && [ $(( now - pat )) -ge 900 ]; then echo "autofix: the hand-over of $p from $(( (now - pat) / 60 )) min ago never finished; trying again."
        else
          if [ -n "$oname" ]; then echo "autofix: this failed build of $p is being handed over right now; not again."; out="$AF_BUSY"
          elif [ $(( now - pat )) -ge 900 ]; then echo "autofix: the hand-over of $p never finished. To try again: deploys autofix --only $plat $p"; fi
          continue
        fi ;;
      *) # --again (with --only): 90 minutes on, the same build once more. Persist: by itself, until green (af_due).
         local pst; pst="$(echo "$st" | jq -r --arg d "$fdid" '[.fires[] | select(.deployId == $d)][0].prState // ""')"
         local peng; peng="$(echo "$st" | jq -r --arg d "$fdid" '[.fires[] | select(.deployId == $d)][0].engine // "cloud"')"
         # --only takes what is left to you (paused, needs a person) and what never started, as their messages say.
         if [ -n "$oname" ] && { [ "$prev" = failed ] || echo "$st" | jq -e --arg d "$fdid" 'any(.fires[]; .deployId == $d and (.needsHuman == true or .paused == true))' >/dev/null; }; then echo "autofix: handing $p over again (--only)."
         elif [ -n "$again" ] && [ "$prev" = fired ] && [ $(( now - pat )) -ge 5400 ]; then echo "autofix: handing $p over again (--again)."
         elif [ "$prev" = fired ] && [ -z "$pst" ] && [ "$eng" = local ] && [ "$peng" = cloud ] && echo "$st" | af_takeover "$fdid" "$now"; then
           echo "autofix: $p was with the cloud routine, which opened no PR; Claude on this Mac takes it over."
         elif [ -n "$oname" ] && [ "$prev" = fired ] && [ -z "$pst" ] && [ "$peng" = local ] && [ "$(echo "$af_run" | jq --arg d "$fdid" 'index($d)')" = null ]; then
           echo "autofix: the last local run for $p ended without a PR; trying again."
         elif [ -z "$oname" ] && [ "$prev" = fired ] && af_persist_on && [ "$(echo "$af_run" | jq --arg d "$fdid" 'index($d)')" = null ] && echo "$st" | af_due "$fdid" "$now"; then
           echo "autofix: no working fix for $p yet; handing it over again (persist)."
         else
           [ -z "$oname" ] || { echo "autofix: this failed build of $p was handed over already ($prev, $(af_clock "$pat")); not again.$(af_again_hint "$prev" "$pat" "$now" "$again")"; out="$AF_BUSY"; }
           continue
         fi ;;
    esac
    [ -n "$oname" ] || ! af_stopped "$plat" "$p" || continue   # dismissed by hand
    # Fix PRs are opened on GitHub only. Said once (recorded), not every ten minutes.
    if [ "$(githost_of "$repo")" != github ]; then
      echo "autofix: $p deploys from $repo; autofix opens fixes on GitHub repos only. Left to you."
      [ -n "$dry" ] || st="$(echo "$st" | jq --arg d "$did" --arg p "$p" --arg pl "$plat" --argjson t "$now" \
        '.fires += [{deployId:$d, project:$p, platform:$pl, at:$t, status:"unsupported", reason:"autofix works with GitHub repos only"}]')"
      [ -z "$oname" ] || out="$AF_NOT_FAILED"; continue
    fi
    text="$(mktemp)"
    trap_fn exit_rm "$text"
    # Unguarded, set -e would end the run here, and every run after it, before the other projects.
    af_payload "$c" > "$text" || { echo "autofix: the build log of $p could not be read; the next run tries again" >&2; rm -f "$text"; rc=1; [ -z "$oname" ] || out=1; continue; }
    # A failed migration or an unreachable database: a code session cannot fix it (lib/x-error-kind.sh). No cap: said once
    # for this build, and its commit is not built again by itself (lib/shafail.sh); a later commit is looked at again.
    local human; if declare -F error_kind_needs_human >/dev/null && human="$(error_kind_needs_human < "$text")"; then
      if [ -z "$dry" ] && declare -F prisma_heal >/dev/null; then prisma_heal "$plat" "$p" "$repo" "$sha" "$text" && { rm -f "$text"; continue; }; human="${PRISMA_HEAL_WHY:+$PRISMA_HEAL_WHY. }$human"; fi
      rm -f "$text"; echo "autofix: $p needs you, code cannot fix it: $human"; [ -z "$dry" ] || continue
      st="$(echo "$st" | jq --arg d "$did" --arg p "$p" --arg pl "$plat" --arg l "${human:0:200}" --argjson t "$now" --arg s "$sha" --arg fx "$(! declare -F error_kind_fix >/dev/null || error_kind_fix database-state)" \
        '.fires |= map(select(.deployId != $d)) | .fires += [{deployId:$d, project:$p, platform:$pl, sha:$s, at:$t, status:"unsupported", needsHuman:true, errorKind:"database-state", fix:(if $fx == "" then null else $fx end), reason:("needs a person (database): " + $l)}]')"
      echo "$st" | af_save; ! declare -F shafail_note >/dev/null || shafail_note "$plat" "$p" "$sha"; af_notify "Autofix: $p needs you: the database step failed (prisma migrate resolve, or check that the database is reachable)."
      [ -z "$oname" ] || out="$AF_NOT_FAILED"; continue
    fi
    # One session per project at a time: while the last hand-over of this project still works (no PR, under 90 min), a newer failure waits.
    if [ -z "$again" ] && [ "$(echo "$st" | jq --arg p "$p" --arg pl "$plat" --arg d "$did" --argjson t "$now" --argjson run "$af_run" --arg eng "$eng" '[.fires[] | select(.project == $p and .platform == $pl and .status == "fired" and (.done | not) and .prState == null and .mergedSha == null
        and (if .engine == "local" then (.deployId as $d | $run | index($d)) != null else ((.deployId != $d or $eng == "cloud") and .at > ($t - (if .bisect then 21600 else 5400 end))) end))] | length')" != 0 ]; then echo "autofix: a Claude session still works on the last failure of $p; this one waits."; [ -z "$oname" ] || out="$AF_BUSY"; continue; fi
    proj_count="$(echo "$st" | jq --arg p "$p" --argjson t "$now" '[.fires[] | select(.project == $p and (.platform // $pl) == $pl and (.status == "fired" or .status == "failed") and (.kind // "") != "codex" and .at > ($t - 86400))] | length' --arg pl "$plat")"
    if [ "$AUTOFIX_PER_PROJECT" -gt 0 ] && [ "$proj_count" -ge "$AUTOFIX_PER_PROJECT" ]; then echo "autofix: $p already had $proj_count fix$([ "$proj_count" = 1 ] || echo es) today; skipped."; [ -z "$oname" ] || out="$AF_CAP"; continue; fi
    if [ "$AUTOFIX_PER_DAY" -gt 0 ] && [ "$day_count" -ge "$AUTOFIX_PER_DAY" ]; then echo "autofix: the daily cap ($AUTOFIX_PER_DAY) is reached."; [ -z "$oname" ] || out="$AF_CAP"; [ -n "$dry$oname" ] || af_cap_tell; break; fi
    local open; af_ask_prs "$plat" "$p" "$repo" open || { rc=1; continue; }; open="$AF_PRS"
    if [ "$(echo "$open" | jq length)" != 0 ]; then echo "autofix: $p has an open autofix PR (#$(echo "$open" | jq '.[0].number')); waiting for it."; [ -z "$oname" ] || out="$AF_BUSY"; continue; fi
    if [ -n "$dry" ]; then echo "autofix (dry run): would hand $plat $p (deploy $did, ${sha:0:7}) to the routine"
      # What Claude would get, masked like the real hand-over (af_payload), so it can be read before the first one.
      echo "Repo: $repo"; echo "Claude would receive:"; head -c 4000 "$text"; echo; rm -f "$text"; break; fi
    # Local: Claude runs on this Mac, so it waits while memory or swap is tight (the next run tries again).
    if [ "$eng" = local ]; then brake="$(prs_brake 2>/dev/null || true)"
      if [ -n "$brake" ]; then echo "autofix: $p waits, the Mac is busy ($brake)."; [ -z "$oname" ] || out=1; break; fi
    fi
    [ "$eng" = local ] || [ -n "$trig" ] || { echo "autofix: no routine set. Run: deploys autofix routine <trig_id>" >&2; rc=1; [ -z "$oname" ] || out="$AF_NO_ROUTINE"; break; }
    local att; att="$(echo "$st" | af_attempt "$plat" "$p")"; local akind; akind="$(af_kind_of "$text")"; if [ -z "$oname" ] && [ -n "$akind" ] && [ "$(echo "$st" | af_kind_streak "$plat" "$p" "$akind")" -ge 2 ]; then rm -f "$text"; [ -n "$dry" ] || { st="$(echo "$st" | af_kind_pause "$plat" "$p" "$did" "$sha" "$akind" "$now")"; echo "$st" | af_save; af_notify "Autofix: $p failed with the same kind of error ($akind) a third time; paused, it needs you (deploys error-kind $p). deploys autofix --only $plat $p hands it over anyway."; }; echo "autofix: $p: $akind a third time in a row; paused for you, no new Claude run."; continue; fi   # the third same kind: a person (lib/autofixdedup.sh)
    att="$(af_level "$att" "$text" "$c")"; { printf '%s\n' "$st" | af_escalation "$plat" "$p" "$att" "$sha" >> "$text"; } 2>/dev/null || true
    af_bisect_step "$plat" "$p" "$att" "$sha" "$text" "$c" || { rm -f "$text"; continue; }
    eng="$(af_bisect_engine "$eng" "$plat" "$att")"
    # FEA-017: what kind of failure it looks like, from the masked log (a hint for the app, not a gate).
    local cls; cls="$(af_class "$text")"
    # Recorded before the call: the API has no idempotency, a crash must not fire twice.
    # tries: how often this build went out (persist and --again count up); firstAt: the first hand-over.
    st="$(echo "$st" | jq --arg d "$did" --arg f "$fdid" --argjson t "$now" '([.fires[] | select(.deployId == $d or .deployId == $f)][0]) as $o
        | .fires |= map(select(.deployId != $d and .deployId != $f)) | .prev = {tries: (if $o.status == "fired" then ($o.tries // 1) + 1 else ($o.tries // 1) end), firstAt: ($o.firstAt // $o.at // $t), kept: (($o // {}) | {noFix, told} | with_entries(select(.value != null)))}' \
      | jq --arg d "$did" --arg p "$p" --arg pl "$plat" --arg r "$repo" --arg s "$sha" --argjson t "$now" \
        --arg k "${cls%%$'\t'*}" --arg why "${cls#*$'\t'}" \
        --arg br "$(echo "$c" | jq -r '.ref // "main"')" --arg eng "$eng" \
        --arg ek "${akind:-}" '.prev as $v | del(.prev) | .fires += [{deployId:$d, project:$p, platform:$pl, repo:$r, sha:$s, branch:$br, engine:$eng, at:$t, status:"pending", class:$k, classReason:(if $why == "" then null else $why end), tries:$v.tries, firstAt:$v.firstAt} + $v.kept + (if $ek == "" then {} else {errorKind:$ek} end)]' | af_mark "$did" "$att" "$c")"
    echo "$st" | af_save
    # Local: every failed project in this run, not one per run (the memory brake above is checked before each).
    if [ "$eng" = local ]; then st="$(af_local_fire "$st" "$did" "$text" "$p" "$now")"; rm -f "$text"; ! declare -F event_add >/dev/null || event_add "$plat" "$p" handover "Failed build ${sha:0:7} handed to Claude on this Mac"; day_count=$((day_count + 1)); continue; fi
    resp="$(af_fire "$trig" "$text")"; rm -f "$text"; code="${resp%%$'\t'*}"; resp="${resp#*$'\t'}"
    case "$code" in
      2*) local url; url="$(echo "$resp" | jq -r '.claude_code_session_url // empty' 2>/dev/null)"
          st="$(echo "$st" | jq --arg d "$did" --arg u "$url" '(.fires[] | select(.deployId == $d)) |= . + {status:"fired", session:$u}')"
          af_notify "Autofix: $p failed to build; a Claude session is fixing it. ${url}"
          ! declare -F event_add >/dev/null || event_add "$plat" "$p" handover "Failed build ${sha:0:7} handed to a Claude session" ;;
      429) st="$(echo "$st" | jq --arg d "$did" '(.fires[] | select(.deployId == $d)).status = "ratelimited"')"
          echo "autofix: rate limited; $p is tried again on the next run."; [ -z "$oname" ] || out=1 ;;
      *)  st="$(echo "$st" | jq --arg d "$did" --arg e "HTTP $code: $resp" '(.fires[] | select(.deployId == $d)) |= . + {status:"failed", error:$e}')"
          af_notify "Autofix: could not start a session for $p (HTTP $code)."; rc=1 ;;
    esac
    break
  done <<< "$cands"
  [ -n "$dry" ] || echo "$st" | af_save
  job_unlock "$lock"
  if [ -n "$oname" ] && [ "$out" != 0 ]; then return "$out"; fi
  return "$rc"
}
